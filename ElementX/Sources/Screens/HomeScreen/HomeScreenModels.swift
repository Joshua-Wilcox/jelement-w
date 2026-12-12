//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

enum HomeScreenViewModelAction {
    case presentRoom(roomIdentifier: String)
    case detachRoom(roomIdentifier: String)
    case presentRoomDetails(roomIdentifier: String)
    case presentReportRoom(roomIdentifier: String)
    case presentDeclineAndBlock(userID: String, roomID: String)
    case presentSpace(SpaceRoomListProxyProtocol)
    case roomLeft(roomIdentifier: String)
    case transferOwnership(roomIdentifier: String)
    case presentRecoveryKeyScreen
    case presentEncryptionResetScreen
    case presentSettingsScreen
    case presentFeedbackScreen
    case presentStartChatScreen
    case label(InboxLabelRequest)
    case addAccount
}

enum HomeScreenViewAction {
    case selection(InboxSelection.Action)
    case showInbox(InboxDestination)
    case setNetwork(ChatNetwork?)
    case reloadLabels
    case toggleLabel(roomID: String, labelID: UUID)
    case archive(roomID: String, restore: Bool)
    case selectRoom(roomIdentifier: String)
    case detachRoom(roomIdentifier: String)
    case showRoomDetails(roomIdentifier: String)
    case leaveRoom(roomIdentifier: String)
    case confirmLeaveRoom(roomIdentifier: String)
    case reportRoom(roomIdentifier: String)
    case showSettings
    case startChat
    case setupRecovery
    case confirmRecoveryKey
    case resetEncryption
    case skipRecoveryKeyConfirmation
    case dismissNewSoundBanner
    case screenAppeared
    case screenDisappeared
    case sceneActive(Bool)
    case multiAccountAnnouncementAppeared
    case dismissMultiAccountAnnouncement
    case label(InboxLabelRequest)
    case addAccount
    case roomVisibilityChanged(id: String, pinned: Bool, visible: Bool)
    case movePin(String, to: String)
    case spaceFilters
    case markRoomAsUnread(roomIdentifier: String)
    case markRoomAsRead(roomIdentifier: String)
    case setMuted(roomID: String, muted: Bool)
    case setLowPriority(roomID: String, isLowPriority: Bool)
    case markRoomAsFavourite(roomIdentifier: String, isFavourite: Bool)
    
    case acceptInvite(roomIdentifier: String)
    case declineInvite(roomIdentifier: String)
}

enum HomeScreenRoomListMode: CustomStringConvertible {
    /// Shows nothing briefly on launch as the cached rooms usually publish in time to go straight to them.
    case awaitingCachedRooms
    case skeletons
    case empty
    case rooms
    
    var description: String {
        switch self {
        case .awaitingCachedRooms:
            return "Awaiting cached rooms"
        case .skeletons:
            return "Showing placeholders"
        case .empty:
            return "Showing empty state"
        case .rooms:
            return "Showing rooms"
        }
    }
}

enum HomeScreenSecurityBannerMode: Equatable {
    case none
    case dismissed
    case show(HomeScreenRecoveryKeyConfirmationBanner.State)
    
    var isDismissed: Bool {
        switch self {
        case .dismissed: true
        default: false
        }
    }
    
    var isShown: Bool {
        switch self {
        case .show: true
        default: false
        }
    }
}

struct HomeScreenViewState: BindableState {
    let typing = InboxTypingViewport()
    var userProfile: UserProfile
    
    var securityBannerMode = HomeScreenSecurityBannerMode.none
    var shouldShowNewSoundBanner = false
    
    var networks: [ChatNetwork] = []
    var selectedNetwork: ChatNetwork?
    var preferences = InboxPreferences()
    var folder: InboxFolder = .inbox
    var labels: [InboxLabel] = []
    var labelReadError = false
    var indexReady = false
    
    enum FolderNotice { case loading, incomplete, labelsUnavailable, empty }
    
    var folderNotice: FolderNotice {
        if case .label = folder, labelReadError { return .labelsUnavailable }
        if inFolder, !indexReady { return .loading }
        if folder == .archive {
            if archive.isCatchingUp { return .loading }
            if !archive.incompleteRoomIDs.isEmpty || !archive.archivedRoomIDs.isEmpty { return .incomplete }
        }
        return .empty
    }
    
    var supportsArchive = false
    var archive = BeeperInboxSnapshot()
    var inFolder: Bool { (folder != .inbox || selectedNetwork != nil) && !bindings.isSearchFieldFocused }
    var folderTitle: String { folder.title(in: labels) }
    
    var showsFolderEmptyState: Bool {
        guard !bindings.isSearchFieldFocused, selectedSpaceFilter == nil, visibleRooms.isEmpty,
              !usesPinGrid || sections.pinned.isEmpty else { return false }
        if inFolder, folderNotice == .labelsUnavailable { return true }
        return !bindings.filtersState.isFiltering && selectedNetwork == nil && (inFolder || roomListMode == .rooms)
    }
    
