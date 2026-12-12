//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Observation
import Testing

struct SearchScreenViewModelTests {
    let viewModel: SearchScreenViewModelProtocol
    let searchService: SearchServiceProxyMock
    let userIndicatorController: UserIndicatorControllerMock
    let userSettings: UserSettings
    /// The rooms known to the client, empty until the room list loads.
    let staticRoomListSubject = CurrentValueSubject<[RoomSummary], Never>([])
    let resultsSubject = CurrentValueSubject<[SearchServiceResult], Never>([])
    let cachedRoom = RoomSummary.mock(id: "!chat:example.org", name: "Sam + 2 others", activeMembersCount: 3)
    let recipient = UserProfile(userID: "@signal_sam:beeper.local", displayName: "Sam", avatarURL: .mockMXCAvatar)
    /// Fires with the query each time the (async, debounced) message search runs.
    let setQuerySubject = PassthroughSubject<String, Never>()
    /// Fires each time an indicator is submitted.
    let submitIndicatorSubject = PassthroughSubject<Void, Never>()
    /// Fires each time a search backfill is started, with whether it used the foreground strategy.
    let startSearchBackfillSubject = PassthroughSubject<Bool, Never>()
    
    var context: SearchScreenViewModelType.Context {
        viewModel.context
    }
    
