//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

enum InboxFolder: Equatable {
    case inbox
    case archive
    case drafts
    case label(UUID)
    
    func rooms(in index: [RoomSummary],
               labels: [InboxLabel],
               archive: BeeperInboxSnapshot,
               drafts: [String: ComposerDraftPreview],
               filters: Set<RoomListFilter>) -> [RoomSummary] {
        let members: Set<String>
        switch self {
        case .inbox: return []
        case .archive: members = archive.archivedRoomIDs
        case .drafts: members = Set(drafts.keys)
        case .label(let id): members = labels.first { $0.id == id }?.roomIDs ?? []
        }
        guard !members.isEmpty else { return [] }
        return index.filter { room in
            if case .label = self, room.isTombstoned { return false }
            guard members.contains(room.id), room.isJoined, room.joinRequestType == nil, !room.isSpace else { return false }
            return filters.allSatisfy {
                switch $0 {
                case .favourites: room.isFavourite
                case .invites: false
                case .lowPriority: room.isLowPriority
                case .mentions: room.hasUnreadMentions
                case .people: room.isDM ?? room.isDirect
                case .rooms: !(room.isDM ?? room.isDirect)
                case .unreads: room.isMarkedUnread || room.hasUnreadMentions || room.hasUnreadNotifications || room.hasUnreadMessages
                }
            }
        }
    }
    
    func title(in labels: [InboxLabel]) -> String {
        switch self {
        case .inbox: UntranslatedL10n.screenInboxPreferencesTitleIos
        case .archive: UntranslatedL10n.screenInboxMenuArchiveIos
        case .drafts: UntranslatedL10n.screenInboxMenuDraftsIos
        case .label(let id): labels.first { $0.id == id }?.name ?? UntranslatedL10n.screenInboxMenuLabelsIos
        }
    }
}

enum InboxDestination: Equatable {
    case folder(InboxFolder)
    case filter(RoomListFilter)
}

struct InboxLabelRequest {
    var id: UUID?
    var roomIDs: Set<String> = []
}

struct InboxMenuScreenViewState: BindableState {
    var labels: [InboxLabel] = []
    var labelReadError = false
    var supportsArchive = false
    var lowPriorityEnabled = false
}

enum InboxMenuScreenViewAction {
    case show(InboxDestination)
    case label(InboxLabelRequest)
    case spaces
    case settings
    case appeared
}

enum InboxMenuScreenCoordinatorAction {
    case show(InboxDestination)
    case label(InboxLabelRequest)
    case spaces
    case settings
}
