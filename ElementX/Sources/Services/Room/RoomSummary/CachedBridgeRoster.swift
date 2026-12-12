//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

nonisolated struct CachedBridgeRoster: Sendable {
    private let ownUserID: String
    private let targets: [String: Set<String>]
    
    /// Indexes a successful account data read. Pass nil only when the event is absent.
    init?(directContent: String?, ownUserID: String) {
        guard Self.isUserID(ownUserID),
              let direct = try? JSONDecoder().decode([String: [String]].self, from: Data((directContent ?? "{}").utf8)) else { return nil }
        
        var targets: [String: Set<String>] = [:]
        for (userID, roomIDs) in direct {
            guard Self.isUserID(userID) else { return nil }
            for roomID in roomIDs {
                guard roomID.wholeMatch(of: #/![^\s]+/#) != nil else { return nil }
                targets[roomID, default: []].insert(userID)
            }
        }
        self.ownUserID = ownUserID
        self.targets = targets
    }
    
    func presentation(for room: Room) async -> BeeperRoomPresentation? {
        guard !Task.isCancelled, isCandidate(room) else { return nil }
        let roomID = room.id()
        var snapshot = Snapshot()
        guard let members = try? await room.stateEvents(eventType: .roomMember), !Task.isCancelled,
              snapshot.append(members, type: .roomMember, name: "m.room.member"),
              snapshot.joined.count == 3, snapshot.joined.contains(ownUserID) else { return nil }
        
        // Ruma maps both m.member_hints and io.element.functional_members to .memberHints.
        for name in ["m.bridge", "uk.half-shot.bridge", "io.element.functional_members"] {
            let type = stateEventTypeFromString(s: name)
            guard let events = try? await room.stateEvents(eventType: type), !Task.isCancelled,
                  snapshot.append(events, type: type, name: name) else { return nil }
        }
        
        guard isCandidate(room) else { return nil }
        let direct = Dictionary(uniqueKeysWithValues: (targets[roomID] ?? []).map { ($0, [roomID]) })
        return snapshot.presentation(roomID: roomID, ownUserID: ownUserID, direct: direct)
    }
    
    private static func isUserID(_ value: String) -> Bool {
        value.wholeMatch(of: #/@[^@:\s]+:[^\s]+/#) != nil
    }
    
    private func isCandidate(_ room: Room) -> Bool {
        room.membership() == .joined && room.joinedMembersCount() == 3 && room.invitedMembersCount() == 0
    }
    
    private nonisolated struct Snapshot {
        var joined = Set<String>()
        var bots = Set<String>()
        var state: [[String: Any]] = []
        
        mutating func append(_ events: [RoomStateEvent], type: StateEventType, name: String) -> Bool {
            var keys = Set<String>()
            for event in events {
                guard event.eventType == type, event.eventId != nil, event.timestamp != nil, keys.insert(event.stateKey).inserted,
                      let content = try? JSONSerialization.jsonObject(with: Data(event.contentJson.utf8)) as? [String: Any] else { return false }
                switch type {
                case .roomMember:
                    guard CachedBridgeRoster.isUserID(event.stateKey) else { return false }
                    switch content["membership"] as? String {
                    case "join": joined.insert(event.stateKey)
                    case "leave", "ban": continue
                    default: return false
                    }
                case .memberHints:
                    guard event.stateKey.isEmpty, content["service_members"] is [String] else { return false }
                default:
                    guard let bot = content["bridgebot"] as? String else { return false }
                    bots.insert(bot)
                }
                state.append(["type": name, "state_key": event.stateKey, "content": content])
            }
            return true
        }
        
        func presentation(roomID: String, ownUserID: String, direct: [String: [String]]) -> BeeperRoomPresentation? {
            let response: [String: Any] = [
                "next_batch": "",
                "rooms": ["join": [roomID: ["state": ["events": state]]]],
                "account_data": ["events": [["type": "m.direct", "content": direct]]]
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: response),
                  let decoded = try? JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: data),
                  decoded.rooms?.join?[roomID]?.state?.events.count == state.count else { return nil }
            
            var metadata = BeeperRoomMetadata()
            guard let result = metadata.apply(decoded, ownUserID: ownUserID)[roomID], let kind = result.kind else { return nil }
            // The sync reducer also supports DMs whose bot is absent. Cached repairs require it to be joined.
            if case .direct(let peer) = kind, !bots.isSubset(of: joined.subtracting([ownUserID, peer.id])) { return nil }
            return result
        }
    }
}
