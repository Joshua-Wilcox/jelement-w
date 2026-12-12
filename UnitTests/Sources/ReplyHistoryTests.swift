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
        #expect(chain.lookup == nil)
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
        #expect(chain.lookup == nil)
    }
    
    @Test("A cycle stops before repeating a message")
    func cycle() {
        var items = messages
        items[1].properties.replyDetails = .notLoaded(eventID: "$coffee")
        let history = ReplyHistory(startID: "$order", room: room)
        let chain = history.chain(in: .init(items))
        #expect(chain.entries.map(\.id) == ["$order", "$coffee", "$platform", "$time"])
        #expect(chain.unavailable)
        #expect(chain.lookup == nil)
    }
    
    @Test("A missing original remains a jump target and is only requested once")
    func missing() async throws {
        let history = ReplyHistory(startID: "$order", room: room)
        let index = ReplyHistoryIndex([messages[4]])
        room.loadOrFetchEventDetailsForReturnValue = .failure(.eventNotFound)
        #expect(history.chain(in: index).lookup?.id == "$coffee")
        #expect(index.loadedCount(from: "$order") == nil)
        #expect(!room.loadOrFetchEventDetailsForCalled)
        let lookup = try #require(history.chain(in: index).lookup)
        await history.load(lookup)
        await history.load(lookup)
        let chain = history.chain(in: index)
        #expect(chain.entries.map(\.id) == ["$order", "$coffee"])
        #expect(chain.unavailable)
        #expect(chain.lookup == nil)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 1)
    }
    
    @Test("A mismatched response consumes a request without poisoning the expected event")
    func mismatchedEvent() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let index = ReplyHistoryIndex()
        let lookup = try #require(history.chain(in: index).lookup)
        room.loadOrFetchEventDetailsForReturnValue = .success(Self.event("2", parent: "3"))
        await history.load(lookup)
        let chain = history.chain(in: index)
        #expect(chain.entries.isEmpty)
        #expect(!chain.unavailable)
        let retry = try #require(chain.lookup)
        #expect(retry.id == lookup.id)
        #expect(retry != lookup)
        room.loadOrFetchEventDetailsForReturnValue = .success(Self.event("1", parent: nil))
        await history.load(retry)
        #expect(history.chain(in: index).entries.map(\.id) == ["1"])
        #expect(room.loadOrFetchEventDetailsForCallsCount == 2)
    }
    
    @Test("A fetched reply bridges a gap without displaying an unedited raw body")
    func offWindow() async throws {
        let history = ReplyHistory(startID: "$order", room: room)
        let index = ReplyHistoryIndex(messages.filter { $0.id.eventID != "$coffee" })
        room.loadOrFetchEventDetailsForReturnValue = .success(Self.event("$coffee", parent: "$platform"))
        #expect(history.chain(in: index).lookup?.id == "$coffee")
        #expect(index.loadedCount(from: "$order") == nil)
        let lookup = try #require(history.chain(in: index).lookup)
        await history.load(lookup)
        let chain = history.chain(in: index)
        #expect(chain.entries.map(\.id) == ["$order", "$coffee", "$platform", "$time", "$station"])
        #expect(chain.entries[1].body != "Old text")
        #expect(chain.entries[1].isMetadataOnly)
        #expect(!chain.entries[2].isMetadataOnly)
        #expect(chain.lookup == nil)
    }
    
    @Test("Nine missing replies need two more taps and a repeated tap cannot unlock another page")
    func pagedHistory() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        #expect(history.chain(in: .init()).lookup?.id == "1")
        #expect(!room.loadOrFetchEventDetailsForCalled)
        for end in [4, 8, 9] {
            let chain = await loadPage(history, length: 9)
            #expect(chain.entries.map(\.id) == (1...end).map { String($0) })
            #expect(chain.entries.allSatisfy { $0.isMetadataOnly && $0.body != "Old text" })
            #expect(chain.lookup == nil)
            #expect(!chain.truncated)
            #expect(room.loadOrFetchEventDetailsForCallsCount == end)
            if end < 9 {
                let page = try #require(chain.nextPage)
                history.loadMore(page)
                history.loadMore(page)
                #expect(history.chain(in: .init()).lookup?.id == String(end + 1))
                #expect(room.loadOrFetchEventDetailsForCallsCount == end)
            } else {
                #expect(chain.nextPage == nil)
            }
        }
    }
    
    @Test("A cancelled fourth lookup consumes its slot but remains retryable on the next page")
    func cancelledLookup() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let index = ReplyHistoryIndex()
        for number in 1...3 {
            let lookup = try #require(history.chain(in: index).lookup)
            room.loadOrFetchEventDetailsForReturnValue = .success(Self.event(String(number), parent: String(number + 1)))
            await history.load(lookup)
        }
        let fourth = try #require(history.chain(in: index).lookup)
        room.loadOrFetchEventDetailsForClosure = { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return .failure(.eventNotFound)
        }
        await Task { await history.load(fourth) }.value
        let paused = history.chain(in: index)
        #expect(paused.entries.count == 3)
        #expect(!paused.unavailable)
        #expect(paused.lookup == nil)
        let page = try #require(paused.nextPage)
        history.loadMore(page)
        room.loadOrFetchEventDetailsForClosure = nil
        let retry = try #require(history.chain(in: index).lookup)
        #expect(retry.id == fourth.id)
        #expect(retry != fourth)
        room.loadOrFetchEventDetailsForReturnValue = .success(Self.event("4", parent: nil))
        await history.load(retry)
        #expect(history.chain(in: index).entries.count == 4)
        #expect(room.loadOrFetchEventDetailsForReceivedInvocations == ["1", "2", "3", "4", "4"])
    }
    
    @Test("Cancelled requests exhaust the lookup budget even when no rows were added")
    func cancelledPages() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let index = ReplyHistoryIndex()
        room.loadOrFetchEventDetailsForClosure = { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return .failure(.eventNotFound)
        }
        #expect(!room.loadOrFetchEventDetailsForCalled)
        for number in 1...32 {
            let lookup = try #require(history.chain(in: index).lookup)
            #expect(lookup.id == "1")
            await Task { await history.load(lookup) }.value
            await history.load(lookup)
            #expect(room.loadOrFetchEventDetailsForCallsCount == number)
            if number.isMultiple(of: 4), number < 32 {
                let paused = history.chain(in: index)
                #expect(paused.lookup == nil)
                let page = try #require(paused.nextPage)
                history.loadMore(page)
                history.loadMore(page)
            }
        }
        history.loadMore(32)
        await history.load(.init(id: "1", generation: 32))
        let exhausted = history.chain(in: index)
        #expect(exhausted.truncated)
        #expect(exhausted.entries.isEmpty)
        #expect(exhausted.lookup == nil)
        #expect(exhausted.nextPage == nil)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 32)
    }
    
    @Test("An off-window cycle stops without offering another page")
    func pagedCycle() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let first = await loadPage(history, length: 6)
        let page = try #require(first.nextPage)
        history.loadMore(page)
        let lookup = try #require(history.chain(in: .init()).lookup)
        room.loadOrFetchEventDetailsForReturnValue = .success(Self.event("5", parent: "2"))
        await history.load(lookup)
        let chain = history.chain(in: .init())
        #expect(chain.entries.count == 5)
        #expect(chain.unavailable)
        #expect(chain.nextPage == nil)
        #expect(chain.lookup == nil)
    }
    
    @Test("A newly observed removal supersedes fetched metadata across a focus change")
    func pagedRemoval() async {
        let history = ReplyHistory(startID: "1", room: room)
        let first = await loadPage(history, length: 9)
        #expect(first.nextPage != nil)
        var child = messages[1]
        child.properties.replyDetails = .loaded(sender: child.sender, eventID: "2", eventContent: .redacted)
        let index = ReplyHistoryIndex([child])
        let chain = history.chain(in: .init(preserving: index))
        #expect(chain.entries.map(\.id) == ["1", "2"])
        #expect(chain.entries.last?.body == L10n.commonMessageRemoved)
        #expect(chain.nextPage == nil)
        #expect(chain.lookup == nil)
    }
    
    @Test("The eighth page stops at 32 entries even when another parent exists")
    func pagedLimit() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        #expect(!room.loadOrFetchEventDetailsForCalled)
        for _ in 1...7 {
            let chain = await loadPage(history, length: 40)
            let page = try #require(chain.nextPage)
            history.loadMore(page)
        }
        let chain = await loadPage(history, length: 40)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 32)
        #expect(chain.entries.count == 32)
        #expect(chain.truncated)
        #expect(chain.nextPage == nil)
        #expect(chain.lookup == nil)
    }
    
    @Test("An ignored sender supplies neither metadata nor more ancestors")
    func ignoredSender() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let lookup = try #require(history.chain(in: .init()).lookup)
        let event = Self.event("1", parent: "2")
        event.senderIdReturnValue = RoomMemberProxyMock.mockIgnored.userID
        room.loadOrFetchEventDetailsForReturnValue = .success(event)
        await history.load(lookup)
        let chain = history.chain(in: .init())
        #expect(chain.entries.first?.sender == nil)
        #expect(chain.entries.first?.body == L10n.errorMessageNotFound)
        #expect(chain.unavailable)
        #expect(chain.lookup == nil)
    }
    
    @Test("Ignoring a loaded sender hides edited and redacted quotes across window changes")
    func ignoredEdits() throws {
        var items = messages
        items[2].properties.isEdited = true
        let quote = try #require(items[3].properties.replyDetails)
        let history = ReplyHistory(startID: "$coffee", room: room)
        var index = ReplyHistoryIndex(items)
        let edited = try #require(history.chain(in: index).entries.dropFirst().first)
        #expect(edited.edited)
        #expect(edited.senderID == items[2].sender.id)
        #expect(edited.sender != edited.senderID)
        index.ignoredUserIDs = [items[2].sender.id]
        let detached = ReplyHistoryIndex([items[3]], preserving: index, composerReplyID: "$platform")
        items[3].properties.replyDetails = .loaded(sender: items[2].sender, eventID: "$platform", eventContent: .redacted)
        let redacted = ReplyHistoryIndex([items[3]], preserving: detached)
        for current in [index, detached, redacted] {
            let chain = history.chain(in: current)
            #expect(chain.entries.map(\.id) == ["$coffee"])
            #expect(chain.unavailable)
            #expect(chain.lookup == nil)
            #expect(current.loadedCount(from: "$coffee") == nil)
            #expect(!current.canExpand("$platform"))
            #expect(current.currentQuote(quote) == .error(eventID: "$platform", message: L10n.errorMessageNotFound))
        }
    }
    
    @Test("A fetched threaded event never supplies a fallback parent")
    func rawThread() async throws {
        let history = ReplyHistory(startID: "1", room: room)
        let lookup = try #require(history.chain(in: .init()).lookup)
        let event = Self.event("1", parent: "2")
        event.threadRootEventIdReturnValue = "3"
        room.loadOrFetchEventDetailsForReturnValue = .success(event)
        await history.load(lookup)
        let chain = history.chain(in: .init())
        #expect(chain.entries.count == 1)
        #expect(chain.lookup == nil)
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
        #expect(chain.lookup == nil)
    }
    
    @Test("An embedded redaction takes precedence over an older loaded message")
    func embeddedRedaction() {
        var items = messages
        let original = items[2]
        items[3].properties.replyDetails = .loaded(sender: original.sender, eventID: "$platform", eventContent: .redacted)
        let history = ReplyHistory(startID: "$order", room: room)
        let chain = history.chain(in: .init(items))
        #expect(chain.entries.last?.body == L10n.commonMessageRemoved)
        #expect(chain.lookup == nil)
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
        #expect(chain.lookup == nil)
    }
    
    private func loadPage(_ history: ReplyHistory, length: Int) async -> ReplyHistory.Chain {
        let index = ReplyHistoryIndex()
        for _ in 0..<4 {
            guard let lookup = history.chain(in: index).lookup, let number = Int(lookup.id) else { break }
            let parent = number < length ? String(number + 1) : nil
            room.loadOrFetchEventDetailsForReturnValue = .success(Self.event(lookup.id, parent: parent))
            await history.load(lookup)
        }
        return history.chain(in: index)
    }
    
    fileprivate static func event(_ id: String, parent: String?) -> TimelineEventSDKMock {
        let event = TimelineEventSDKMock()
        event.eventIdReturnValue = id
        event.senderIdReturnValue = "@alice:matrix.org"
        event.timestampReturnValue = 1000
        event.contentReturnValue = .messageLike(content: .roomMessage(messageType: .text(content: .init(body: "Old text", formatted: nil)),
                                                                      inReplyToEventId: parent))
        return event
    }
}

