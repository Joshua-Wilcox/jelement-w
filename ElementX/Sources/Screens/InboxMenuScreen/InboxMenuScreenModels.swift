//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

extension InboxFolder {
    func rooms(in index: [RoomSummary],
               labels: [InboxLabel],
               archive: BeeperInboxSnapshot,
               drafts: [String: ComposerDraftPreview],
               networkID: String? = nil,
               hidesLowPriority: Bool = true,
               showAllActivity: Bool = true,
               filters: Set<RoomListFilter>) -> [RoomSummary] {
        let members: Set<String>
        switch self {
        case .inbox: members = []
        case .archive: members = archive.archivedRoomIDs
        case .drafts: members = Set(drafts.keys)
        case .label(let id): members = labels.first { $0.id == id }?.roomIDs ?? []
        }
        guard self == .inbox || !members.isEmpty else { return [] }
        return index.filter { room in
            if case .label = self, room.isTombstoned { return false }
            guard room.isJoined, room.joinRequestType == nil, !room.isSpace else { return false }
            if let networkID, room.network?.id != networkID { return false }
            if self == .inbox {
                guard !archive.archivedRoomIDs.contains(room.id),
                      !hidesLowPriority || !room.isLowPriority || filters.contains(.lowPriority) else { return false }
            } else if !members.contains(room.id) {
                return false
            }
            return filters.allSatisfy {
                switch $0 {
                case .favourites: room.isFavourite
                case .invites: false
                case .lowPriority: room.isLowPriority
                case .mentions: room.hasUnreadMentions
                case .people: room.isDM ?? room.isDirect
                case .rooms: !(room.isDM ?? room.isDirect)
                case .unanswered: room.isUnanswered
                case .unreads: room.showsUnreadIndicator(showAllActivity: showAllActivity)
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
    case network(ChatNetwork)
    case filter(RoomListFilter)
}

struct InboxLabelRequest {
    var id: UUID?
    var roomIDs: Set<String> = []
}

extension HomeScreenViewState {
    var inboxSelection: SavedInboxFilters? {
        guard selectedSpaceFilter == nil else { return nil }
        return SavedInboxFilters(folder: folder, networkID: selectedNetwork?.id, filters: bindings.filtersState.activeFilters.map(\.rawValue))
    }
}

struct InboxMenuScreenViewState: BindableState {
    var labels: [InboxLabel] = []
    var networks: [ChatNetwork] = []
    var labelReadError = false
    var supportsArchive = false
    var lowPriorityEnabled = false
    var selection: SavedInboxFilters?
    
    func isSelected(_ destination: InboxDestination) -> Bool {
        guard let selection else { return false }
        switch destination {
        case .folder(.inbox): return selection == SavedInboxFilters()
        case .folder(let folder): return selection.folder == folder
        case .network(let network): return selection.networkID == network.id
        case .filter(let filter): return selection.filters.contains(filter.rawValue)
        }
    }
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
