//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import SwiftUI
import Testing

struct TimelineMenuLayoutTests {
    @Test("The menu stays inside the safe area at either edge and caps its width on iPad")
    func edgeAnchors() throws {
        let safeArea = CGRect(x: 30, y: 60, width: 800, height: 1000)
        for anchor in [CGRect(x: 20, y: 40, width: 110, height: 50), CGRect(x: 720, y: 1030, width: 120, height: 160)] {
            let layout = try #require(TimelineMenuLayout(anchor: anchor, safeArea: safeArea, typeSize: .large))
            #expect(safeArea.insetBy(dx: 12, dy: 12).contains(layout.bounds))
            #expect(layout.bounds.width == 354)
        }
    }
    
    @Test("Large text, landscape, tight windows and missing bubbles use the sheet")
    func fallback() {
        let anchor = CGRect(x: 40, y: 150, width: 200, height: 80)
        let phone = CGRect(x: 0, y: 59, width: 390, height: 760)
        #expect(TimelineMenuLayout(anchor: anchor, safeArea: phone, typeSize: .large) != nil)
        #expect(TimelineMenuLayout(anchor: anchor, safeArea: phone, typeSize: .accessibility1) == nil)
        #expect(TimelineMenuLayout(anchor: anchor, safeArea: CGRect(x: 0, y: 0, width: 800, height: 600), typeSize: .large) == nil)
        #expect(TimelineMenuLayout(anchor: anchor, safeArea: CGRect(x: 0, y: 0, width: 350, height: 400), typeSize: .large) == nil)
        #expect(TimelineMenuLayout(anchor: .zero, safeArea: phone, typeSize: .large) == nil)
        #expect(TimelineMenuLayout(anchor: anchor.offsetBy(dx: 0, dy: 900), safeArea: phone, typeSize: .large) == nil)
    }
}

struct TimelineItemActionMenuInfoTests {
    @Test("Edits refresh the preview while removal, redaction and reused identifiers invalidate the menu")
    func timelineUpdates() throws {
        let id = TimelineItemIdentifier.randomEvent
        let menu = TimelineItemActionMenuInfo(item: makeItem(id: id, body: "Original"), anchor: CGRect(x: 30, y: 100, width: 200, height: 60))
        #expect(menu.item.menuPreview == "Original")
        let edited = try #require(menu.updated(in: [makeItem(id: id, body: "Edited")]))
        #expect(edited.item.menuPreview == "Edited")
        #expect(edited.anchor == menu.anchor)
        #expect(edited.updated(in: []) == nil)
        let replacement = TimelineItemIdentifier.event(uniqueID: id.uniqueID, eventOrTransactionID: .eventID("$replacement"))
        #expect(edited.updated(in: [makeItem(id: replacement, body: "Replacement")]) == nil)
        let removed = RedactedRoomTimelineItem(id: id, body: "", timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: false, sender: .test)
        #expect(edited.updated(in: [removed]) == nil)
    }
    
    @Test("Spoilers stay hidden and authenticity warnings require the sheet")
    func protectedText() {
        var item = makeItem(id: .randomEvent, body: "Hidden", html: "<span data-mx-spoiler>Hidden</span>")
        #expect(item.menuPreview == L10n.commonSpoiler)
        #expect(!item.requiresMenuSheet)
        item.properties.encryptionAuthenticity = .unsignedDevice(color: .red)
        #expect(item.requiresMenuSheet)
        item.properties.encryptionAuthenticity = nil
        item.properties.deliveryStatus = .sendingFailed(.verifiedUser(.changedIdentity(users: ["@alice:example.org"])))
        #expect(item.requiresMenuSheet)
    }
    
    @Test("Notice previews never expose flattened spoilers or the plain text fallback")
    func noticePreview() {
        let notice = NoticeRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: false, isEditable: false,
                                            canBeRepliedTo: true, sender: .test,
                                            content: .init(body: "Fallback", formattedBody: AttributedString("Flattened spoiler")))
        #expect(notice.menuPreview == L10n.commonMessage)
    }
    
    @Test("Attachments, captions and voice messages only expose generic labels")
    func mediaPreviews() {
        let items = TimelineFixtures.mediaChunk.compactMap { $0 as? EventBasedTimelineItemProtocol }
        #expect(items.first { $0 is FileRoomTimelineItem && $0.isOutgoing }?.menuPreview == L10n.commonFile)
        #expect(items.first { $0 is ImageRoomTimelineItem && $0.isOutgoing }?.menuPreview == L10n.commonImage)
        #expect(items.first { $0 is VoiceMessageRoomTimelineItem }?.menuPreview == L10n.commonVoiceMessage)
    }
    
    private func makeItem(id: TimelineItemIdentifier, body: String, html: String? = nil) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: id, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true, sender: .test,
                             content: .init(body: body, formattedBodyHTMLString: html))
    }
}

