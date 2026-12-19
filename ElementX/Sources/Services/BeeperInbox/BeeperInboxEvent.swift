//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct LossyRecord<Value: Decodable>: Decodable {
    let value: Value?
    
    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

nonisolated struct BeeperArchiveMarker: Codable, Hashable {
    let updated: Int64
    let timestamp: Int64
    let order: Int64?
    
    enum CodingKeys: String, CodingKey {
        case updated = "updated_ts"
        case timestamp = "at_ts"
        case order = "at_order"
    }
}

nonisolated enum BeeperMarkerUpdate: Decodable, Equatable {
    case clear
    case set(BeeperArchiveMarker)
    
    init(from decoder: any Decoder) throws {
        let keys = try decoder.singleValueContainer().decode([String: IgnoredField].self)
        self = try keys.isEmpty ? .clear : .set(BeeperArchiveMarker(from: decoder))
    }
    
    private struct IgnoredField: Decodable {
        init(from decoder: any Decoder) { }
    }
}

nonisolated struct BeeperInboxActivity: Codable, Equatable {
    enum Kind: String, Codable { case original, encrypted }
    
    let id: String
    let timestamp: Int64
    let order: Int64?
    let kind: Kind
}

nonisolated enum BeeperInboxEvent: Decodable {
    case marker(BeeperMarkerUpdate)
    case unread(Bool, timestamp: Int64?)
    case activity(BeeperInboxActivity)
    case other
    
    private enum Keys: String, CodingKey {
        case type, content, unsigned
        case eventID = "event_id"
        case timestamp = "origin_server_ts"
        case stateKey = "state_key"
    }
    
    private enum Content: String, CodingKey {
        case unread, ts, msgtype, url, file
        case relation = "m.relates_to"
        case newContent = "m.new_content"
    }
    
    private enum Relation: String, CodingKey {
        case type = "rel_type"
        case target = "event_id"
        case key
    }
    
    private enum Unsigned: String, CodingKey {
        case order = "com.beeper.hs.order"
        case backup = "com.beeper.from_backup"
        case redacted = "redacted_because"
    }
    
    init(from decoder: any Decoder) throws {
        let envelope = try decoder.container(keyedBy: Keys.self)
        let type = try envelope.decode(String.self, forKey: .type)
        let content = try envelope.nestedContainer(keyedBy: Content.self, forKey: .content)
        switch type {
        case "com.beeper.inbox.done":
            self = try .marker(envelope.decode(BeeperMarkerUpdate.self, forKey: .content))
        case "m.marked_unread", "com.famedly.marked_unread":
            self = try .unread(content.decode(Bool.self, forKey: .unread), timestamp: content.decodeIfPresent(Int64.self, forKey: .ts))
        default:
            let unsigned = try envelope.contains(.unsigned) ? envelope.nestedContainer(keyedBy: Unsigned.self, forKey: .unsigned) : nil
            let order = try unsigned?.decodeIfPresent(Int64.self, forKey: .order)
            guard !envelope.contains(.stateKey), unsigned?.contains(.redacted) != true,
                  try unsigned?.decodeIfPresent(Bool.self, forKey: .backup) != true, (order ?? 0) >= 0,
                  !content.contains(.newContent),
                  let id = try envelope.decodeIfPresent(String.self, forKey: .eventID), id.hasPrefix("$"),
                  let timestamp = try envelope.decodeIfPresent(Int64.self, forKey: .timestamp) else {
                self = .other
                return
            }
            let relation = try content.contains(.relation) ? content.nestedContainer(keyedBy: Relation.self, forKey: .relation) : nil
            let relationType = try relation?.decodeIfPresent(String.self, forKey: .type)
            guard relationType != "m.replace" else { self = .other; return }
            let kind: BeeperInboxActivity.Kind
            switch type {
            case "m.room.encrypted": kind = .encrypted
            case "m.room.message" where try ["m.text", "m.emote", "m.image", "m.video", "m.audio", "m.file", "m.location", "dm.filament.gallery"].contains(content.decode(String.self, forKey: .msgtype)):
                kind = .original
            case "m.sticker" where content.contains(.url) || content.contains(.file): kind = .original
            case "m.reaction" where relationType == "m.annotation" && relation?.contains(.key) == true:
                guard let target = try relation?.decode(String.self, forKey: .target), target.hasPrefix("$"),
                      let key = try relation?.decode(String.self, forKey: .key), !key.isEmpty else { self = .other; return }
                kind = .original
            default: self = .other; return
            }
            self = .activity(.init(id: id, timestamp: timestamp, order: order, kind: kind))
        }
    }
}