    var rooms: [HomeScreenRoom] = []
    var sections = InboxRoomSections<HomeScreenRoom>([]) { _ in false }
    var showsPinnedChats = true
    
    var usesPinGrid: Bool {
        folder == .inbox && selectedNetwork == nil && showsPinnedChats && !bindings.isSearchFieldFocused && bindings.searchQuery.isEmpty &&
            !bindings.filtersState.isFiltering && selectedSpaceFilter == nil
    }
    
    var roomListMode: HomeScreenRoomListMode = .awaitingCachedRooms
    
    var pendingRoomActions: Set<String> = []
    var pendingTagRoomIDs: Set<String> = []
    var lowPriorityEnabled = false
    
    var hasPendingInvitations = false
    
    var selection: InboxSelection?
    var selectedRoomID: String?
    
    var hideInviteAvatars = false
    
    var reportRoomEnabled = false
    
    var shouldShowSpaceFilters = false
    var selectedSpaceFilter: SpaceServiceFilter? {
        didSet { bindings.filtersState.isSpaceSelected = selectedSpaceFilter != nil }
    }
    
    /// Inline room list search is disabled when the dedicated global search tab is shown instead (see `UserSessionFlowCoordinator`).
    var isRoomListSearchEnabled = true
    
    var visibleRooms: [HomeScreenRoom] {
        if roomListMode == .skeletons || roomListMode == .awaitingCachedRooms {
            return placeholderRooms
        }
        
        return rooms
    }
    
    var bindings: HomeScreenViewStateBindings
    
    var placeholderRooms: [HomeScreenRoom] {
        (1...10).map { _ in
            HomeScreenRoom.placeholder()
        }
    }
    
    /// Used to hide all the rooms when the search field is focused and the query is empty
    var shouldHideRoomList: Bool {
        bindings.isSearchFieldFocused && bindings.searchQuery.isEmpty
    }
    
    var shouldShowEmptyFilterState: Bool {
        !bindings.isSearchFieldFocused &&
            (bindings.filtersState.isFiltering || selectedSpaceFilter != nil || selectedNetwork != nil) &&
            visibleRooms.isEmpty
    }
    
    var shouldShowFilters: Bool {
        !bindings.isSearchFieldFocused && roomListMode == .rooms
    }
    
    var shouldShowBanner: Bool {
        securityBannerMode.isShown || shouldShowNewSoundBanner
    }
}

struct HomeScreenViewStateBindings {
    var filtersState: RoomListFiltersState
    var searchQuery = ""
    var isSearchFieldFocused = false
    
    var alertInfo: AlertInfo<UUID>?
    var leaveRoomAlertItem: LeaveRoomAlertItem?
    
    var spaceFiltersViewModel: ChatsSpaceFiltersScreenViewModel?
    var isPresentingMultiAccountAnnouncement = false
}

enum CallBadgeType {
    case voice, video, none
}

struct HomeScreenRoom: Identifiable, Equatable {
    enum RoomType: Equatable {
        case placeholder
        case room
        case invite(inviterDetails: RoomInviterDetails?)
        case knock
    }
    
    static let placeholderLastMessage = AttributedString("Hidden last message")
    
    /// The list item identifier is it's room identifier.
    let id: String
    
    /// The real room identifier this item points to
    let roomID: String?
    
    let type: RoomType
    
    var inviter: RoomInviterDetails? {
        if case .invite(let inviter) = type {
            return inviter
        }
        return nil
    }
    
    let badges: Badges
    struct Badges: Equatable {
        let isDotShown: Bool
        let notificationCount: UInt
        let isMentionShown: Bool
        let isMuteShown: Bool
        let callBadgeType: CallBadgeType
    }
    
    let name: String
    
    let isDirect: Bool
    
    let isHighlighted: Bool
    
    let isFavourite: Bool
    var isSelectable = false
    var isLowPriority = false
    var network: ChatNetwork?
    var draft: ComposerDraftPreview?
    
    let timestamp: String?
    
    let lastMessage: AttributedString?
    
    enum LastMessageState { case sending, failed }
    let lastMessageState: LastMessageState?
    
    let avatar: RoomAvatar
    
    let statusEmoji: Character?
    
    let canonicalAlias: String?
    
    let isTombstoned: Bool
    
    var displayedLastMessage: AttributedString? {
        if isTombstoned {
            return AttributedString(L10n.screenRoomlistTombstonedRoomDescription)
        } else if lastMessageState == .failed {
            return AttributedString(L10n.commonMessageFailedToSend)
        } else if let draft, lastMessageState == nil {
            var prefix = AttributedString(UntranslatedL10n.screenRoomlistDraftPrefixIos)
            prefix.foregroundColor = JelementStyle.accent
            return prefix + AttributedString(" " + (draft.plainText.isEmpty ? L10n.actionReply : draft.plainText))
        } else {
            return lastMessage
        }
    }
    
