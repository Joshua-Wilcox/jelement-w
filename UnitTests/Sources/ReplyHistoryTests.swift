//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

struct ReplyHistoryTests {
    private let room = JoinedRoomProxyMock(.init())
    private let messages = ReplyHistorySmokeFixture.messages
    
    @Test("Replies follow event IDs in nearest-first order and use current edits without a lookup")
    func loadedChain() {
        var items = messages
        items[1].properties.isEdited = true
        let index = ReplyHistoryIndex(Array(items.reversed()))
        let history = ReplyHistory(startID: "$order", room: room)
        #expect(index.canExpand("$order"))
        #expect(index.loadedCount(from: "$order") == 5)
        #expect(index.loadedCount(from: "$time") == 2)
        #expect(!index.canExpand("$station"))
        let chain = history.chain(in: index)
        #expect(chain.entries.map(\.id) == ["$order", "$coffee", "$platform", "$time", "$station"])
        #expect(chain.entries[3].edited)
        #expect(chain.missingID == nil)
        #expect(!room.loadOrFetchEventDetailsForCalled)
    }
    
    @Test("The latest known edit follows only the active composer quote across focus jumps")
    func detachedEdit() {
        var edited = messages[2]
        edited.properties.isEdited = true
        let old = TimelineItemReplyDetails.loaded(sender: edited.sender, eventID: "$platform", eventContent: .message(.text(.init(body: "Earlier text"))))
        let updated = TimelineItemReplyDetails.loaded(sender: edited.sender, eventID: "$platform", eventContent: .message(.text(edited.content)))
        let loaded = ReplyHistoryIndex([edited])
        let detached = ReplyHistoryIndex([messages[0]], preserving: loaded, composerReplyID: "$platform")
        let next = ReplyHistoryIndex(preserving: detached, composerReplyID: "$platform")
        #expect(loaded.currentQuote(old) == updated)
        #expect(detached.currentQuote(old) == updated)
        #expect(next.currentQuote(old) == updated)
        #expect(ReplyHistoryIndex(preserving: next, composerReplyID: "$order").currentQuote(old) == old)
        
        var child = messages[3]
        let removed = TimelineItemReplyDetails.loaded(sender: edited.sender, eventID: "$platform", eventContent: .redacted)
        child.properties.replyDetails = removed
        #expect(loaded.currentQuote(removed) == removed)
        let redacted = ReplyHistoryIndex([child], preserving: next, composerReplyID: "$platform")
        #expect(ReplyHistoryIndex(preserving: redacted, composerReplyID: "$platform").currentQuote(old) == removed)
    }
    
    @Test("A long chain stops after 32 unique messages")
    func depthLimit() {
        let items = (0..<40).map { index in
            TextRoomTimelineItem(id: .event(uniqueID: .init(String(index)), eventOrTransactionID: .eventID(String(index))),
                                 timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true, sender: .test,
                                 content: .init(body: "Reply"), properties: .init(replyDetails: .notLoaded(eventID: String(index + 1))))
        }
        let chain = ReplyHistory(startID: "0", room: room).chain(in: .init(items))
        #expect(chain.entries.count == 32)
        #expect(chain.truncated)
        #expect(ReplyHistoryIndex(items).loadedCount(from: "0") == nil)
        #expect(chain.missingID == nil)
    }
    
    @Test("A cycle stops before repeating a message")
    func cycle() {
        var items = messages
        items[1].properties.replyDetails = .notLoaded(eventID: "$coffee")
        let history = ReplyHistory(startID: "$order", room: room)
        let chain = history.chain(in: .init(items))
        #expect(chain.entries.map(\.id) == ["$order", "$coffee", "$platform", "$time"])
        #expect(chain.unavailable)
        #expect(chain.missingID == nil)
    }
    
