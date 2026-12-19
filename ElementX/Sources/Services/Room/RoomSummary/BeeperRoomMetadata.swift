//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct ChatNetwork: Hashable, Sendable, Identifiable {
    let id: String
    let name: String
}

nonisolated struct BeeperRoomPresentation: Equatable {
    enum Kind: Equatable {
        case direct(UserProfile)
        case group
    }
    
    let kind: Kind?
    var network: ChatNetwork?
    var roster: Roster?
    var avatarWasCleared = false
    
    static var group: Self { Self(kind: .group) }
    
    static func direct(_ contact: UserProfile, joinedIDs: Set<String>? = nil) -> Self {
        Self(kind: .direct(contact), roster: joinedIDs.map { Roster(joinedIDs: $0) })
    }
    
    struct Roster: Equatable {
        let joinedIDs: Set<String>
        
        func matches(_ info: RoomInfoProxyProtocol, members: [RoomMemberProxyProtocol]) -> Bool {
            guard info.membership == .joined, !info.isSpace, info.successor == nil,
                  info.activeMembersCount == joinedIDs.count, info.joinedMembersCount == joinedIDs.count else { return false }
            // A room opens before the SDK has delivered its first member snapshot.
            guard !members.isEmpty else { return true }
            let active = members.filter(\.isActive)
            return active.count == joinedIDs.count && active.allSatisfy { $0.membership == .join } && Set(active.map(\.userID)) == joinedIDs
        }
    }
}

