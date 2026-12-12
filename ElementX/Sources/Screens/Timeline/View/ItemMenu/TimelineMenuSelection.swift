//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

enum TimelineMenuSelection {
    case action(TimelineItemMenuAction)
    case reaction(String)
    case picker
    case sendInfo
    
    func viewAction(for item: EventBasedTimelineItemProtocol, actions: TimelineItemMenuActions) -> TimelineViewAction? {
        switch self {
        case .action(var action):
            if case .forward = action { action = .forward(itemID: item.id) }
            guard actions.actions.contains(action) || actions.secondaryActions.contains(action) else { return nil }
            return .handleTimelineItemMenuAction(itemID: item.id, action: action)
        case .reaction(let emoji):
            guard actions.reactions.contains(where: { $0.key == emoji }) else { return nil }
            return .toggleReaction(key: emoji, itemID: item.id)
        case .picker:
            guard actions.canShowReactionPicker else { return nil }
            return .displayEmojiPicker(itemID: item.id)
        case .sendInfo:
            guard case .sendingFailed(.verifiedUser) = item.properties.deliveryStatus else { return nil }
            return .itemSendInfoTapped(itemID: item.id)
        }
    }
}

extension TimelineViewState {
    func menuActions(for item: EventBasedTimelineItemProtocol) -> TimelineItemMenuActions? {
        TimelineItemMenuActionProvider(timelineItem: item,
                                       canCurrentUserSendMessage: canCurrentUserSendMessage,
                                       canCurrentUserReact: canCurrentUserReact,
                                       canCurrentUserRedactSelf: canCurrentUserRedactSelf,
                                       canCurrentUserRedactOthers: canCurrentUserRedactOthers,
                                       canCurrentUserPin: canCurrentUserPin,
                                       pinnedEventIDs: pinnedEventIDs,
                                       isViewSourceEnabled: isViewSourceEnabled,
                                       areThreadsEnabled: areThreadsEnabled,
                                       timelineKind: timelineKind,
                                       emojiProvider: emojiProvider)
            .makeActions()
    }
}

extension TimelineItemIdentifier {
    func currentMenuItem(in items: [RoomTimelineItemProtocol]) -> EventBasedTimelineItemProtocol? {
        guard let current = items.firstUsingStableID(self) as? EventBasedTimelineItemProtocol else { return nil }
        if current.id == self { return current }
        guard transactionID != nil, current.id.eventID != nil, current.isOutgoing else { return nil }
        return current
    }
}

struct TimelineMenuTarget {
    private let id: TimelineItemIdentifier
    private let senderID: String
    private let isRedacted: Bool
    
    init(_ item: EventBasedTimelineItemProtocol) {
        id = item.id
        senderID = item.sender.id
        isRedacted = item.isRedacted
    }
    
    func resolve(in items: [RoomTimelineItemProtocol]) -> EventBasedTimelineItemProtocol? {
        guard let current = id.currentMenuItem(in: items),
              current.sender.id == senderID, current.isRedacted == isRedacted else { return nil }
        return current
    }
}

extension TimelineItemActionMenuInfo {
    func updated(in items: [RoomTimelineItemProtocol]) -> Self? {
        guard let current = TimelineMenuTarget(item).resolve(in: items) else { return nil }
        return .init(item: current, anchor: anchor)
    }
}

extension EventBasedTimelineItemProtocol {
    var requiresMenuSheet: Bool {
        if case .sendingFailed(.verifiedUser) = properties.deliveryStatus { return true }
        return properties.encryptionAuthenticity != nil
    }
    
    var menuPreview: String {
        if isRedacted { return L10n.commonMessageRemoved }
        if hasFailedDecryption { return L10n.commonUnableToDecrypt }
        if self is StickerRoomTimelineItem { return L10n.commonSticker }
        guard let message = self as? EventBasedMessageTimelineItemProtocol else { return L10n.commonMessage }
        switch message.contentType {
        case .text(let text):
            guard text.formattedBodyHTMLString?.localizedCaseInsensitiveContains("data-mx-spoiler") != true else { return L10n.commonSpoiler }
            return text.formattedBody.map { String($0.characters) } ?? text.body
        case .notice:
            // Notices discard the original HTML, including spoiler markers.
            return L10n.commonMessage
        case .emote(let emote):
            guard emote.formattedBodyHTMLString?.localizedCaseInsensitiveContains("data-mx-spoiler") != true else { return L10n.commonSpoiler }
            return emote.formattedBody.map { String($0.characters) } ?? emote.body
        case .audio: return L10n.commonAudio
        case .voice: return L10n.commonVoiceMessage
        case .image: return L10n.commonImage
        case .video: return L10n.commonVideo
        case .location: return L10n.commonLocationSharing
        case .file, .gallery: return L10n.commonFile
        }
    }
}
