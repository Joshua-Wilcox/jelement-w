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
    
    nonisolated struct LoadedDraft: Sendable {
        let draft: ComposerDraftProxy?
        let preview: ComposerDraftPreview?
    }
    
    private struct Operation<Value: Sendable> {
        let id: UUID
        let task: Task<Result<Value, ComposerDraftServiceError>, Never>
    }
    
    private struct SendAttempt {
        let id: UUID
        let composerID: UUID
    }
    
    private let fileURL: URL?
    private let snapshotsSubject: CurrentValueSubject<[String: ComposerDraftPreview], Never>
    private var confirmedPreviews: [String: ComposerDraftPreview]
    private var diskPreviews: [String: ComposerDraftPreview]
    private var pendingPreviewRoomIDs = Set<String>()
    private var writes: [Scope: Operation<Void>] = [:]
    private var loads: [Scope: Operation<LoadedDraft>] = [:]
    private var sends: [Scope: SendAttempt] = [:]
    private var isActive = true
    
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
    
    func enqueueWrite(for scope: Scope,
                      composerID: UUID,
                      preview: ComposerDraftPreview?,
                      write: @escaping () async -> Result<Void, ComposerDraftServiceError>) -> Task<Result<Void, ComposerDraftServiceError>, Never> {
        if sends[scope]?.composerID != composerID {
            sends[scope] = nil
        }
        loads[scope]?.task.cancel()
        let previous = writes[scope]?.task
        let id = UUID()
        let task = Task<Result<Void, ComposerDraftServiceError>, Never> {
            _ = await previous?.value
            guard isActive else { return .failure(.inactiveSession) }
            
            // If the app stops mid-write, this room is rediscovered from the SDK on open.
            if scope.isMainRoom {
                pendingPreviewRoomIDs.insert(scope.roomID)
                persistPreviews()
            }
            
            let result = await write()
            guard isActive else { return .failure(.inactiveSession) }
            
            if scope.isMainRoom, case .success = result {
                confirmedPreviews[scope.roomID] = preview
            }
            if writes[scope]?.id == id {
                writes[scope] = nil
                if scope.isMainRoom {
                    pendingPreviewRoomIDs.remove(scope.roomID)
                    persistPreviews()
                    publishPreview(for: scope.roomID)
                }
            }
            return result
        }
        writes[scope] = Operation(id: id, task: task)
        return task
    }
    
    func load(for scope: Scope, read: @escaping () async -> Result<LoadedDraft, ComposerDraftServiceError>) async -> Result<ComposerDraftProxy?, ComposerDraftServiceError> {
        guard isActive else { return .failure(.inactiveSession) }
        guard !Task.isCancelled else { return .failure(.cancelledLoad) }
        
        loads[scope]?.task.cancel()
        let previousWrite = writes[scope]?.task
        let id = UUID()
        let task = Task<Result<LoadedDraft, ComposerDraftServiceError>, Never> {
            _ = await previousWrite?.value
            guard isActive else { return .failure(.inactiveSession) }
            guard !Task.isCancelled else { return .failure(.cancelledLoad) }
            return await read()
        }
        loads[scope] = Operation(id: id, task: task)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        
        guard isActive else { return .failure(.inactiveSession) }
        guard loads[scope]?.id == id else { return .failure(.cancelledLoad) }
        loads[scope] = nil
        guard !Task.isCancelled, !task.isCancelled else { return .failure(.cancelledLoad) }
        
        if case .success(let loaded) = result, scope.isMainRoom {
            confirmedPreviews[scope.roomID] = loaded.preview
            persistPreviews()
            publishPreview(for: scope.roomID)
        }
        return result.map(\.draft)
    }
    
    func beginSend(for scope: Scope, composerID: UUID) -> UUID {
        let id = UUID()
        sends[scope] = SendAttempt(id: id, composerID: composerID)
        return id
    }
    
    func finishSend(for scope: Scope, id: UUID) -> Bool {
        guard isActive, sends[scope]?.id == id else { return false }
        sends[scope] = nil
        return true
    }
    
    func invalidate() {
        isActive = false
        loads.values.forEach { $0.task.cancel() }
        loads.removeAll()
        writes.removeAll()
        sends.removeAll()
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
