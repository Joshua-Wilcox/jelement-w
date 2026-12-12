//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

/// A quick summary of a Room, useful to describe and give quick informations for the room list
nonisolated struct RoomSummary {
    enum JoinRequestType {
        case invite(inviter: RoomMemberProxyProtocol?)
        case knock
        
        var isInvite: Bool {
            switch self {
            case .invite: true
            default: false
            }
        }
    }
    
    enum LastMessageState { case sending, failed }
    
    enum MessageDirection: Equatable {
        case incoming(senderID: String)
        case outgoing
        
        init?(_ latest: LatestEventValue, serviceMembers: [String] = []) {
            let content: TimelineItemContent
            switch latest {
            case .remote(_, let senderID, let isOwn, _, let remoteContent):
                guard !serviceMembers.contains(senderID) else { return nil }
                self = isOwn ? .outgoing : .incoming(senderID: senderID)
                content = remoteContent
            case .local(_, _, _, let localContent, .hasBeenSent):
                self = .outgoing
                content = localContent
            default:
                return nil
            }
            guard case .msgLike(let item) = content, case .message(let message) = item.kind, !message.isEdited else { return nil }
            switch message.msgType {
            case .text, .emote, .audio, .image, .video, .file, .gallery, .location: break
            case .notice, .other: return nil
            }
        }
    }
    
    let room: Room
    var isDM: Bool?
    var network: ChatNetwork?
    private(set) var bridgedContact: UserProfile?
    private(set) var bridgeRoster: BeeperRoomPresentation.Roster?
    private(set) var bridgePhoto: BridgeContactPhoto?
    private(set) var localContact: UserProfile?
    
    let id: String
    
    let joinRequestType: JoinRequestType?
    let isJoined: Bool
    
    var name: String
    var isDirect: Bool
    let isSpace: Bool
    var avatarURL: URL?
    
    var heroes: [UserProfile]
    let activeMembersCount: UInt
    var joinedMembersCount: UInt?
    
    let lastMessage: AttributedString?
    let lastMessageDate: Date?
    let lastMessageState: LastMessageState?
    var latestMessageDirection: MessageDirection?
    var canReplyToPeer = false
    let unreadMessagesCount: UInt
    let unreadMentionsCount: UInt
    let unreadNotificationsCount: UInt
    var notificationMode: RoomNotificationModeProxy?
    let canonicalAlias: String?
    let alternativeAliases: Set<String>
    
    let hasOngoingCall: Bool
    let activeCallIntent: CallIntent?
    
    var isMarkedUnread: Bool
    var isFavourite: Bool
    var isLowPriority = false
    let isTombstoned: Bool
    
    var isUnanswered: Bool {
        guard isJoined, joinRequestType == nil, !isSpace, !isTombstoned, isDM ?? isDirect,
              canReplyToPeer, activeMembersCount > 1, case .incoming(let senderID) = latestMessageDirection else { return false }
        return bridgedContact.map { $0.id == senderID } ?? true
    }
    
    var hasUnreadMessages: Bool {
        unreadMessagesCount > 0
    }
    
    var hasUnreadMentions: Bool {
        unreadMentionsCount > 0
    }
    
    var hasUnreadNotifications: Bool {
        unreadNotificationsCount > 0
    }
    
    func showsUnreadIndicator(showAllActivity: Bool) -> Bool {
        isMarkedUnread || (showAllActivity && hasUnreadMessages) || ((showAllActivity || !isMuted) && (hasUnreadNotifications || hasUnreadMentions))
    }
    
    var isMuted: Bool {
        notificationMode == .mute
    }
}

nonisolated extension RoomSummary: CustomStringConvertible {
    var description: String {
        """
        RoomSummary: - id: \(id) \
        - isDirect: \(isDirect) \
        - unreadMessagesCount: \(unreadMessagesCount) \
        - unreadMentionsCount: \(unreadMentionsCount) \
        - unreadNotificationsCount: \(unreadNotificationsCount) \
        - notificationMode: \(notificationMode?.rawValue ?? "nil")
        """
    }
    
    /// Used where summaries are shown in a list e.g. message forwarding,
    /// global search, share destination list etc.
    var roomListDescription: String {
        if isDirect {
            return canonicalAlias ?? ""
        }
        
        if let alias = canonicalAlias {
            return alias
        }
        
        guard !heroes.isEmpty else {
            return ""
        }
        
        var heroComponents = heroes.compactMap(\.displayName)
        
        let othersCount = Int(activeMembersCount) - heroes.count
        if othersCount > 0 {
            heroComponents.append(L10n.commonManyMembers(othersCount))
        }
        
        return heroComponents.formatted(.list(type: .and))
    }
}

