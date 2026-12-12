//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum BeeperRoomPresentation: Equatable {
    case direct(UserProfile)
    case group
}

nonisolated struct BeeperRoomMetadata {
    private static let functionalMembersType = "io.element.functional_members"
    
    // The SDK callback omits custom room state, account data and raw timeline order.
    static let syncFilter = """
    {
      "presence":{"types":[]},"account_data":{"types":["m.direct"]},
      "room": {
        "ephemeral":{"types":[]},"account_data":{"types":["com.beeper.inbox.done","m.marked_unread","com.famedly.marked_unread"]},
        "timeline":{"limit":50,"types":["m.room.message","m.sticker","m.reaction","m.room.encrypted","m.bridge","uk.half-shot.bridge","io.element.functional_members","m.room.member"]},
        "state":{"types":["m.bridge","uk.half-shot.bridge","io.element.functional_members","m.room.member"]}
      }
    }
    """
    
    private var rooms: [String: RoomState] = [:]
    private var directTargets: [String: Set<String>] = [:]
    
    mutating func apply(_ response: Response, ownUserID: String) -> [String: BeeperRoomPresentation] {
        if let direct = response.accountData?.events.last(where: { $0.type == "m.direct" })?.content.direct {
            directTargets.removeAll(keepingCapacity: true)
            for (userID, roomIDs) in direct {
                for roomID in roomIDs {
                    directTargets[roomID, default: []].insert(userID)
                }
            }
        }
        
        for roomID in (response.rooms?.leave ?? [:]).keys {
            rooms.removeValue(forKey: roomID)
        }
        for (roomID, room) in response.rooms?.join ?? [:] {
            for event in (room.state?.events ?? []) + (room.timeline?.events ?? []) {
                guard let key = event.stateKey else { continue }
                switch event.type {
                case "m.bridge", "uk.half-shot.bridge":
                    let bridgeKey = BridgeKey(type: event.type, key: key)
                    rooms[roomID, default: RoomState()].bridges[bridgeKey] = event.content.bridge
                case Self.functionalMembersType where key.isEmpty:
                    rooms[roomID, default: RoomState()].serviceMembers = Set(event.content.serviceMembers ?? [])
                case "m.room.member":
                    rooms[roomID, default: RoomState()].members[key] = event.content.membership == "join"
                        ? UserProfile(userID: key, displayName: event.content.displayName, avatarURL: event.content.avatarURL)
                        : nil
                default:
                    break
                }
            }
        }
        
        return rooms.reduce(into: [:]) { result, entry in
            result[entry.key] = entry.value.presentation(ownUserID: ownUserID, directTargets: directTargets[entry.key] ?? [])
        }
    }
    
    private struct BridgeKey: Hashable {
        let type: String
        let key: String
    }
    
    private struct RoomState {
        var bridges: [BridgeKey: Bridge] = [:]
        var serviceMembers: Set<String> = []
        var members: [String: UserProfile] = [:]
        
        func presentation(ownUserID: String, directTargets: Set<String>) -> BeeperRoomPresentation? {
            let metadata = Set(bridges.values)
            guard metadata.count == 1, let bridge = metadata.first else { return nil }
            if let type = bridge.roomType, type != "dm" {
                return .group
            }
            let candidates = members.filter { userID, _ in
                userID != ownUserID && userID != bridge.bot && !serviceMembers.contains(userID)
            }
            guard members[ownUserID] != nil, candidates.count == 1, let contact = candidates.values.first,
                  bridge.roomType == "dm" || directTargets == [contact.id] else {
                return nil
            }
            return .direct(contact)
        }
    }
    
    fileprivate struct Bridge: Hashable {
        let bot: String
        let roomType: String?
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
        let content: Content
        let inbox: BeeperInboxEvent?
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            stateKey = try container.decodeIfPresent(String.self, forKey: .stateKey)
            content = try container.decode(Content.self, forKey: .content)
            inbox = try? BeeperInboxEvent(from: decoder)
        }
        
        enum CodingKeys: String, CodingKey {
            case type, content
            case stateKey = "state_key"
        }
    }
    
    struct Content: Decodable {
        fileprivate var bridge: Bridge? {
            guard let bot, !bot.isEmpty else { return nil }
            return Bridge(bot: bot, roomType: roomType)
        }
        
        let bot: String?
        let roomType: String?
        let membership: String?
        let displayName: String?
        let avatarURL: URL?
        let serviceMembers: [String]?
        let direct: [String: [String]]?
        
        enum CodingKeys: String, CodingKey {
            case bot = "bridgebot"
            case roomType = "com.beeper.room_type.v2"
            case membership
            case displayName = "displayname"
            case avatarURL = "avatar_url"
            case serviceMembers = "service_members"
        }
        
        init(from decoder: any Decoder) throws {
            let content = try decoder.container(keyedBy: CodingKeys.self)
            bot = try? content.decode(String.self, forKey: .bot)
            roomType = try? content.decode(String.self, forKey: .roomType)
            membership = try? content.decode(String.self, forKey: .membership)
            displayName = try? content.decode(String.self, forKey: .displayName)
            avatarURL = (try? content.decode(URL.self, forKey: .avatarURL)).flatMap { $0.scheme == "mxc" ? $0 : nil }
            serviceMembers = try? content.decode([String].self, forKey: .serviceMembers)
            direct = try? decoder.singleValueContainer().decode([String: [String]].self)
        }
    }
}
