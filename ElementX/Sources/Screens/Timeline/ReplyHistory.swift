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
    private var events = [String: EventBasedTimelineItemProtocol]()
    private var removals: [String: TimelineItemSender]
    private var composerEdit: TimelineItemReplyDetails?
    private let threadFocus: Bool
    
    init(_ items: [RoomTimelineItemProtocol] = [],
         preserving previous: Self? = nil,
         threadFocus: Bool = false,
         composerReplyID: String? = nil) {
        self.threadFocus = threadFocus
        // A focus jump replaces the loaded window but a composer quote may outlive it.
        removals = previous?.removals ?? [:]
        events.reserveCapacity(items.count)
        for case let item as EventBasedTimelineItemProtocol in items {
            if case .loaded(let sender, let id, .redacted) = item.properties.replyDetails {
                removals[id] = sender
            }
            guard let id = item.id.eventID else { continue }
            if item.isRedacted {
                removals[id] = item.sender
            } else if removals[id] == nil {
                events[id] = item
            }
        }
        if let id = composerReplyID, removals[id] == nil {
            composerEdit = edit(for: id) ?? previous?.edit(for: id)
        }
    }
    
    func canExpand(_ id: String, fromThreadedMessage: Bool = false) -> Bool {
        guard !id.isEmpty, removals[id] == nil, !fromThreadedMessage || threadFocus else { return false }
        guard let item = events[id] else { return true }
        return !item.hasFailedDecryption && parent(of: item) != nil
    }
    
    func loadedCount(from id: String) -> Int? {
        var next: String? = id
        var visited = Set<String>()
        while let current = next {
            guard visited.count < ReplyHistory.maximumDepth, visited.insert(current).inserted else { return nil }
            if removals[current] != nil { break }
            guard let item = events[current] else { return nil }
            if item.hasFailedDecryption { break }
            next = parent(of: item)
        }
        return visited.count
    }
    
    func currentQuote(_ details: TimelineItemReplyDetails) -> TimelineItemReplyDetails {
        if let sender = removals[details.eventID] {
            return .loaded(sender: sender, eventID: details.eventID, eventContent: .redacted)
        }
        if case .loaded(_, _, .redacted) = details { return details }
        if let item = events[details.eventID], item.hasFailedDecryption {
            return .loaded(sender: item.sender, eventID: details.eventID, eventContent: .message(.text(.init(body: L10n.commonUnableToDecrypt))))
        }
        return edit(for: details.eventID) ?? details
    }
    
    func entry(for id: String) -> ReplyHistory.Entry? {
        if let sender = removals[id] {
            return .init(id: id, sender: sender.disambiguatedDisplayName ?? sender.id, body: L10n.commonMessageRemoved)
        }
        guard let item = events[id] else { return nil }
        let sender = item.sender.disambiguatedDisplayName ?? item.sender.id
        if item.hasFailedDecryption {
            return .init(id: id, sender: sender, body: L10n.commonUnableToDecrypt)
        }
        let parent = parent(of: item)
        if let message = item as? EventBasedMessageTimelineItemProtocol {
            return .init(id: id, sender: sender, content: message.contentType, parent: parent, edited: item.properties.isEdited)
        }
        return .init(id: id, sender: sender, body: item.pollIfAvailable?.question ?? L10n.commonMessage, parent: parent)
    }
    
    private func edit(for id: String) -> TimelineItemReplyDetails? {
        if let item = events[id] as? EventBasedMessageTimelineItemProtocol, item.properties.isEdited, !item.hasFailedDecryption {
            return .loaded(sender: item.sender, eventID: id, eventContent: .message(item.contentType))
        }
        return composerEdit?.eventID == id ? composerEdit : nil
    }
    
    private func parent(of item: EventBasedTimelineItemProtocol) -> String? {
        // The SDK strips fallback thread links only in a thread-focused timeline.
        guard !item.properties.isThreaded || threadFocus else { return nil }
        return item.properties.replyDetails?.eventID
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
    
    static let maximumDepth = 32
    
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
            guard result.entries.count < Self.maximumDepth else {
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