nonisolated extension RoomSummary {
    /// An empty summary used when the room info is momentarily unavailable (e.g. while the client tears
    /// down on logout). Keeps the diff indices aligned with the SDK instead of crashing.
    nonisolated static func placeholder(room: Room) -> RoomSummary {
        RoomSummary(room: room,
                    id: room.id(),
                    joinRequestType: nil,
                    isJoined: false,
                    name: room.id(),
                    isDirect: false,
                    isSpace: false,
                    avatarURL: nil,
                    heroes: [],
                    activeMembersCount: 0,
                    lastMessage: nil,
                    lastMessageDate: nil,
                    lastMessageState: nil,
                    unreadMessagesCount: 0,
                    unreadMentionsCount: 0,
                    unreadNotificationsCount: 0,
                    notificationMode: nil,
                    canonicalAlias: nil,
                    alternativeAliases: [],
                    hasOngoingCall: false,
                    activeCallIntent: nil,
                    isMarkedUnread: false,
                    isFavourite: false,
                    isTombstoned: false)
    }
    
    init(room: Room, id: String, settingsMode: RoomNotificationModeProxy, hasUnreadMessages: Bool, hasUnreadMentions: Bool, hasUnreadNotifications: Bool) {
        self.room = room
        self.id = id
        let string = "\(settingsMode) - messages: \(hasUnreadMessages) - mentions: \(hasUnreadMentions) - notifications: \(hasUnreadNotifications)"
        name = string
        isDirect = true
        isSpace = false
        avatarURL = nil
        
        heroes = []
        activeMembersCount = 0
        
        lastMessage = AttributedString(string)
        lastMessageDate = .mock
        lastMessageState = nil
        unreadMessagesCount = hasUnreadMessages ? 1 : 0
        unreadMentionsCount = hasUnreadMentions ? 1 : 0
        unreadNotificationsCount = hasUnreadNotifications ? 1 : 0
        notificationMode = settingsMode
        canonicalAlias = nil
        alternativeAliases = []
        hasOngoingCall = false
        activeCallIntent = nil
        
        joinRequestType = nil
        isJoined = true
        isMarkedUnread = false
        isFavourite = false
        isTombstoned = false
    }
    
    enum ContactIdentity: Equatable {
        case local(String)
        case bridged(String, BeeperRoomPresentation.Roster?)
        
        func matches(_ room: RoomInfoProxyProtocol, members: [RoomMemberProxyProtocol], ownID: String) -> Bool {
            guard room.membership == .joined, !room.isSpace, room.successor == nil else { return false }
            switch self {
            case .bridged(let id, let roster):
                guard roster?.matches(room, members: members) != false else { return false }
                return !members.contains { $0.userID == id && $0.isServiceMember }
            case .local(let id):
                guard room.isDM else { return false }
                guard !members.isEmpty else { return true }
                let peers = members.filter { $0.userID != ownID && $0.isActive }
                let people = peers.filter { !$0.isServiceMember }
                return room.activeMembersCount <= peers.count + 1 && people.count == 1 && people.first?.userID == id
            }
        }
    }
    
    var contactIdentity: ContactIdentity? {
        if let bridgedContact { return .bridged(bridgedContact.id, bridgeRoster) }
        return localContact.map { .local($0.id) }
    }
    
    /// Applies the current bridge identity to the SDK’s room summary.
    func applying(_ presentation: BeeperRoomPresentation?) -> RoomSummary {
        var result = self
        result.network = presentation?.network
        guard let presentation else { return result }
        switch presentation.kind {
        case nil, .group:
            result.isDM = false
            result.isDirect = false
        case .direct(let contact):
            // The SDK can observe a fourth participant or a departure before the bridge state reader.
            guard isJoined, joinRequestType == nil, !isSpace, !isTombstoned,
                  activeMembersCount == UInt(presentation.roster?.joinedIDs.count ?? 3),
                  joinedMembersCount == nil || joinedMembersCount == activeMembersCount else {
                result.isDM = false
                result.isDirect = false
                return result
            }
            var contact = contact
            if contact.avatarURL == nil, !presentation.avatarWasCleared {
                let matches = heroes.filter { $0.id == contact.id }
                if matches.count == 1, let url = matches.first?.avatarURL?.bridgeAvatarURL {
                    contact = contact.withAvatarURL(url)
                }
            }
            result.bridgePhoto = BridgeContactPhoto(roomID: id, userID: contact.id, roster: presentation.roster,
                                                    url: contact.avatarURL, wasCleared: presentation.avatarWasCleared)
            result.bridgedContact = contact
            result.bridgeRoster = presentation.roster
            result.isDM = true
            result.isDirect = true
            result.name = contact.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? contact.id
            result.avatarURL = nil
            result.heroes = [contact]
        }
        return result
    }
    
    @MainActor
    mutating func applyLivePhoto(_ photos: BridgeContactPhotos) {
        guard let bridgePhoto, let bridgedContact else { return }
        let url = photos.currentURL(for: bridgePhoto)
        guard url != bridgedContact.avatarURL else { return }
        let updated = bridgedContact.withAvatarURL(url)
        self.bridgedContact = updated
        heroes = [updated]
    }
    
    func contact(ownUserID: String) -> UserProfile? {
        guard joinRequestType == nil, !isSpace, !isTombstoned else { return nil }
        if let bridgedContact {
            return bridgedContact
        }
        guard isDM == true else { return nil }
        let peers = heroes.filter { $0.id != ownUserID }
        return peers.count == 1 ? peers.first : nil
    }
    
    @MainActor
    func applying(_ override: LocalContactOverride, to contact: UserProfile) -> RoomSummary {
        var summary = self
        summary.localContact = override.applying(to: contact)
        summary.name = override.name ?? name
        return summary
    }
    
    var avatar: RoomAvatar {
        guard !isTombstoned else {
            return .tombstoned
        }
        
        if let localContact, localContact.localAvatar != nil || avatarURL == nil {
            return .heroes([localContact])
        }
        if isSpace {
            return .space(id: id, name: name, avatarURL: avatarURL)
        } else if isDirect, avatarURL == nil, heroes.count == 1 {
            return .heroes(heroes)
        } else {
            return .room(id: id, name: name, avatarURL: avatarURL)
        }
    }
    
    var statusEmoji: Character? {
        guard case let .heroes(heroes) = avatar else { return nil }
        return heroes.first?.status.displayed?.emoji
    }
}