    init() {
        searchService = SearchServiceProxyMock()
        searchService.resultsPublisher = resultsSubject.asCurrentValuePublisher()
        searchService.underlyingPaginationStatePublisher = CurrentValueSubject(.idle(endReached: true)).asCurrentValuePublisher()
        searchService.setQueryClosure = { [setQuerySubject] query in
            setQuerySubject.send(query)
            return .success(())
        }
        
        userIndicatorController = UserIndicatorControllerMock()
        userIndicatorController.submitIndicatorDelayClosure = { [submitIndicatorSubject] _, _ in
            submitIndicatorSubject.send(())
        }
        
        let clientProxy = ClientProxyMock(.init())
        clientProxy.searchService = searchService
        clientProxy.startSearchBackfillStrategyClosure = { [startSearchBackfillSubject] strategy in
            startSearchBackfillSubject.send(strategy == .foreground)
        }
        let staticRoomSummaryProvider = RoomSummaryProviderMock(.init())
        staticRoomSummaryProvider.roomListPublisher = staticRoomListSubject.asCurrentValuePublisher()
        clientProxy.staticRoomSummaryProvider = staticRoomSummaryProvider
        clientProxy.roomSummaryForIdentifierClosure = { [staticRoomListSubject] identifier in
            staticRoomListSubject.value.first { $0.id == identifier }
        }
        
        userSettings = UserSettings.mock()
        
        viewModel = SearchScreenViewModel(roomSummaryProvider: RoomSummaryProviderMock(.init(state: .loaded(.mockRooms))),
                                          userSession: UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings)),
                                          userIndicatorController: userIndicatorController)
    }
    
    @Test("Searching chats filters rooms without searching messages")
    func roomSearch() async throws {
        let deferred = deferFulfillment(context.observe(\.viewState.rooms)) { $0.count == 1 }
        context.searchQuery = "Second"
        try await deferred.fulfill()
        
        // The rooms tab must not trigger the slow message search.
        #expect(!searchService.setQueryCalled)
    }
    
    @Test("Searching messages submits the current query")
    func messageSearch() async throws {
        let deferred = deferFulfillment(setQuerySubject) { $0 == "Foundation" }
        context.searchMode = .messages
        context.searchQuery = "Foundation"
        try await deferred.fulfill()
        
        #expect(searchService.setQueryReceivedQuery == "Foundation")
    }
    
    @Test("A late bridge identity updates both hits without changing their senders or destinations")
    func lateBridgeIdentity() async throws {
        try await loadMessages(in: cachedRoom)
        let original = context.viewState.messages
        #expect(original.map(\.roomName) == ["Sam + 2 others", "Sam + 2 others"])
        #expect(original.first?.roomAvatar == .room(id: cachedRoom.id, name: cachedRoom.name, avatarURL: nil))
        
        let direct = cachedRoom.applying(.direct(recipient, joinedIDs: [RoomMemberProxyMock.mockMe.userID, "@signalbot:beeper.local", recipient.id]))
        try await publishRoom(direct)
        
        let messages = context.viewState.messages
        #expect(messages.map(\.roomName) == ["Sam", "Sam"])
        #expect(messages.map(\.roomAvatar) == [.heroes([recipient]), .heroes([recipient])])
        #expect(messages.map(\.senderName) == ["Sender", L10n.commonYou])
        #expect(messages.map(\.id) == ["$first", "$second"])
        #expect(messages.map(\.preview) == original.map(\.preview))
        #expect(searchService.setQueryCallsCount == 1)
        #expect(!searchService.paginateCalled)
        
        let selected = try #require(messages.last)
        let opened = deferFulfillment(viewModel.actionsPublisher) { action in
            guard case let .presentRoom(roomID, eventID) = action else { return false }
            return roomID == cachedRoom.id && eventID == "$second"
        }
        context.send(viewAction: .selectMessage(roomID: selected.roomID, eventID: selected.id))
        try await opened.fulfill()
    }
    
    @Test("Local name and photo changes refresh existing hits and clearing restores the original picture")
    func localContactChanges() async throws {
        let direct = cachedRoom.applying(.direct(recipient))
        try await loadMessages(in: direct)
        let original = context.viewState.messages
        #expect(original.first?.roomAvatar == .heroes([recipient]))
        
        let nickname = LocalContactOverride(name: "Sammy")
        try await publishRoom(direct.applying(nickname, to: recipient))
        #expect(context.viewState.messages.first?.roomName == "Sammy")
        
        let photo = LocalContactOverride(name: "Sammy", photo: Data([1, 2, 3]))
        try await publishRoom(direct.applying(photo, to: recipient))
        #expect(context.viewState.messages.first?.roomAvatar == .heroes([photo.applying(to: recipient)]))
        
        try await publishRoom(direct)
        #expect(context.viewState.messages == original)
        #expect(searchService.setQueryCallsCount == 1)
        #expect(!searchService.paginateCalled)
    }
    
    @Test("Unrelated room changes leave the displayed results untouched")
    func unrelatedRoomUpdate() async throws {
        try await loadMessages(in: cachedRoom)
        let original = withObservationTracking {
            context.viewState.messages
        } onChange: {
            Issue.record("An unrelated summary triggered a view state update")
        }
        #expect(original.count == 2)
        
        staticRoomListSubject.send([.mock(id: "!other:example.org", name: "Other"), cachedRoom])
        // Wait behind the room list delivery on the same serial queue.
        try await deferFulfillment(Just(true).receive(on: DispatchQueue.main)) { $0 }.fulfill()
        
        #expect(context.viewState.messages == original)
        #expect(searchService.setQueryCallsCount == 1)
        #expect(!searchService.paginateCalled)
    }
    
    @Test("A room update cannot restore messages from a previous query")
    func replacementQuery() async throws {
        try await loadMessages(in: cachedRoom)
        #expect(context.viewState.messages.count == 2)
        context.searchMode = .rooms
        let cleared = deferFulfillment(context.observe(\.viewState.messages)) { $0.isEmpty }
        context.searchQuery = "Second"
        try await cleared.fulfill()
        
        let direct = cachedRoom.applying(.direct(recipient))
        userSettings.account.searchBreadcrumbs = [.room(roomID: direct.id)]
        let resolved = deferFulfillment(context.observe(\.viewState.breadcrumbs)) { $0 == [.room(SearchScreenRoom(direct))] }
        staticRoomListSubject.send([direct])
        try await resolved.fulfill()
        
        #expect(context.viewState.messages.isEmpty)
        #expect(searchService.setQueryCallsCount == 1)
    }
    
    @Test("The messages tab stays pending until the search starts")
    func switchToMessages() async throws {
        let deferredRooms = deferFulfillment(context.observe(\.viewState.rooms)) { $0.count == 1 }
        context.searchQuery = "Second"
        try await deferredRooms.fulfill()
        #expect(!context.viewState.isSearchPending)
        
        // The view model only reacts to the switch asynchronously, so the empty state mustn't flash in the meantime.
        let deferredSearch = deferFulfillment(setQuerySubject) { $0 == "Second" }
        context.searchMode = .messages
        #expect(context.viewState.isSearchPending)
        try await deferredSearch.fulfill()
        
        #expect(!context.viewState.isSearchPending)
    }
    
    @Test("Opening messages starts foreground backfill")
    func openMessages() async throws {
        let deferred = deferFulfillment(startSearchBackfillSubject) { $0 }
        context.searchMode = .messages
        try await deferred.fulfill()
    }
    
    @Test("A failed message search shows an error")
    func messageSearchFailure() async throws {
        searchService.setQueryClosure = { _ in .failure(.sdkError(SearchScreenViewModelTestsError.failed)) }
        
        let deferred = deferFulfillment(submitIndicatorSubject) { _ in true }
        context.searchMode = .messages
        context.searchQuery = "Foundation"
        try await deferred.fulfill()
        
        #expect(userIndicatorController.submitIndicatorDelayCalled)
    }
    
    @Test("Selecting a room opens that room")
    func roomSelection() async throws {
        let deferred = deferFulfillment(viewModel.actionsPublisher) { action in
            switch action {
            case .presentRoom(let roomID, _):
                roomID == "2"
            case .cancel:
                false
            }
        }
        
        context.send(viewAction: .selectRoom(roomID: "2"))
        
        try await deferred.fulfill()
    }
    
    @Test("Room selections and submitted queries move to the top of the history")
    func searchHistory() {
        // Typing alone doesn't record the query, only submitting it does.
        context.searchQuery = "Second"
        context.send(viewAction: .selectRoom(roomID: "2"))
        
        #expect(userSettings.account.searchBreadcrumbs == [.room(roomID: "2")])
        
        context.send(viewAction: .submitQuery)
        
        #expect(userSettings.account.searchBreadcrumbs == [.query("Second"), .room(roomID: "2")])
        
        // Selecting the same room again from the empty state only bumps it back to the top.
        context.searchQuery = ""
        context.send(viewAction: .selectRoom(roomID: "2"))
        
        #expect(userSettings.account.searchBreadcrumbs == [.room(roomID: "2"), .query("Second")])
        
        // Submitting an empty query records nothing.
        context.send(viewAction: .submitQuery)
        
        #expect(userSettings.account.searchBreadcrumbs == [.room(roomID: "2"), .query("Second")])
    }
    
    @Test("Removing a breadcrumb preserves the other entries")
    func removeBreadcrumbs() {
        userSettings.account.searchBreadcrumbs = [.query("Second"), .room(roomID: "2")]
        
        context.send(viewAction: .removeBreadcrumb(.query("Second")))
        
        #expect(userSettings.account.searchBreadcrumbs == [.room(roomID: "2")])
        
        context.send(viewAction: .removeBreadcrumb(.room(SearchScreenRoom(.mock(id: "2", name: "Second")))))
        
        #expect(userSettings.account.searchBreadcrumbs.isEmpty)
    }
    
    @Test("Clearing the history removes all breadcrumbs")
    func clearBreadcrumbs() {
        userSettings.account.searchBreadcrumbs = [.query("Second"), .room(roomID: "2")]
        
        context.send(viewAction: .clearBreadcrumbs)
        
        #expect(userSettings.account.searchBreadcrumbs.isEmpty)
    }
    
    @Test("Stored queries and rooms appear in order")
    func storedBreadcrumbs() async throws {
        staticRoomListSubject.send([.mock(id: "2", name: "Second")])
        
        let deferred = deferFulfillment(context.observe(\.viewState.breadcrumbs)) { $0.count == 2 }
        userSettings.account.searchBreadcrumbs = [.query("Second"), .room(roomID: "2")]
        try await deferred.fulfill()
        
        #expect(context.viewState.breadcrumbs.map(\.id) == ["query-Second", "room-2"])
    }
    
    @Test("Rooms the user has left are hidden from the history")
    func leftRoom() async throws {
        staticRoomListSubject.send([.mock(id: "2", name: "Second"), .mock(id: "left", name: "Left", isJoined: false)])
        
        let deferred = deferFulfillment(context.observe(\.viewState.breadcrumbs)) { !$0.isEmpty }
        userSettings.account.searchBreadcrumbs = [.room(roomID: "left"), .room(roomID: "2")]
        try await deferred.fulfill()
        
        #expect(context.viewState.breadcrumbs.map(\.id) == ["room-2"])
    }
    
    @Test("Room breadcrumbs appear when the room list loads")
    func coldStart() async throws {
        var deferred = deferFulfillment(context.observe(\.viewState.breadcrumbs)) { $0.count == 1 }
        userSettings.account.searchBreadcrumbs = [.query("Second"), .room(roomID: "2")]
        try await deferred.fulfill()
        
        #expect(context.viewState.breadcrumbs.map(\.id) == ["query-Second"])
        
        deferred = deferFulfillment(context.observe(\.viewState.breadcrumbs)) { $0.count == 2 }
        staticRoomListSubject.send([.mock(id: "2", name: "Second")])
        try await deferred.fulfill()
        
        #expect(context.viewState.breadcrumbs.map(\.id) == ["query-Second", "room-2"])
    }
    
    @Test("Cancelling search sends a cancellation action")
    func cancel() async throws {
        let deferred = deferFulfillment(viewModel.actionsPublisher) { action in
            switch action {
            case .cancel:
                true
            default:
                false
            }
        }
        
        context.send(viewAction: .cancel)
        
        try await deferred.fulfill()
    }
    
    private func loadMessages(in room: RoomSummary) async throws {
        staticRoomListSubject.send([room])
        let searched = deferFulfillment(setQuerySubject) { $0 == "Foundation" }
        context.searchMode = .messages
        context.searchQuery = "Foundation"
        try await searched.fulfill()
        
        let loaded = deferFulfillment(context.observe(\.viewState.messages)) { $0.count == 2 }
        resultsSubject.send([.init(roomID: room.id, eventID: "$first", sender: .init(id: recipient.id, displayName: "Sender", avatarURL: .mockMXCUserAvatar),
                                   content: .message(.text(.init(body: "Foundation"))), timestamp: .distantPast),
                             .init(roomID: room.id, eventID: "$second", sender: .init(id: RoomMemberProxyMock.mockMe.userID),
                                   content: .message(.text(.init(body: "Second Foundation"))), timestamp: .distantFuture)])
        try await loaded.fulfill()
    }
    
    private func publishRoom(_ room: RoomSummary) async throws {
        let updated = deferFulfillment(context.observe(\.viewState.messages)) { messages in
            messages.count == 2 && messages.allSatisfy { $0.roomName == room.name && $0.roomAvatar == room.avatar }
        }
        staticRoomListSubject.send([room])
        try await updated.fulfill()
    }
}

private enum SearchScreenViewModelTestsError: Error {
    case failed
}
