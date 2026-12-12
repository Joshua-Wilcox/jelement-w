//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK
import Observation

struct ReplyHistoryIndex {
    private enum Record {
        case event(EventBasedTimelineItemProtocol)
        case removed(TimelineItemSender)
    }
    
    private var events = [String: Record]()
    
    init(_ items: [RoomTimelineItemProtocol] = []) {
        events.reserveCapacity(items.count)
        for case let item as EventBasedTimelineItemProtocol in items {
            if case .loaded(let sender, let id, .redacted) = item.properties.replyDetails {
                events[id] = .removed(sender)
            }
            guard let id = item.id.eventID else { continue }
            if case .removed = events[id] { continue }
            events[id] = item.isRedacted ? .removed(item.sender) : .event(item)
        }
    }
    
    func canExpand(_ id: String) -> Bool {
        switch events[id] {
        case .removed: false
        case .event(let item): !item.hasFailedDecryption && item.properties.replyDetails != nil
        case nil: !id.isEmpty
        }
    }
    
    func currentQuote(_ details: TimelineItemReplyDetails) -> TimelineItemReplyDetails {
        if case .removed(let sender) = events[details.eventID] {
            return .loaded(sender: sender, eventID: details.eventID, eventContent: .redacted)
        }
        guard case .event(let item) = events[details.eventID] else { return details }
        let content: TimelineEventContent
        if item.hasFailedDecryption {
            content = .message(.text(.init(body: L10n.commonUnableToDecrypt)))
        } else if item.properties.isEdited, let message = item as? EventBasedMessageTimelineItemProtocol {
            content = .message(message.contentType)
        } else {
            return details
        }
        return .loaded(sender: item.sender, eventID: details.eventID, eventContent: content)
    }
    
    func entry(for id: String) -> ReplyHistory.Entry? {
        if case .removed(let sender) = events[id] {
            return .init(id: id, sender: sender.disambiguatedDisplayName ?? sender.id, body: L10n.commonMessageRemoved)
        }
        guard case .event(let item) = events[id] else { return nil }
        let sender = item.sender.disambiguatedDisplayName ?? item.sender.id
        if item.hasFailedDecryption {
            return .init(id: id, sender: sender, body: L10n.commonUnableToDecrypt)
        }
        let parent = item.properties.replyDetails?.eventID
        if let message = item as? EventBasedMessageTimelineItemProtocol {
            return .init(id: id, sender: sender, content: message.contentType, parent: parent, edited: item.properties.isEdited)
        }
        return .init(id: id, sender: sender, body: item.pollIfAvailable?.question ?? L10n.commonMessage, parent: parent)
    }
}

@Observable final class ReplyHistory: Identifiable {
    struct Entry: Identifiable {
        let id: String
        let sender: String?
        let body: String
        var formattedBody: AttributedString?
        var parent: String?
        var edited = false
    }
    
    struct Chain {
        var entries = [Entry]()
        var missingID: String?
        var unavailable = false
        var truncated = false
    }
    
    private let startID: String
    private let room: JoinedRoomProxyProtocol
    private var fetched = [String: Entry]()
    private var attempted = Set<String>()
    private var failed = Set<String>()
    private let lookupLimit = 4
    
    init(startID: String, room: JoinedRoomProxyProtocol) {
        self.startID = startID
        self.room = room
    }
    
    func chain(in index: ReplyHistoryIndex) -> Chain {
        var result = Chain()
        var visited = Set<String>()
        var next: String? = startID
        while let id = next {
            guard !id.isEmpty, visited.insert(id).inserted else {
                result.unavailable = true
                break
            }
            guard result.entries.count < 32 else {
                result.truncated = true
                break
            }
            guard let entry = index.entry(for: id) ?? fetched[id] else {
                if failed.contains(id) {
                    result.entries.append(.init(id: id, sender: nil, body: L10n.errorMessageNotFound))
                    result.unavailable = true
                } else if attempted.count >= lookupLimit, !attempted.contains(id) {
                    result.truncated = true
                } else {
                    result.missingID = id
                }
                break
            }
            result.entries.append(entry)
            next = entry.parent
        }
        return result
    }
    
    func load(_ id: String) async {
        guard !Task.isCancelled, attempted.count < lookupLimit, attempted.insert(id).inserted else { return }
        let result = await room.loadOrFetchEventDetails(for: id)
        guard !Task.isCancelled,
              case .success(let event) = result, event.eventId() == id,
              case .messageLike(.roomMessage(_, let parent)) = try? event.content() else {
            failed.insert(id)
            return
        }
        // The raw event may predate edits. Only the live timeline can supply a current body.
        let date = Date(timeIntervalSince1970: TimeInterval(event.timestamp()) / 1000)
        fetched[id] = Entry(id: id, sender: event.senderId(), body: date.formatted(date: .abbreviated, time: .shortened), parent: parent)
    }
}

private extension ReplyHistory.Entry {
    init(id: String, sender: String, content: EventBasedMessageTimelineItemContentType, parent: String?, edited: Bool) {
        let body: String
        var formatted: AttributedString?
        // Never expose unscanned captions, file names or thumbnails in the history sheet.
        switch content {
        case .text(let text):
            body = text.body
            formatted = text.formattedBody
        case .notice(let notice):
            body = notice.body
            formatted = notice.formattedBody
        case .emote(let emote):
            body = emote.body
            formatted = emote.formattedBody
        case .audio: body = L10n.commonAudio
        case .voice: body = L10n.commonVoiceMessage
        case .image: body = L10n.commonImage
        case .video: body = L10n.commonVideo
        case .location: body = L10n.commonLocationSharing
        case .file, .gallery: body = L10n.commonFile
        }
        self.init(id: id, sender: sender, body: body, formattedBody: formatted, parent: parent, edited: edited)
    }
}