    @Test("A missing original remains a jump target and is only requested once")
    func missing() async {
        let history = ReplyHistory(startID: "$order", room: room)
        let index = ReplyHistoryIndex([messages[4]])
        room.loadOrFetchEventDetailsForReturnValue = .failure(.eventNotFound)
        #expect(history.chain(in: index).missingID == "$coffee")
        #expect(index.loadedCount(from: "$order") == nil)
        #expect(!room.loadOrFetchEventDetailsForCalled)
        await history.load("$coffee")
        await history.load("$coffee")
        let chain = history.chain(in: index)
        #expect(chain.entries.map(\.id) == ["$order", "$coffee"])
        #expect(chain.unavailable)
        #expect(chain.missingID == nil)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 1)
    }
    
    @Test("A fetched reply bridges a gap without displaying an unedited raw body")
    func offWindow() async {
        let history = ReplyHistory(startID: "$order", room: room)
        let index = ReplyHistoryIndex(messages.filter { $0.id.eventID != "$coffee" })
        let event = TimelineEventSDKMock()
        event.eventIdReturnValue = "$coffee"
        event.senderIdReturnValue = "@alice:example.org"
        event.timestampReturnValue = 1000
        event.contentReturnValue = .messageLike(content: .roomMessage(messageType: .text(content: .init(body: "Old text", formatted: nil)),
                                                                      inReplyToEventId: "$platform"))
        room.loadOrFetchEventDetailsForReturnValue = .success(event)
        #expect(history.chain(in: index).missingID == "$coffee")
        #expect(index.loadedCount(from: "$order") == nil)
        await history.load("$coffee")
        let chain = history.chain(in: index)
        #expect(chain.entries.map(\.id) == ["$order", "$coffee", "$platform", "$time", "$station"])
        #expect(chain.entries[1].body != "Old text")
        #expect(chain.missingID == nil)
    }
    
    @Test("Redaction immediately replaces previously visible text and ends the chain")
    func redacted() {
        let history = ReplyHistory(startID: "$order", room: room)
        let third = messages[2]
        #expect(history.chain(in: .init(messages)).entries.count == 5)
        let removed = RedactedRoomTimelineItem(id: third.id, body: "Old text", timestamp: .mock, isOutgoing: false,
                                               isEditable: false, canBeRepliedTo: false, sender: third.sender, properties: third.properties)
        let index = ReplyHistoryIndex([messages[4], messages[3], removed])
        let chain = history.chain(in: index)
        #expect(chain.entries.count == 3)
        #expect(chain.entries.last?.body == L10n.commonMessageRemoved)
        #expect(index.loadedCount(from: "$order") == 3)
        #expect(!index.canExpand("$platform"))
        let previous = TimelineItemReplyDetails.loaded(sender: third.sender, eventID: "$platform", eventContent: .message(.text(third.content)))
        #expect(index.currentQuote(previous) == .loaded(sender: third.sender, eventID: "$platform", eventContent: .redacted))
        let detached = ReplyHistoryIndex([messages[0]], preserving: index)
        let stale = ReplyHistoryIndex(messages, preserving: detached)
        for current in [detached, stale] {
            #expect(current.currentQuote(previous) == .loaded(sender: third.sender, eventID: "$platform", eventContent: .redacted))
            #expect(current.entry(for: "$platform")?.body == L10n.commonMessageRemoved)
            #expect(!current.canExpand("$platform"))
        }
        #expect(chain.missingID == nil)
    }
    
    @Test("An embedded redaction takes precedence over an older loaded message")
    func embeddedRedaction() {
        var items = messages
        let original = items[2]
        items[3].properties.replyDetails = .loaded(sender: original.sender, eventID: "$platform", eventContent: .redacted)
        let history = ReplyHistory(startID: "$order", room: room)
        let chain = history.chain(in: .init(items))
        #expect(chain.entries.last?.body == L10n.commonMessageRemoved)
        #expect(chain.missingID == nil)
        #expect(chain.entries.count == 3)
    }
    
