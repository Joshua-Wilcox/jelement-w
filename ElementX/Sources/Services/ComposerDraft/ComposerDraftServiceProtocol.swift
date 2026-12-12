//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

nonisolated struct ComposerDraftProxy: Equatable, Sendable {
    enum ComposerDraftType: Equatable, Sendable {
        case newMessage
        case reply(eventID: String)
        case edit(eventID: String)
        
        var toRust: MatrixRustSDK.ComposerDraftType {
            switch self {
            case .newMessage:
                return .newMessage
            case .edit(let eventID):
                return .edit(eventId: eventID)
            case .reply(let eventID):
                return .reply(eventId: eventID)
            }
        }
        
        init(from rustDraftType: MatrixRustSDK.ComposerDraftType) {
            switch rustDraftType {
            case .newMessage:
                self = .newMessage
            case .edit(let eventID):
                self = .edit(eventID: eventID)
            case .reply(let eventID):
                self = .reply(eventID: eventID)
            }
        }
    }
    
    let plainText: String
    let htmlText: String?
    let draftType: ComposerDraftType
    
    var hasAttachments = false
    
    func rustDraft(keeping attachments: [DraftAttachment]) -> ComposerDraft {
        ComposerDraft(plainText: plainText, htmlText: htmlText, draftType: draftType.toRust, attachments: attachments)
    }
}

extension ComposerDraftProxy {
    init(from rustDraft: ComposerDraft) {
        hasAttachments = !rustDraft.attachments.isEmpty
        plainText = rustDraft.plainText
        htmlText = rustDraft.htmlText
        draftType = ComposerDraftType(from: rustDraft.draftType)
    }
}

enum ComposerDraftServiceError: Error {
    case conflictingRevision
    case attachmentDraft
    case cancelledLoad
    case supersededLoad
    case inactiveSession
    case failedToLoadDraft
    case failedToLoadReply
    case failedToSaveDraft
    case failedToClearDraft
}

typealias ComposerSendCompletion = @MainActor (_ accepted: Bool) -> Void

nonisolated struct ComposerDraftConflict: Identifiable, Sendable {
    let id: UUID
    let text: String
}

// sourcery: AutoMockable
protocol ComposerDraftServiceProtocol {
    /// Enqueues a save or clear in invocation order for this composer.
    @discardableResult
    func persistDraft(_ draft: ComposerDraftProxy?) -> Task<Result<Void, ComposerDraftServiceError>, Never>
    func pendingConflict() -> ComposerDraftConflict?
    func dismissConflict(id: UUID)
    func beginSend() -> UUID
    /// Enqueues cleanup only for the submitted revision after SDK acceptance.
    @discardableResult
    func finishSend(id: UUID, restoring draft: ComposerDraftProxy?) -> Task<Result<Void, ComposerDraftServiceError>, Never>
    func saveVolatileDraft(_ draft: ComposerDraftProxy)
    func loadDraft() async -> Result<ComposerDraftProxy?, ComposerDraftServiceError>
    func loadVolatileDraft() -> ComposerDraftProxy?
    func clearVolatileDraft()
    func getReply(eventID: String) async -> Result<TimelineItemReply, ComposerDraftServiceError>
}