struct TimelineMenuSelectionTests {
    @Test("Actions and reactions are rejected if they disappear during dismissal")
    func permissionsChanged() throws {
        let item = try #require(TimelineFixtures.singleMessageChunk.first as? EventBasedTimelineItemProtocol)
        let provider = EmojiProvider(userSettings: .mock())
        let before = try #require(TimelineItemMenuActions(isReactable: true, actions: [.pin], secondaryActions: [.report], emojiProvider: provider))
        let after = try #require(TimelineItemMenuActions(isReactable: false, actions: [.copy], secondaryActions: [], emojiProvider: provider))
        let emoji = try #require(before.reactions.first?.key)
        for selection in [TimelineMenuSelection.action(.pin), .action(.report), .picker, .reaction(emoji)] {
            #expect(selection.viewAction(for: item, actions: before) != nil)
            #expect(selection.viewAction(for: item, actions: after) == nil)
        }
    }
}

struct TimelineMenuDispatchTests {
    private let room = JoinedRoomProxyMock(.init(name: "Room", isEncrypted: true))
    private let controller = TimelineControllerMock(.init(timelineItems: []))
    
    @Test("Encrypted messages and plaintext reactions use independent permissions")
    func encryptedRoom() throws {
        let levels = try #require(room.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)
        levels.canOwnUserSendMessageClosure = { $0 == .reaction }
        let item = makeItem(id: .randomEvent)
        let viewModel = makeViewModel(item: item)
        let initial = try #require(viewModel.state.menuActions(for: item))
        #expect(initial.canShowReactionPicker)
        #expect(!initial.actions.contains(.edit))
        
        levels.canOwnUserSendMessageClosure = { $0 == .roomEncrypted }
        viewModel.process(viewAction: .performMenuSelection(.picker, target: TimelineMenuTarget(item)))
        let updated = try #require(viewModel.state.menuActions(for: item))
        #expect(updated.actions.contains(.edit))
        #expect(updated.reactions.isEmpty)
        #expect(!updated.canShowReactionPicker)
        #expect(TimelineMenuSelection.picker.viewAction(for: item, actions: updated) == nil)
    }
    
    @Test("A removal-only menu offers existing reactions until redaction permission is revoked")
    func removalOnly() throws {
        let levels = try #require(room.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)
        levels.canOwnUserSendMessageReturnValue = false
        var item = makeItem(id: .randomEvent)
        item.properties.reactions = [.init(accountOwnerID: "me", key: "🎉", senders: [.init(id: "me", timestamp: .mock)]),
                                     .init(accountOwnerID: "me", key: "🦄", senders: [.init(id: "other", timestamp: .mock)])]
        let viewModel = makeViewModel(item: item)
        let actions = try #require(viewModel.state.menuActions(for: item))
        #expect(actions.reactions.map(\.key) == ["🎉"])
        #expect(!actions.canShowReactionPicker)
        
        levels.canOwnUserRedactOwnReturnValue = false
        viewModel.process(viewAction: .performMenuSelection(.reaction("🎉"), target: TimelineMenuTarget(item)))
        let updated = try #require(viewModel.state.menuActions(for: item))
        #expect(updated.reactions.isEmpty)
        #expect(TimelineMenuSelection.reaction("🎉").viewAction(for: item, actions: updated) == nil)
    }
    
    @Test("Revoking send permission while the menu is open removes both caption mutations")
    func captionPermissions() throws {
        let item = try #require(TimelineFixtures.mediaChunk.compactMap { $0 as? ImageRoomTimelineItem }.first { $0.hasMediaCaption && $0.isEditable })
        let viewModel = makeViewModel(item: item)
        let initial = try #require(viewModel.state.menuActions(for: item))
        #expect(initial.actions.contains(.editCaption))
        #expect(initial.actions.contains(.removeCaption))
        
        let levels = try #require(room.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)
        levels.canOwnUserSendMessageReturnValue = false
        viewModel.process(viewAction: .performMenuSelection(.action(.removeCaption), target: TimelineMenuTarget(item)))
        let updated = try #require(viewModel.state.menuActions(for: item))
        #expect(!updated.actions.contains(.editCaption))
        #expect(!updated.actions.contains(.removeCaption))
        #expect(updated.actions.contains(.copyCaption))
        #expect(TimelineMenuSelection.action(.removeCaption).viewAction(for: item, actions: updated) == nil)
    }
    
