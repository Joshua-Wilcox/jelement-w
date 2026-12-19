//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// A filtered reader may resume only at a position processed by the SDK.
nonisolated enum BeeperSyncCoverage: Equatable {
    case covered, retry, refresh
    
    init(since: String?, sdkAnchor: String, response: String) {
        if response == sdkAnchor {
            self = .covered
        } else if response == since {
            self = .retry
        } else {
            self = .refresh
        }
    }
}

/// Retains membership keys even when a malformed room payload cannot be reduced.
nonisolated struct BeeperInboxBatch: Decodable {
    let response: BeeperRoomMetadata.Response
    let joinedRoomIDs: Set<String>
    
    private enum Keys: CodingKey { case rooms, join }
    private struct Entry: Decodable { init(from decoder: any Decoder) { } }
    
    init(from decoder: any Decoder) throws {
        response = try BeeperRoomMetadata.Response(from: decoder)
        let root = try decoder.container(keyedBy: Keys.self)
        if root.contains(.rooms) {
            let rooms = try root.nestedContainer(keyedBy: Keys.self, forKey: .rooms)
            let joined = try rooms.decodeIfPresent([String: Entry].self, forKey: .join) ?? [:]
            joinedRoomIDs = Set(joined.keys)
        } else {
            joinedRoomIDs = []
        }
    }
    
    static var presentationFilter: String {
        get throws {
            var filter = try JSONDecoder().decode(Filter.self, from: Data(BeeperRoomMetadata.syncFilter.utf8))
            filter.room.accountData.types = []
            filter.room.timeline.types = filter.room.state.types
            filter.room.timeline.limit = 20
            return try filter.encoded()
        }
    }
    
    static func refreshFilter(changedRooms: Set<String>?) throws -> String {
        var filter = try JSONDecoder().decode(Filter.self, from: Data(BeeperRoomMetadata.syncFilter.utf8))
        filter.accountData.types.append("m.push_rules")
        // Keep the inline URL small. Room account data lacks room_id on this Synapse path.
        if let changedRooms, changedRooms.reduce(0, { $0 + $1.utf8.count }) < 1024 {
            let rooms = changedRooms.sorted()
            filter.room.state.rooms = rooms
            filter.room.timeline.rooms = rooms
        }
        return try filter.encoded()
    }
    
    private struct Filter: Codable {
        var presence: Events
        var accountData: Events
        var room: Room
        
        enum CodingKeys: String, CodingKey { case presence, room, accountData = "account_data" }
        
        func encoded() throws -> String {
            guard let json = try String(data: JSONEncoder().encode(self), encoding: .utf8) else { throw BeeperInboxError.unavailable }
            return json
        }
        
        struct Room: Codable {
            var state, timeline, accountData, ephemeral: Events
            enum CodingKeys: String, CodingKey { case state, timeline, ephemeral, accountData = "account_data" }
        }
        
        struct Events: Codable {
            var types: [String]
            var rooms: [String]?
            var limit: Int?
        }
    }
}