    @Test("The room never interprets a thread fallback link as an intentional reply")
    func threadAncestry() {
        var items = messages
        items[2].properties.isThreaded = true
        let main = ReplyHistoryIndex(items)
        #expect(!main.canExpand("$platform"))
        #expect(!main.canExpand("$coffee", fromThreadedMessage: true))
        #expect(main.entry(for: "$platform")?.parent == nil)
        let history = ReplyHistory(startID: "$order", room: room)
        #expect(history.chain(in: main).entries.map(\.id) == ["$order", "$coffee", "$platform"])
        
        let thread = ReplyHistoryIndex(items, threadFocus: true)
        #expect(thread.canExpand("$platform", fromThreadedMessage: true))
        #expect(thread.entry(for: "$platform")?.parent == "$time")
        #expect(history.chain(in: thread).entries.count == 5)
        items[2].properties.replyDetails = nil
        let fallback = ReplyHistoryIndex(items, threadFocus: true)
        #expect(!fallback.canExpand("$platform", fromThreadedMessage: true))
    }
    
    @Test("A redacted embedded quote remains removed after replacing the timeline")
    func embeddedRedactionAfterJump() {
        var items = messages
        let original = items[2]
        let quote = TimelineItemReplyDetails.loaded(sender: original.sender, eventID: "$platform", eventContent: .message(.text(original.content)))
        items[3].properties.replyDetails = .loaded(sender: original.sender, eventID: "$platform", eventContent: .redacted)
        let index = ReplyHistoryIndex([items[3]])
        let stale = ReplyHistoryIndex(messages, preserving: index)
        #expect(stale.currentQuote(quote) == .loaded(sender: original.sender, eventID: "$platform", eventContent: .redacted))
        #expect(!stale.canExpand("$platform"))
    }
    
    @Test("A failed decryption stops traversal without exposing its body")
    func encrypted() {
        let third = messages[2]
        let encrypted = EncryptedRoomTimelineItem(id: third.id, body: "Hidden", encryptionType: .unknown, timestamp: .mock,
                                                  isOutgoing: false, isEditable: false, canBeRepliedTo: false, sender: third.sender, properties: third.properties)
        let history = ReplyHistory(startID: "$platform", room: room)
        let chain = history.chain(in: .init([encrypted]))
        #expect(chain.entries.map(\.body) == [L10n.commonUnableToDecrypt])
        #expect(chain.missingID == nil)
    }
}

extension TimelineViewModelTests {
    @Test("Jumping to an older ancestor closes history and preserves the composer reply and text")
    func replyHistoryJump() async throws {
        let items = ReplyHistorySmokeFixture.messages
        let timeline = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: items)))
        let composer = ComposerToolbarViewModel.mock(message: "My draft")
        let subscription = timeline.actions.sink { action in
            if case .composer(let action) = action { composer.process(timelineAction: action) }
        }
        defer { subscription.cancel() }
        #expect(composer.state.composerMode.replyEventID == nil)
        let replying = deferFulfillment(composer.context.$viewState) { $0.composerMode.replyEventID == "$order" }
        timeline.context.send(viewAction: .handleTimelineItemMenuAction(itemID: items[4].id, action: .reply(isThread: false)))
        try await replying.fulfill()
        #expect(composer.state.composerMode.replyEventID == "$order")
        #expect(timeline.context.replyHistory == nil)
        timeline.context.send(viewAction: .showReplyHistory("$order"))
        let history = try #require(timeline.context.replyHistory)
        let target = try #require(history.chain(in: timeline.state.replyHistoryIndex).entries.last)
        #expect(target.id == "$station")
        #expect(timeline.state.timelineState.focussedEvent == nil)
        let focused = deferFulfillment(timeline.context.$viewState) { $0.timelineState.focussedEvent?.eventID == "$station" }
        timeline.context.send(viewAction: .focusOnEventID(target.id))
        try await focused.fulfill()
        #expect(timeline.context.replyHistory == nil)
        #expect(composer.state.composerMode.replyEventID == "$order")
        #expect(composer.context.plainComposerText.string == "My draft")
    }
}