    @Test("Dismissal resolves an acknowledged echo and rejects a different transaction or sender")
    func acknowledgement() async throws {
        let local = makeItem(id: .event(uniqueID: .init("same"), eventOrTransactionID: .transactionID("local")))
        let target = TimelineMenuTarget(local)
        let viewModel = makeViewModel(item: local)
        #expect(target.resolve(in: controller.timelineItems)?.id == local.id)
        let replacement = makeItem(id: .event(uniqueID: local.id.uniqueID, eventOrTransactionID: .transactionID("other")))
        #expect(target.resolve(in: [replacement]) == nil)
        let remote = makeItem(id: .event(uniqueID: local.id.uniqueID, eventOrTransactionID: .eventID("$remote")))
        #expect(target.resolve(in: [makeItem(id: remote.id, sender: .init(id: "@other:example.org"))]) == nil)
        controller.timelineItems = [remote]
        let current = try #require(target.resolve(in: controller.timelineItems))
        let actions = try #require(viewModel.state.menuActions(for: current))
        let forward = TimelineMenuSelection.action(.forward(itemID: local.id))
        guard case .handleTimelineItemMenuAction(let id, .forward(let payload)) = forward.viewAction(for: current, actions: actions) else {
            Issue.record("Expected a forward action")
            return
        }
        #expect(id == remote.id)
        #expect(payload == remote.id)
        await waitForConfirmation { confirmation in
            controller.toggleReactionToClosure = { _, _ in confirmation() }
            viewModel.process(viewAction: .performMenuSelection(.reaction("🎉"), target: target))
        }
        #expect(controller.toggleReactionToReceivedArguments?.eventOrTransactionID == remote.id.eventOrTransactionID)
    }
    
    @Test("An open picker follows acknowledgement and allows only removal after reaction permission is revoked")
    func pickerAcknowledgement() async throws {
        let local = makeItem(id: .event(uniqueID: .init("same"), eventOrTransactionID: .transactionID("local")))
        let viewModel = makeViewModel(item: local)
        let picker = deferFulfillment(viewModel.actions.compactMap { action -> EmojiPickerScreenContinuation? in
            guard case .displayEmojiPicker(_, let continuation) = action else { return nil }
            return continuation
        }) { _ in true }
        viewModel.process(viewAction: .performMenuSelection(.picker, target: TimelineMenuTarget(local)))
        let continuation = try await picker.fulfill()
        defer { continuation.finish() }
        
        var remote = makeItem(id: .event(uniqueID: local.id.uniqueID, eventOrTransactionID: .eventID("$remote")))
        remote.properties.reactions = [.init(accountOwnerID: "me", key: "🎉", senders: [.init(id: "me", timestamp: .mock)])]
        controller.timelineItems = [remote]
        let levels = try #require(room.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)
        levels.canOwnUserSendMessageReturnValue = false
        #expect(!controller.toggleReactionToCalled)
        await waitForConfirmation { confirmation in
            controller.toggleReactionToClosure = { key, _ in
                if key == "🎉" { confirmation() }
            }
            continuation.yield(.emoji("🦄"))
            continuation.yield(.emoji("🎉"))
        }
        #expect(controller.toggleReactionToReceivedInvocations.map(\.reaction) == ["🎉"])
        #expect(controller.toggleReactionToReceivedArguments?.eventOrTransactionID == remote.id.eventOrTransactionID)
        withExtendedLifetime(viewModel) { }
    }
    
    private func makeItem(id: TimelineItemIdentifier, sender: TimelineItemSender = .test) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: id, timestamp: .mock, isOutgoing: true, isEditable: true, canBeRepliedTo: true,
                             sender: sender, content: .init(body: "Message"))
    }
    
    private func makeViewModel(item: RoomTimelineItemProtocol) -> TimelineViewModel {
        controller.timelineItems = [item]
        return TimelineViewModel(roomProxy: room,
                                 timelineController: controller,
                                 userSession: UserSessionMock(.init(userSettings: .mock())),
                                 mediaPlayerProvider: MediaPlayerProviderMock(),
                                 userIndicatorController: UserIndicatorControllerMock(),
                                 appMediator: AppMediatorMock(.init()),
                                 analyticsService: AnalyticsServiceMock(.init()),
                                 emojiProvider: EmojiProvider(userSettings: .mock()),
                                 linkMetadataProvider: LinkMetadataProvider(),
                                 timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
}
