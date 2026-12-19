//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

nonisolated struct BeeperInboxMessageProof: Sendable {
    let roomID: String
    let eventID: String
    let qualifies: Bool
    
    init?(roomID: String, eventID: String, sticker: Bool, content: String) {
        guard let fields = try? JSONDecoder().decode(Fields.self, from: Data(content.utf8)) else { return nil }
        self.roomID = roomID
        self.eventID = eventID
        qualifies = !fields.replacement && (sticker ? fields.hasMedia : fields.supported)
    }
    
    static func classify(_ message: MessageLikeEventContent, threadRoot: String?) -> Bool? {
        switch message {
        case .roomEncrypted: return nil
        case .reactionContent: return true
        case .sticker: return nil
        case .roomMessage(let type, let reply):
            switch type {
            case .text, .emote, .image, .video, .audio, .file, .location, .gallery:
                // The SDK exposes these mutually exclusive relations but drops replacements.
                return reply != nil || threadRoot != nil ? true : nil
            default: return false
            }
        default: return false
        }
    }
    
    private struct Fields: Decodable {
        let supported: Bool
        let replacement: Bool
        let hasMedia: Bool
        
        enum Keys: String, CodingKey {
            case msgtype, url, file
            case relation = "m.relates_to"
            case newContent = "m.new_content"
            case relationType = "rel_type"
        }
        
        init(from decoder: Decoder) throws {
            let content = try decoder.container(keyedBy: Keys.self)
            let relation = try content.contains(.relation) ? content.nestedContainer(keyedBy: Keys.self, forKey: .relation) : nil
            let type = try relation?.decodeIfPresent(String.self, forKey: .relationType)
            replacement = type == "m.replace" || content.contains(.newContent)
            let messageType = try content.decodeIfPresent(String.self, forKey: .msgtype)
            supported = ["m.text", "m.emote", "m.image", "m.video", "m.audio", "m.file", "m.location", "dm.filament.gallery"].contains(messageType ?? "")
            hasMedia = content.contains(.url) || content.contains(.file)
        }
    }
}

final nonisolated class BeeperInboxMessageListener: RoomMessageLikeEventsListener {
    private let roomID: String
    private let receive: @MainActor @Sendable (BeeperInboxMessageProof) -> Void
    
    init(roomID: String, receive: @escaping @MainActor @Sendable (BeeperInboxMessageProof) -> Void) {
        self.roomID = roomID
        self.receive = receive
    }
    
    func onEvent(event: RoomMessageLikeEvent) {
        guard event.encryptionInfo != nil, event.eventType == .roomMessage || event.eventType == .sticker,
              let proof = BeeperInboxMessageProof(roomID: roomID, eventID: event.eventId, sticker: event.eventType == .sticker, content: event.contentJson) else { return }
        Task { @MainActor [receive] in receive(proof) }
    }
}
