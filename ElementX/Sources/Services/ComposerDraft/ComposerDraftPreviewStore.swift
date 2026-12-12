//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

nonisolated struct ComposerDraftPreview: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case message
        case reply
    }
    
    let plainText: String
    let kind: Kind
}

/// The local inbox projection and draft operation queue for one signed-in session.
final class ComposerDraftPreviewStore {
    nonisolated struct Scope: Hashable, Sendable {
        let roomID: String
        let threadRootEventID: String?
        
        var isMainRoom: Bool { threadRootEventID == nil }
    }
    
    /// One composer's observed SDK revision, advanced inside the scope's write queue.
    final class Cursor {
        fileprivate(set) var submittedRevision: UUID?
        fileprivate var revision: UUID?
        fileprivate var isConfirmed = false
        fileprivate var mayHaveAttachments = true
        fileprivate var loadID: UUID?
    }
    
    enum WriteIntent: Equatable {
        case userEdit
        case acceptedSend(submittedRevision: UUID?)
    }
    
    private final class ScopeWrites {
        var conflict: ComposerDraftConflict?
        var confirmedRevision: UUID?
        var lastWriteID: UUID?
        var pending: Task<Result<Void, ComposerDraftServiceError>, Never>?
        
        func recordConflict(id: UUID, draft: ComposerDraftProxy?) {
            MXLog.info("Skipped a conflicting local composer draft write")
            // Navigation can release the losing toolbar before its write completes.
            guard let draft, !draft.hasAttachments, draft.draftType == .newMessage, !draft.plainText.isEmpty else { return }
            conflict = ComposerDraftConflict(id: id, text: draft.plainText)
        }
    }
    
    private let fileURL: URL?
    private let snapshotsSubject: CurrentValueSubject<[String: ComposerDraftPreview], Never>
    private var confirmedPreviews: [String: ComposerDraftPreview]
    private var diskPreviews: [String: ComposerDraftPreview]
    private var pendingPreviewRoomIDs = Set<String>()
    private var writes: [Scope: ScopeWrites] = [:]
    private(set) var isActive = true
    
    var snapshotsPublisher: CurrentValuePublisher<[String: ComposerDraftPreview], Never> {
        snapshotsSubject.asCurrentValuePublisher()
    }
    
    /// Each signed-in session has its own directory, which is also deleted on logout.
    init(sessionDirectory: URL? = nil, initialPreviews: [String: ComposerDraftPreview] = [:]) {
        fileURL = sessionDirectory?.appending(component: "composer-draft-previews-v1.json")
        let previews = if let fileURL {
            Self.readPreviews(at: fileURL)
        } else {
            initialPreviews
        }
        confirmedPreviews = previews
        diskPreviews = previews
        snapshotsSubject = CurrentValueSubject(previews)
    }
    
    func pendingConflict(for scope: Scope) -> ComposerDraftConflict? {
        writes[scope]?.conflict
    }
    
    func dismissConflict(for scope: Scope, id: UUID) {
        guard writes[scope]?.conflict?.id == id else { return }
        writes[scope]?.conflict = nil
    }
    
