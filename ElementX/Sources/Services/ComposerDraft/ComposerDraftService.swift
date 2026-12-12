//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

final class ComposerDraftService: ComposerDraftServiceProtocol {
    private let roomProxy: JoinedRoomProxyProtocol
    private let scope: ComposerDraftPreviewStore.Scope
    private let timelineItemFactory: RoomTimelineItemFactoryProtocol
    private let previewStore: ComposerDraftPreviewStore
    private let cursor = ComposerDraftPreviewStore.Cursor()
    private var submission: (id: UUID, revision: UUID?)?
    private var volatileDraft: ComposerDraftProxy?
    
    init(roomProxy: JoinedRoomProxyProtocol,
         timelineItemFactory: RoomTimelineItemFactoryProtocol,
         threadRootEventID: String?,
         previewStore: ComposerDraftPreviewStore) {
        self.roomProxy = roomProxy
        scope = .init(roomID: roomProxy.id, threadRootEventID: threadRootEventID)
        self.timelineItemFactory = timelineItemFactory
        self.previewStore = previewStore
    }
    
    @discardableResult
    func persistDraft(_ draft: ComposerDraftProxy?) -> Task<Result<Void, ComposerDraftServiceError>, Never> {
        submission = nil
        return enqueueWrite(draft, intent: .userEdit)
    }
    
    func pendingConflict() -> ComposerDraftConflict? {
        previewStore.pendingConflict(for: scope)
    }
    
    func dismissConflict(id: UUID) {
        previewStore.dismissConflict(for: scope, id: id)
    }
    
    func beginSend() -> UUID {
        let id = UUID()
        submission = (id, cursor.submittedRevision)
        return id
    }
    
    @discardableResult
    func finishSend(id: UUID, restoring draft: ComposerDraftProxy?) -> Task<Result<Void, ComposerDraftServiceError>, Never> {
        guard let submission, submission.id == id else { return Task { .failure(.conflictingRevision) } }
        self.submission = nil
        return enqueueWrite(draft, intent: .acceptedSend(submittedRevision: submission.revision))
    }
    
    func loadDraft() async -> Result<ComposerDraftProxy?, ComposerDraftServiceError> {
        submission = nil
        return await previewStore.load(for: scope, cursor: cursor) {
            await roomProxy.loadDraft(threadRootEventID: scope.threadRootEventID)
                .map { $0.map(ComposerDraftProxy.init(from:)) }
                .mapError { _ in .failedToLoadDraft }
        }
    }
    
    func getReply(eventID: String) async -> Result<TimelineItemReply, ComposerDraftServiceError> {
        switch await roomProxy.timeline.getLoadedReplyDetails(eventID: eventID) {
        case .success(let replyDetails):
            return .success(timelineItemFactory.buildTimelineItemReply(replyDetails))
        case .failure(let error):
            MXLog.error("Could not load reply: \(error)")
            return .failure(.failedToLoadReply)
        }
    }
    
    func saveVolatileDraft(_ draft: ComposerDraftProxy) {
        volatileDraft = draft
    }
    
    func loadVolatileDraft() -> ComposerDraftProxy? {
        volatileDraft
    }
    
    func clearVolatileDraft() {
        volatileDraft = nil
    }
    
    private func enqueueWrite(_ draft: ComposerDraftProxy?, intent: ComposerDraftPreviewStore.WriteIntent) -> Task<Result<Void, ComposerDraftServiceError>, Never> {
        previewStore.enqueueWrite(for: scope, cursor: cursor, intent: intent, draft: draft) { [roomProxy, scope, previewStore] mayHaveAttachments in
            var attachments = [DraftAttachment]()
            if mayHaveAttachments {
                switch await roomProxy.loadDraft(threadRootEventID: scope.threadRootEventID) {
                case .success(let stored):
                    if let stored, !stored.attachments.isEmpty {
                        guard intent == .userEdit, let draft, draft.canPreserveAttachments(from: stored) else {
                            return .failure(.attachmentDraft)
                        }
                        attachments = stored.attachments
                    }
                case .failure:
                    return .failure(.failedToLoadDraft)
                }
            }
            
            guard previewStore.isActive else { return .failure(.inactiveSession) }
            if var draft {
                draft.hasAttachments = !attachments.isEmpty
                return await roomProxy.saveDraft(draft.rustDraft(keeping: attachments), threadRootEventID: scope.threadRootEventID)
                    .map { draft }.mapError { _ in .failedToSaveDraft }
            }
            return await roomProxy.clearDraft(threadRootEventID: scope.threadRootEventID)
                .map { nil }.mapError { _ in .failedToClearDraft }
        }
    }
}

private extension ComposerDraftProxy {
    func canPreserveAttachments(from stored: ComposerDraft) -> Bool {
        guard hasAttachments else { return false }
        if case .reply = stored.draftType, draftType == .newMessage { return true }
        return draftType == .init(from: stored.draftType)
    }
}

extension ComposerDraftPreview {
    init?(draft: ComposerDraftProxy) {
        guard !draft.hasAttachments else { return nil }
        let kind: Kind
        switch draft.draftType {
        case .newMessage:
            kind = .message
        case .reply:
            kind = .reply
        case .edit:
            return nil
        }
        
        let source = String(draft.plainText.prefix(4096))
        let text: String
        if draft.htmlText != nil {
            guard let formatted = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
                return nil
            }
            text = String(formatted.characters)
        } else {
            text = source
                .replacing(/\[([^\]\r\n]+)\]\(https:\/\/matrix\.to\/#\/[^)\s]+\)/) { match in
                    String(match.output.1)
                }
        }
        
        let normalized = text.replacingOccurrences(of: "\u{fffc}", with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        let preview = normalized.count > 160 ? String(normalized.prefix(159)) + "…" : normalized
        self.init(plainText: preview, kind: kind)
    }
}