nonisolated struct BeeperRoomMetadata {
    // The SDK callback omits custom room state, account data and raw timeline order.
    static let syncFilter = """
    {
      "presence":{"types":[]},"account_data":{"types":["m.direct"]},
      "room": {
        "ephemeral":{"types":[]},"account_data":{"types":["com.beeper.inbox.done","m.marked_unread","com.famedly.marked_unread"]},
        "timeline":{"limit":50,"types":["m.room.message","m.sticker","m.reaction","m.room.encrypted","m.bridge","uk.half-shot.bridge","io.element.functional_members","m.member_hints","m.room.member"]},
        "state":{"types":["m.bridge","uk.half-shot.bridge","io.element.functional_members","m.member_hints","m.room.member"]}
      }
    }
    """
    
    private var rooms: [String: RoomState] = [:]
    private var directTargets: [String: Set<String>] = [:]
    private var hasMalformedDirectMapping = false
    
    private static func isUserID(_ value: String) -> Bool {
        value.wholeMatch(of: #/@[^@:\s]+:(?:[a-zA-Z0-9.-]+|\[[a-fA-F0-9:]+\])(?::[0-9]+)?/#) != nil
    }
    
    /// Checks the naming convention only. Membership and bridge state must be checked separately.
    static func matchesBeeperNamespace(botID: String, peerID: String) -> Bool {
        guard let bot = botID.wholeMatch(of: #/@(sh-[a-z0-9]+(?:-[a-z0-9]+)*|[a-z]+)bot:beeper\.local/#),
              let peer = peerID.wholeMatch(of: #/@(sh-[a-z0-9]+(?:-[a-z0-9]+)*|[a-z]+)_[a-zA-Z0-9._=+/-]+:beeper\.local/#) else { return false }
        return bot.1 == peer.1
    }
    
    mutating func retainJoinedRooms(_ ids: Set<String>) {
        discardRooms(Set(rooms.keys).union(directTargets.keys).subtracting(ids))
    }
    
    mutating func discardRooms(_ ids: Set<String>) {
        for id in ids {
            rooms[id] = nil
            directTargets[id] = nil
        }
    }
    
    mutating func apply(_ response: Response, ownUserID: String) -> [String: BeeperRoomPresentation] {
        if let event = response.accountData?.events.last(where: { $0.type == "m.direct" }) {
            directTargets.removeAll(keepingCapacity: true)
            hasMalformedDirectMapping = event.content.direct == nil
            for (userID, roomIDs) in event.content.direct ?? [:] {
                for roomID in roomIDs {
                    directTargets[roomID, default: []].insert(userID)
                }
            }
        }
        
        discardRooms(Set((response.rooms?.leave ?? [:]).keys))
        for (roomID, room) in response.rooms?.join ?? [:] {
            let state = room.state?.events ?? []
            for (offset, event) in (state + (room.timeline?.events ?? [])).enumerated() {
                guard let key = event.stateKey else { continue }
                switch event.type {
                case "m.bridge", "uk.half-shot.bridge":
                    let bridgeKey = BridgeKey(type: event.type, key: key)
                    rooms[roomID, default: RoomState()].updateBridge(bridgeKey, info: event.content.bridge)
                case "io.element.functional_members", "m.member_hints":
                    guard key.isEmpty else { continue }
                    rooms[roomID, default: RoomState()].updateHints(type: event.type, members: event.content.serviceMembers)
                case "m.room.member":
                    rooms[roomID, default: RoomState()].updateMember(key, event: event, ownUserID: ownUserID, inTimeline: offset >= state.count)
                default:
                    break
                }
            }
        }
        
        return rooms.reduce(into: [:]) { result, entry in
            let targets: Set<String>? = hasMalformedDirectMapping ? nil : directTargets[entry.key] ?? []
            result[entry.key] = entry.value.presentation(ownUserID: ownUserID, directTargets: targets)
        }
    }
    
    private struct BridgeKey: Hashable {
        let type: String
        let key: String
    }
    
    private struct RoomState {
        var bridges: [BridgeKey: BridgeInfo] = [:]
        private var hints: [String: Set<String>] = [:]
        private var invalidHints = Set<String>()
        
        private var serviceMembers: Set<String>? {
            guard invalidHints.isEmpty else { return nil }
            guard let first = hints.values.first else { return [] }
            return hints.values.allSatisfy { $0 == first } ? first : nil
        }
        
        private struct Member {
            let profile: UserProfile
            let eventID: String?
            let avatarWasCleared: Bool
        }
        
        private var members: [String: Member] = [:]
        var pendingMembers: Set<String> = []
        private var hasKnownGroup = false
        private var hasBeeperBot = false
        
        mutating func updateBridge(_ key: BridgeKey, info: BridgeInfo?) {
            bridges[key] = info
            // Losing a group's modern alias must not reinterpret its ambiguous legacy "dm" marker.
            if bridges.values.contains(where: { $0.bridge?.isGroup == true }) {
                hasKnownGroup = true
            } else if info?.bridge?.roomType == "dm" {
                hasKnownGroup = false
            }
        }
        
        mutating func updateHints(type: String, members: Set<String>?) {
            guard let members else {
                invalidHints.insert(type)
                return
            }
            invalidHints.remove(type)
            hints[type] = members.isEmpty ? nil : members
        }
        
        mutating func updateMember(_ userID: String, event: Event, ownUserID: String, inTimeline: Bool) {
            let content = event.content
            let previous = members[userID]
            // The state bootstrap and the first archive delta can deliver the same event.
            if let id = event.memberEventID, previous?.eventID == id { return }
            pendingMembers.remove(userID)
            switch content.membership {
            case "join":
                let replaced = previous != nil && (inTimeline || (previous?.eventID != nil && event.memberEventID != nil))
                let removed = content.hasAvatarField || previous?.avatarWasCleared == true || previous?.profile.avatarURL != nil || replaced
                let profile = UserProfile(userID: userID, displayName: content.displayName, avatarURL: content.avatarURL)
                members[userID] = Member(profile: profile, eventID: event.memberEventID,
                                         avatarWasCleared: content.avatarURL == nil && removed)
            case "leave", "ban":
                members[userID] = nil
            default:
                members[userID] = nil
                pendingMembers.insert(userID)
            }
            
            // The trio can first appear when another participant leaves.
            if !hasBeeperBot, members.count == 3, members[ownUserID] != nil {
                let others = members.keys.filter { $0 != ownUserID }
                hasBeeperBot = others.contains { bot in
                    bot.hasSuffix("bot:beeper.local") && others.contains { BeeperRoomMetadata.matchesBeeperNamespace(botID: bot, peerID: $0) }
                }
            }
        }
        
        func presentation(ownUserID: String, directTargets: Set<String>?) -> BeeperRoomPresentation? {
            let kind = roomKind(ownUserID: ownUserID, directTargets: directTargets)
            let network = agreedNetwork
            // Keep unresolved portals distinct from ordinary Matrix rooms, even without a protocol badge.
            guard kind != nil || network != nil || !bridges.isEmpty || hasBeeperBot else { return nil }
            var presentation = BeeperRoomPresentation(kind: kind, network: network)
            if case .direct(let peer) = kind {
                presentation.roster = .init(joinedIDs: Set(members.keys))
                presentation.avatarWasCleared = members[peer.id]?.avatarWasCleared == true
            }
            return presentation
        }
        
        private var agreedNetwork: ChatNetwork? {
            guard let network = bridges.values.first?.network,
                  bridges.values.allSatisfy({ $0.network == network }) else { return nil }
            return network
        }
        
        private func roomKind(ownUserID: String, directTargets: Set<String>?) -> BeeperRoomPresentation.Kind? {
            let metadata = bridges.values.compactMap(\.bridge)
            if metadata.contains(where: \.isGroup) || hasKnownGroup { return .group }
            guard metadata.count == bridges.count, let directTargets, members[ownUserID] != nil, members.count <= 3,
                  pendingMembers.isEmpty, let serviceMembers, !serviceMembers.contains(ownUserID) else { return nil }
            
            guard let bridge = metadata.first else {
                return namespaceKind(ownUserID: ownUserID, directTargets: directTargets, serviceMembers: serviceMembers)
            }
            guard bridge.bot != ownUserID, metadata.allSatisfy({ $0.bot == bridge.bot }),
                  Set(metadata.compactMap(\.protocolID)).count <= 1 else { return nil }
            
            let candidates = members.filter { userID, _ in
                userID != ownUserID && userID != bridge.bot && !serviceMembers.contains(userID)
            }
            guard candidates.count == 1, let contact = candidates.values.first?.profile, BeeperRoomMetadata.isUserID(contact.id),
                  directTargets.isEmpty || directTargets == [contact.id] else { return nil }
            
            // Older portals can omit both the v2 type and m.direct. The creator may be the peer.
            let isExplicit = metadata.contains { $0.roomType == "dm" }
            if members[bridge.bot] != nil {
                guard members.count == 3, serviceMembers.isSubset(of: [bridge.bot]) else { return nil }
                let corroborated = metadata.contains { $0.creator == contact.id } || serviceMembers.contains(bridge.bot) ||
                    BeeperRoomMetadata.matchesBeeperNamespace(botID: bridge.bot, peerID: contact.id)
                guard isExplicit || corroborated else { return nil }
            } else if !isExplicit, directTargets != [contact.id] {
                return nil
            }
            return .direct(contact)
        }
        
        private func namespaceKind(ownUserID: String, directTargets: Set<String>, serviceMembers: Set<String>) -> BeeperRoomPresentation.Kind? {
            guard members.count == 3 else { return nil }
            let others = members.keys.filter { $0 != ownUserID }
            for bot in others where serviceMembers.isSubset(of: [bot]) {
                guard let peer = others.first(where: { $0 != bot }),
                      directTargets.isEmpty || directTargets == [peer],
                      BeeperRoomMetadata.matchesBeeperNamespace(botID: bot, peerID: peer),
                      let contact = members[peer]?.profile else { continue }
                return .direct(contact)
            }
            return nil
        }
    }
    
    fileprivate struct BridgeInfo {
        let bridge: Bridge?
        let network: ChatNetwork?
        
        fileprivate enum CodingKeys: String, CodingKey {
            case bot = "bridgebot"
            case creator
            case bridgeProtocol = "protocol"
            case legacyRoomType = "com.beeper.room_type"
            case roomType = "com.beeper.room_type.v2"
        }
        
        private struct IgnoredField: Decodable {
            init(from decoder: any Decoder) { }
        }
        
        init?(event: KeyedDecodingContainer<Event.CodingKeys>) {
            guard let content = try? event.nestedContainer(keyedBy: CodingKeys.self, forKey: .content),
                  let bot = try? content.decode(String.self, forKey: .bot), !bot.isEmpty else {
                // Only an empty object clears the key. A malformed replacement must block consensus.
                if let fields = try? event.decode([String: IgnoredField].self, forKey: .content), fields.isEmpty { return nil }
                bridge = nil
                network = nil
                return
            }
            bridge = Bridge(bot: bot, content: content)
            network = try? content.decode(BridgeProtocol.self, forKey: .bridgeProtocol).network(bridgeBot: bot)
        }
    }
    
    fileprivate struct Bridge {
        let bot: String
        let creator: String?
        let roomType: String?
        let isGroup: Bool
        let protocolID: String?
        
        private struct ProtocolIdentity: Decodable {
            let id: String
        }
        
        init?(bot: String, content: KeyedDecodingContainer<BridgeInfo.CodingKeys>) {
            guard BeeperRoomMetadata.isUserID(bot) else { return nil }
            self.bot = bot
            do {
                creator = try content.decodeIfPresent(String.self, forKey: .creator)
                roomType = content.contains(.roomType) ? try content.decode(String.self, forKey: .roomType) : nil
                let legacy = content.contains(.legacyRoomType) ? try content.decode(String.self, forKey: .legacyRoomType) : nil
                isGroup = [roomType, legacy].compactMap { $0 }.contains { $0 != "dm" }
                if !isGroup, content.contains(.bridgeProtocol) {
                    let identity = try content.decode(ProtocolIdentity.self, forKey: .bridgeProtocol)
                    guard !identity.id.isEmpty else { return nil }
                    protocolID = identity.id
                } else {
                    protocolID = nil
                }
            } catch {
                return nil
            }
        }
    }
    
    private struct BridgeProtocol: Decodable {
        let id: String
        let displayName: String
        
        enum CodingKeys: String, CodingKey {
            case id
            case displayName = "displayname"
        }
        
        func network(bridgeBot: String) -> ChatNetwork? {
            let parts = bridgeBot.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].hasPrefix("@"), parts[0].count > 1, !parts[1].isEmpty,
                  bridgeBot.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                  (1...128).contains(id.utf8.count),
                  id.first?.isLetter == true || id.first?.isNumber == true,
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._/".contains($0)) }),
                  displayName.utf8.count <= 128,
                  displayName.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            let name = displayName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard (1...32).contains(name.count) else { return nil }
            return ChatNetwork(id: id, name: name)
        }
    }
    
    struct Response: Decodable {
        let nextBatch: String
        let rooms: Rooms?
        let accountData: Events?
        
        enum CodingKeys: String, CodingKey {
            case nextBatch = "next_batch"
            case rooms
            case accountData = "account_data"
        }
    }
    
    struct Rooms: Decodable {
        let join: [String: JoinedRoom]?
        let leave: [String: LossyRecord<JoinedRoom>]?
        
        enum CodingKeys: String, CodingKey { case join, leave }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            join = try container.decodeIfPresent([String: LossyRecord<JoinedRoom>].self, forKey: .join)?.compactMapValues(\.value)
            leave = try container.decodeIfPresent([String: LossyRecord<JoinedRoom>].self, forKey: .leave)
        }
    }
    
    struct JoinedRoom: Decodable {
        let state: Events?
        let timeline: Events?
        let accountData: Events?
        
        enum CodingKeys: String, CodingKey {
            case state, timeline
            case accountData = "account_data"
        }
        
        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            state = try? fields.decode(Events.self, forKey: .state)
            timeline = try? fields.decode(Events.self, forKey: .timeline)
            accountData = try? fields.decode(Events.self, forKey: .accountData)
        }
    }
    
    struct Events: Decodable {
        let events: [Event]
        let limited: Bool?
        let hasMalformedEvents: Bool
        let previousBatch: String?
        
        enum CodingKeys: String, CodingKey {
            case events, limited
            case previousBatch = "prev_batch"
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let records = try container.decode([LossyRecord<Event>].self, forKey: .events)
            events = records.compactMap(\.value)
            hasMalformedEvents = events.count != records.count || events.contains { $0.inbox == nil }
            limited = try container.decodeIfPresent(Bool.self, forKey: .limited)
            previousBatch = try container.decodeIfPresent(String.self, forKey: .previousBatch)
        }
    }
    
    struct Event: Decodable {
        let type: String
        let stateKey: String?
        let memberEventID: String?
        let content: Content
        let inbox: BeeperInboxEvent?
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            stateKey = try container.decodeIfPresent(String.self, forKey: .stateKey)
            memberEventID = type == "m.room.member" ? try? container.decode(String.self, forKey: .eventID) : nil
            if type == "m.bridge" || type == "uk.half-shot.bridge" {
                content = Content(bridge: BridgeInfo(event: container))
            } else if type == "m.direct" {
                // An unrelated malformed entry cannot erase valid targets or hide a conflicting room reference.
                let mapping = try? container.decode([String: LossyRecord<[LossyRecord<String>]>].self, forKey: .content)
                content = Content(bridge: nil, direct: mapping?.compactMapValues { $0.value?.compactMap(\.value) })
            } else {
                content = try container.decode(Content.self, forKey: .content)
            }
            inbox = try? BeeperInboxEvent(from: decoder)
        }
        
        enum CodingKeys: String, CodingKey {
            case type, content
            case stateKey = "state_key"
            case eventID = "event_id"
        }
    }
    
    struct Content: Decodable {
        fileprivate let bridge: BridgeInfo?
        
        let membership: String?
        let displayName: String?
        let avatarURL: URL?
        let hasAvatarField: Bool
        let serviceMembers: Set<String>?
        let direct: [String: [String]]?
        
        enum CodingKeys: String, CodingKey {
            case membership
            case displayName = "displayname"
            case avatarURL = "avatar_url"
            case serviceMembers = "service_members"
        }
        
        fileprivate init(bridge: BridgeInfo?, direct: [String: [String]]? = nil) {
            self.bridge = bridge
            membership = nil
            displayName = nil
            avatarURL = nil
            hasAvatarField = false
            serviceMembers = nil
            self.direct = direct
        }
        
        init(from decoder: any Decoder) throws {
            let content = try decoder.container(keyedBy: CodingKeys.self)
            bridge = nil
            membership = try? content.decode(String.self, forKey: .membership)
            displayName = try? content.decode(String.self, forKey: .displayName)
            hasAvatarField = content.contains(.avatarURL)
            avatarURL = (try? content.decode(URL.self, forKey: .avatarURL))?.bridgeAvatarURL
            serviceMembers = content.contains(.serviceMembers) ? try? content.decode(Set<String>.self, forKey: .serviceMembers) : []
            direct = nil
        }
    }
}