    static func placeholder() -> HomeScreenRoom {
        HomeScreenRoom(id: UUID().uuidString,
                       roomID: nil,
                       type: .placeholder,
                       badges: .init(isDotShown: false, notificationCount: 0, isMentionShown: false, isMuteShown: false, callBadgeType: .none),
                       name: "Placeholder room name",
                       isDirect: false,
                       isHighlighted: false,
                       isFavourite: false,
                       timestamp: "Now",
                       lastMessage: placeholderLastMessage,
                       lastMessageState: nil,
                       avatar: .room(id: "", name: "", avatarURL: nil),
                       statusEmoji: nil,
                       canonicalAlias: nil,
                       isTombstoned: false)
    }
}

struct InboxRowPresentation {
    let room: HomeScreenRoom
    let preferences: InboxPreferences
    
    enum UnreadBadge: Equatable {
        case none
        case dot
        case count(UInt)
    }
    
    var unreadBadge: UnreadBadge {
        guard room.badges.isDotShown else { return .none }
        guard !preferences.usesMinimalInbox, room.isHighlighted, room.badges.notificationCount > 0 else { return .dot }
        return .count(room.badges.notificationCount)
    }
    
    var timestamp: String? { preferences.usesMinimalInbox ? nil : room.timestamp }
    var message: AttributedString? { preferences.usesMinimalInbox ? nil : room.displayedLastMessage }
    
    func showsTyping(in viewport: InboxTypingViewport?) -> Bool {
        !preferences.usesMinimalInbox && viewport?.showsIndicator(for: room) == true
    }
}

extension HomeScreenRoom {
    init(summary: RoomSummary,
         showAllActivity: Bool = true,
         seenInvites: Set<String> = []) {
        let roomID = summary.id
        
        let isUnseenInvite = summary.joinRequestType?.isInvite == true && !seenInvites.contains(roomID)
        
        let isDotShown = summary.showsUnreadIndicator(showAllActivity: showAllActivity) || isUnseenInvite
        
        let isMentionShown = summary.hasUnreadMentions && !summary.isMuted
        let isMuteShown = summary.isMuted
        let isHighlighted = summary.isMarkedUnread || (!summary.isMuted && (summary.hasUnreadNotifications || summary.hasUnreadMentions)) || isUnseenInvite
        
        let callBadge = if summary.hasOngoingCall {
            summary.activeCallIntent == .audio ? CallBadgeType.voice : CallBadgeType.video
        } else {
            CallBadgeType.none
        }
        
        let type: HomeScreenRoom.RoomType = switch summary.joinRequestType {
        case .invite(let inviter): .invite(inviterDetails: inviter.map(RoomInviterDetails.init))
        case .knock: .knock
        case .none: .room
        }
        
        self.init(id: roomID,
                  roomID: summary.id,
                  type: type,
                  badges: .init(isDotShown: isDotShown,
                                notificationCount: summary.unreadNotificationsCount,
                                isMentionShown: isMentionShown,
                                isMuteShown: isMuteShown,
                                callBadgeType: callBadge),
                  name: summary.name,
                  isDirect: summary.isDirect,
                  isHighlighted: isHighlighted,
                  isFavourite: summary.isFavourite,
                  isSelectable: summary.isJoined && !summary.isSpace && summary.joinRequestType == nil && !summary.isTombstoned,
                  isLowPriority: summary.isLowPriority,
                  network: summary.network,
                  timestamp: summary.lastMessageDate?.formattedMinimal(),
                  lastMessage: summary.lastMessage,
                  lastMessageState: summary.homeScreenLastMessageState,
                  avatar: summary.avatar,
                  statusEmoji: summary.statusEmoji,
                  canonicalAlias: summary.canonicalAlias,
                  isTombstoned: summary.isTombstoned)
    }
}

private extension RoomSummary {
    var homeScreenLastMessageState: HomeScreenRoom.LastMessageState? {
        if isTombstoned {
            nil
        } else {
            switch lastMessageState {
            case .sending: .sending
            case .failed: .failed
            case .none: .none
            }
        }
    }
}

enum InboxPinProjection {
    static func publisher(index: CurrentValuePublisher<[RoomSummary], Never>,
                          enabled: Bool,
                          hidesLowPriority: Bool,
                          showAllActivity: Bool) -> AnyPublisher<[HomeScreenRoom], Never> {
        guard enabled else {
            return Just([]).receive(on: DispatchQueue.main).eraseToAnyPublisher()
        }
        return candidates(index: index, hidesLowPriority: hidesLowPriority)
            .receive(on: DispatchQueue.main)
            .map { rooms in rooms.map { HomeScreenRoom(summary: $0, showAllActivity: showAllActivity) } }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    
    private nonisolated static func candidates(index: CurrentValuePublisher<[RoomSummary], Never>,
                                               hidesLowPriority: Bool) -> AnyPublisher<[RoomSummary], Never> {
        index.receive(on: DispatchQueue(label: "HomeScreen.pinProjection", qos: .userInitiated))
            .map { rooms in
                rooms.filter {
                    $0.isFavourite && $0.isJoined && !$0.isSpace && $0.joinRequestType == nil && (!hidesLowPriority || !$0.isLowPriority)
                }
            }
            .eraseToAnyPublisher()
    }
}