    func enqueueWrite(for scope: Scope,
                      cursor: Cursor,
                      intent: WriteIntent,
                      draft: ComposerDraftProxy?,
                      write: @escaping (_ mayHaveAttachments: Bool) async -> Result<ComposerDraftProxy?, ComposerDraftServiceError>) -> Task<Result<Void, ComposerDraftServiceError>, Never> {
        cursor.loadID = nil
        let queue = writes[scope] ?? ScopeWrites()
        writes[scope] = queue
        let previous = queue.pending
        let id = UUID()
        queue.lastWriteID = id
        cursor.submittedRevision = id
        let task = Task<Result<Void, ComposerDraftServiceError>, Never> {
            _ = await previous?.value
            guard isActive else { return .failure(.inactiveSession) }
            defer {
                if isActive, queue.lastWriteID == id {
                    queue.pending = nil
                    if scope.isMainRoom {
                        pendingPreviewRoomIDs.remove(scope.roomID)
                        persistPreviews()
                        publishPreview(for: scope.roomID)
                    }
                }
            }
            if case .acceptedSend(let revision) = intent, let revision {
                dismissConflict(for: scope, id: revision)
            }
            guard queue.confirmedRevision == cursor.revision else {
                if intent == .userEdit { queue.recordConflict(id: id, draft: draft) }
                return .failure(.conflictingRevision)
            }
            if case .acceptedSend(let submittedRevision) = intent, !cursor.isConfirmed || submittedRevision != cursor.revision {
                return .failure(.conflictingRevision)
            }
            
            // If the app stops mid-write, this room is rediscovered from the SDK on open.
            if scope.isMainRoom {
                pendingPreviewRoomIDs.insert(scope.roomID)
                persistPreviews()
            }
            
            let result = await write(cursor.mayHaveAttachments)
            guard isActive else { return .failure(.inactiveSession) }
            switch result {
            case .success(let draft):
                queue.confirmedRevision = id
                cursor.revision = id
                cursor.isConfirmed = true
                cursor.mayHaveAttachments = draft?.hasAttachments == true
                if scope.isMainRoom { confirmedPreviews[scope.roomID] = draft.flatMap(ComposerDraftPreview.init(draft:)) }
                return .success(())
            case .failure(let error):
                cursor.isConfirmed = false
                return .failure(error)
            }
        }
        queue.pending = task
        return task
    }
    
    func load(for scope: Scope, cursor: Cursor,
              read: () async -> Result<ComposerDraftProxy?, ComposerDraftServiceError>) async -> Result<ComposerDraftProxy?, ComposerDraftServiceError> {
        let id = UUID()
        cursor.loadID = id
        let writeID = writes[scope]?.lastWriteID
        _ = await writes[scope]?.pending?.value
        guard isActive else { return .failure(.inactiveSession) }
        guard !Task.isCancelled, cursor.loadID == id else { return .failure(.cancelledLoad) }
        guard writes[scope]?.lastWriteID == writeID else { return .failure(.supersededLoad) }
        let result = await read()
        guard isActive else { return .failure(.inactiveSession) }
        guard !Task.isCancelled, cursor.loadID == id else { return .failure(.cancelledLoad) }
        guard writes[scope]?.lastWriteID == writeID else { return .failure(.supersededLoad) }
        
        if case .success(let draft) = result {
            let revision = writes[scope]?.confirmedRevision
            cursor.submittedRevision = revision
            cursor.revision = revision
            cursor.isConfirmed = true
            cursor.mayHaveAttachments = draft?.hasAttachments == true
            if scope.isMainRoom {
                confirmedPreviews[scope.roomID] = draft.flatMap(ComposerDraftPreview.init(draft:))
                persistPreviews()
                publishPreview(for: scope.roomID)
            }
        }
        return result
    }
    
    func invalidate() {
        isActive = false
        writes.removeAll()
        pendingPreviewRoomIDs.removeAll()
        confirmedPreviews.removeAll()
        diskPreviews.removeAll()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        snapshotsSubject.send([:])
    }
    
    private func publishPreview(for roomID: String) {
        var snapshots = snapshotsSubject.value
        guard snapshots[roomID] != confirmedPreviews[roomID] else { return }
        snapshots[roomID] = confirmedPreviews[roomID]
        snapshotsSubject.send(snapshots)
    }
    
    private func persistPreviews() {
        guard let fileURL else { return }
        let previews = confirmedPreviews.filter { !pendingPreviewRoomIDs.contains($0.key) }
        guard previews != diskPreviews else { return }
        
        do {
            try JSONEncoder().encode(previews).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            diskPreviews = previews
        } catch {
            MXLog.error("Failed writing the local draft preview index")
            // Avoid serving stale previews on relaunch if the replacement could not be written.
            if (try? FileManager.default.removeItem(at: fileURL)) != nil {
                diskPreviews = [:]
            }
        }
    }
    
    private static func readPreviews(at url: URL) -> [String: ComposerDraftPreview] {
        do {
            return try JSONDecoder().decode([String: ComposerDraftPreview].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        } catch {
            MXLog.error("Failed reading the local draft preview index")
            return [:]
        }
    }
}
