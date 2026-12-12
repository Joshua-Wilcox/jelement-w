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
    private var quotedSenders = [String: String]()
    var threadFocus: Bool
    var ignoredUserIDs: Set<String>? = []
    
    init(_ items: [RoomTimelineItemProtocol] = [],
         preserving previous: Self? = nil,
         threadFocus: Bool = false,
         composerReplyID: String? = nil) {
        self.threadFocus = threadFocus
        if let previous { ignoredUserIDs = previous.ignoredUserIDs }
        // A focus jump replaces the loaded window but a composer quote may outlive it.
        removals = previous?.removals ?? [:]
        events.reserveCapacity(items.count)
        for case let item as EventBasedTimelineItemProtocol in items {
            if case .loaded(let sender, let id, let content) = item.properties.replyDetails {
                quotedSenders[id] = sender.id
                if case .redacted = content { removals[id] = sender }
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
            if case .loaded(let sender, _, _) = composerEdit { quotedSenders[id] = sender.id }
        }
    }
    
    func allows(_ id: String, senderID: String? = nil) -> Bool {
        guard let ignoredUserIDs else { return false }
        let knownSender = removals[id]?.id ?? events[id]?.sender.id ?? quotedSenders[id]
        if let knownSender, ignoredUserIDs.contains(knownSender) { return false }
        if let senderID, ignoredUserIDs.contains(senderID) { return false }
        return true
    }
    
    func canExpand(_ id: String, fromThreadedMessage: Bool = false) -> Bool {
        guard !id.isEmpty, allows(id), removals[id] == nil, !fromThreadedMessage || threadFocus else { return false }
        guard let item = events[id] else { return true }
        return !item.hasFailedDecryption && parent(of: item) != nil
    }
    
    func loadedCount(from id: String) -> Int? {
        var next: String? = id
        var visited = Set<String>()
        while let current = next {
            guard allows(current), visited.count < ReplyHistory.maximumDepth, visited.insert(current).inserted else { return nil }
            if removals[current] != nil { break }
            guard let item = events[current] else { return nil }
            if item.hasFailedDecryption { break }
            next = parent(of: item)
        }
        return visited.count
    }
    
    func currentQuote(_ details: TimelineItemReplyDetails) -> TimelineItemReplyDetails {
        let quote = resolvedQuote(details)
        if case .loaded(let sender, let id, _) = quote, !allows(id, senderID: sender.id) {
            return .error(eventID: id, message: L10n.errorMessageNotFound)
        }
        return quote
    }
    
    private func resolvedQuote(_ details: TimelineItemReplyDetails) -> TimelineItemReplyDetails {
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
        guard allows(id) else { return nil }
        if let sender = removals[id] {
            return .init(id: id, senderID: sender.id, sender: sender.disambiguatedDisplayName ?? sender.id, body: L10n.commonMessageRemoved)
        }
        guard let item = events[id] else { return nil }
        let sender = item.sender.disambiguatedDisplayName ?? item.sender.id
        if item.hasFailedDecryption {
            return .init(id: id, senderID: item.sender.id, sender: sender, body: L10n.commonUnableToDecrypt)
        }
        let parent = parent(of: item)
        if let message = item as? EventBasedMessageTimelineItemProtocol {
            return .init(id: id, senderID: item.sender.id, sender: sender, content: message.contentType, parent: parent, edited: item.properties.isEdited)
        }
        return .init(id: id, senderID: item.sender.id, sender: sender, body: item.pollIfAvailable?.question ?? L10n.commonMessage, parent: parent)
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
        var senderID: String?
        let sender: String?
        let body: String
        var formattedBody: AttributedString?
        var parent: String?
        var edited = false
        var isMetadataOnly = false
    }
    
    struct Lookup: Equatable {
        let id: String
        let generation: Int
    }
    
    struct Chain {
        var entries = [Entry]()
        var lookup: Lookup?
        var nextPage: Int?
        var unavailable = false
        var truncated = false
    }
    
    static let maximumDepth = 32
    private static let pageSize = 4
    
    private let startID: String
    private let room: JoinedRoomProxyProtocol
    private let currentIndex: ((ReplyHistory) -> ReplyHistoryIndex?)?
    private var fetched = [String: Entry]()
    private var hiddenSenders = [String: String]()
    private var completedLookups = 0
    private var pageEnd = ReplyHistory.pageSize
    @ObservationIgnored private var loading = false
    private var failed = Set<String>()
    
    init(startID: String, room: JoinedRoomProxyProtocol, currentIndex: ((ReplyHistory) -> ReplyHistoryIndex?)? = nil) {
        self.currentIndex = currentIndex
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
            let entry = index.entry(for: id) ?? fetched[id]
            guard index.allows(id, senderID: entry?.senderID ?? hiddenSenders[id]) else {
                result.unavailable = true
                break
            }
            guard let entry else {
                if failed.contains(id) {
                    result.entries.append(.init(id: id, sender: nil, body: L10n.errorMessageNotFound))
                    result.unavailable = true
                } else if completedLookups >= Self.maximumDepth {
                    result.truncated = true
                } else if completedLookups >= pageEnd {
                    result.nextPage = pageEnd
                } else {
                    result.lookup = Lookup(id: id, generation: completedLookups)
                }
                break
            }
            result.entries.append(entry)
            next = entry.parent
        }
        return result
    }
    
    func loadMore(_ page: Int) {
        guard page < Self.maximumDepth, page == pageEnd, completedLookups == pageEnd else { return }
        pageEnd += Self.pageSize
    }
    
    func load(_ lookup: Lookup) async {
        let id = lookup.id
        guard !Task.isCancelled, !loading, lookup.generation == completedLookups, completedLookups < pageEnd,
              fetched[id] == nil, !failed.contains(id), isCurrent(lookup, in: currentIndex?(self)) else { return }
        loading = true
        let result = await room.loadOrFetchEventDetails(for: id)
        loading = false
        // Count cancelled calls too. A new task ID lets a replacement sheet retry the same event.
        defer { completedLookups += 1 }
        let index = currentIndex?(self)
        guard !Task.isCancelled, isCurrent(lookup, in: index) else { return }
        if case .success(let event) = result, event.eventId() != id { return }
        guard case .success(let event) = result,
              case .messageLike(.roomMessage(_, let parent)) = try? event.content() else {
            failed.insert(id)
            return
        }
        let sender = event.senderId()
        if let index, !index.allows(id, senderID: sender) {
            hiddenSenders[id] = sender
            return
        }
        guard index != nil || !room.membersPublisher.value.contains(where: { $0.userID == sender && $0.isIgnored }) else {
            failed.insert(id)
            return
        }
        // The raw event may predate edits. Only the live timeline can supply a current body.
        let date = Date(timeIntervalSince1970: TimeInterval(event.timestamp()) / 1000)
        fetched[id] = Entry(id: id, senderID: sender, sender: sender, body: date.formatted(date: .abbreviated, time: .shortened),
                            parent: event.threadRootEventId() == nil ? parent : nil, isMetadataOnly: true)
    }
    
    private func isCurrent(_ lookup: Lookup, in index: ReplyHistoryIndex?) -> Bool {
        guard let index else { return currentIndex == nil }
        return chain(in: index).lookup == lookup
    }
}

private extension ReplyHistory.Entry {
    init(id: String, senderID: String, sender: String, content: EventBasedMessageTimelineItemContentType, parent: String?, edited: Bool) {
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
        self.init(id: id, senderID: senderID, sender: sender, body: body, formattedBody: formatted, parent: parent, edited: edited)
    }
}