extension TimelineViewModelTests {
    @Test("Account updates hide cached metadata and block stale requests before members arrive")
    func accountIgnoreChange() async throws {
        let ignored = CurrentValueSubject<[String]?, Never>(nil)
        let room = JoinedRoomProxyMock(.init(members: []))
        let timeline = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: [])),
                                              roomProxy: room, ignoredUsersPublisher: ignored.asCurrentValuePublisher())
        timeline.context.send(viewAction: .showReplyHistory("1"))
        let history = try #require(timeline.context.replyHistory)
        #expect(history.chain(in: timeline.state.replyHistoryIndex).lookup == nil)
        let ready = deferFulfillment(timeline.context.$viewState) { $0.replyHistoryIndex.canExpand("1") }
        ignored.send([])
        try await ready.fulfill()
        let lookup = try #require(history.chain(in: timeline.state.replyHistoryIndex).lookup)
        room.loadOrFetchEventDetailsForReturnValue = .success(ReplyHistoryTests.event("1", parent: "2"))
        await history.load(lookup)
        let visible = history.chain(in: timeline.state.replyHistoryIndex)
        #expect(visible.entries.first?.senderID == "@alice:matrix.org")
        let stale = try #require(visible.lookup)
        let hidden = deferFulfillment(timeline.context.$viewState) { $0.replyHistoryIndex.ignoredUserIDs == ["@alice:matrix.org"] }
        ignored.send(["@alice:matrix.org"])
        try await hidden.fulfill()
        let chain = history.chain(in: timeline.state.replyHistoryIndex)
        #expect(chain.entries.isEmpty)
        #expect(chain.lookup == nil)
        #expect(chain.unavailable)
        await history.load(stale)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 1)
        let restored = deferFulfillment(timeline.context.$viewState) { $0.replyHistoryIndex.ignoredUserIDs == [] }
        ignored.send([])
        try await restored.fulfill()
        let retry = try #require(history.chain(in: timeline.state.replyHistoryIndex).lookup)
        room.loadOrFetchEventDetailsForReturnValue = .success(ReplyHistoryTests.event("2", parent: nil))
        await history.load(retry)
        #expect(history.chain(in: timeline.state.replyHistoryIndex).entries.map(\.id) == ["1", "2"])
    }
    
    @Test("A room member becoming ignored hides loaded ancestors with an empty account list")
    func memberIgnoreChange() async throws {
        let items = ReplyHistorySmokeFixture.messages
        let room = JoinedRoomProxyMock(.init(members: []))
        let members = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([])
        room.membersPublisher = members.asCurrentValuePublisher()
        let timeline = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: items)), roomProxy: room)
        timeline.context.send(viewAction: .showReplyHistory("$coffee"))
        let history = try #require(timeline.context.replyHistory)
        #expect(history.chain(in: timeline.state.replyHistoryIndex).entries.count == 4)
        let hidden = deferFulfillment(timeline.context.$viewState) { !$0.replyHistoryIndex.canExpand("$platform") }
        members.send([RoomMemberProxyMock(with: .init(userID: items[2].sender.id, membership: .join, isIgnored: true))])
        try await hidden.fulfill()
        let chain = history.chain(in: timeline.state.replyHistoryIndex)
        #expect(chain.entries.map(\.id) == ["$coffee"])
        #expect(chain.unavailable)
        #expect(chain.lookup == nil)
    }
    
    @Test("A lookup invalidated by a focus change can be retried on returning to its thread")
    func staleThreadLookup() async throws {
        var item = ReplyHistorySmokeFixture.messages[2]
        item.properties.isThreaded = true
        let room = JoinedRoomProxyMock(.init())
        let controller = TimelineControllerMock(.init(timelineKind: .thread(rootEventID: "$station"), timelineItems: [item]))
        let timeline = TimelineViewModel.mock(timelineController: controller, roomProxy: room)
        timeline.context.send(viewAction: .showReplyHistory("$platform"))
        let history = try #require(timeline.context.replyHistory)
        let lookup = try #require(history.chain(in: timeline.state.replyHistoryIndex).lookup)
        room.loadOrFetchEventDetailsForClosure = { _ in
            await MainActor.run { controller.timelineKind = .detached }
            return .failure(.eventNotFound)
        }
        await history.load(lookup)
        controller.timelineKind = .thread(rootEventID: "$station")
        let retry = try #require(history.chain(in: timeline.state.replyHistoryIndex).lookup)
        #expect(retry.id == lookup.id)
        #expect(retry != lookup)
        room.loadOrFetchEventDetailsForClosure = nil
        room.loadOrFetchEventDetailsForReturnValue = .success(ReplyHistoryTests.event("$time", parent: nil))
        await history.load(retry)
        #expect(history.chain(in: timeline.state.replyHistoryIndex).entries.last?.isMetadataOnly == true)
        #expect(room.loadOrFetchEventDetailsForCallsCount == 2)
    }
    
    @Test("A detached window opened from a thread stops at threaded links")
    func detachedThreadHistory() async throws {
        var items = ReplyHistorySmokeFixture.messages
        items[2].properties.isThreaded = true
        let controller = TimelineControllerMock(.init(timelineKind: .thread(rootEventID: "$station"), timelineItems: items))
        let timeline = TimelineViewModel.mock(timelineController: controller)
        #expect(timeline.state.replyHistoryIndex.loadedCount(from: "$order") == 5)
        let detached = deferFulfillment(timeline.context.$viewState) { $0.replyHistoryIndex.loadedCount(from: "$order") == 3 }
        controller.timelineKind = .detached
        controller.callbacks.send(.updatedTimelineItems(timelineItems: items, isSwitchingTimelines: true))
        try await detached.fulfill()
        #expect(!timeline.state.replyHistoryIndex.canExpand("$platform", fromThreadedMessage: true))
        #expect(timeline.state.replyHistoryIndex.entry(for: "$platform")?.parent == nil)
    }
    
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
