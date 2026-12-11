//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

final class ComposerDraftService: ComposerDraftServiceProtocol {
    private let roomProxy: JoinedRoomProxyProtocol
    private let scope: ComposerDraftPreviewStore.Scope
    private let timelineItemFactory: RoomTimelineItemFactoryProtocol
    private let previewStore: ComposerDraftPreviewStore
    private let composerID = UUID()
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
        let preview = scope.isMainRoom ? draft.flatMap(ComposerDraftPreview.init(draft:)) : nil
        return previewStore.enqueueWrite(for: scope, composerID: composerID, preview: preview) { [roomProxy, scope] in
            if let draft {
                await roomProxy.saveDraft(draft.toRust, threadRootEventID: scope.threadRootEventID)
                    .mapError { _ in .failedToSaveDraft }
            } else {
                await roomProxy.clearDraft(threadRootEventID: scope.threadRootEventID)
                    .mapError { _ in .failedToClearDraft }
            }
        }
    }
    
    func beginSend() -> UUID {
        previewStore.beginSend(for: scope, composerID: composerID)
    }
    
    func finishSend(id: UUID) -> Bool {
        previewStore.finishSend(for: scope, id: id)
    }
    
    func loadDraft() async -> Result<ComposerDraftProxy?, ComposerDraftServiceError> {
        await previewStore.load(for: scope) { [roomProxy, scope] in
            switch await roomProxy.loadDraft(threadRootEventID: scope.threadRootEventID) {
            case .success(let rustDraft):
                let draft = rustDraft.map(ComposerDraftProxy.init(from:))
                let preview: ComposerDraftPreview? = if scope.isMainRoom, rustDraft?.attachments.isEmpty == true {
                    draft.flatMap(ComposerDraftPreview.init(draft:))
                } else {
                    nil
                }
                return .success(.init(draft: draft, preview: preview))
            case .failure:
                return .failure(.failedToLoadDraft)
            }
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
}

private extension ComposerDraftPreview {
    init?(draft: ComposerDraftProxy) {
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
                .replacing(/\[([^\]\r\n]+)\]\(https:\/\/matrix\.to\/\/#\/[^)\s]+\)/) { match in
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
