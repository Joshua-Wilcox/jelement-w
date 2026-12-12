// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import Foundation
import Testing

struct RoomSearchScreenViewModelTests {
    @Test("Short search results do not start halfway through the first word")
    func shortMatch() {
        let snippet = RoomSearchSnippet(body: "Could you save two balcony tickets for Friday?", query: "tickets")
        #expect(snippet.prefix == "Could you save two balcony ")
        #expect(snippet.match == "tickets")
    }
    
    @Test("Long matches preserve the literal spelling and nearby content without splitting emoji")
    func longMatch() {
        let body = String(repeating: "🧑‍💻", count: 100) + " Café\n   tickets Friday " + String(repeating: "🗓️", count: 240)
        let result = RoomSearchSnippet(body: body, query: "cafe Tickets")
        #expect(result.prefix == "…" + String(repeating: "🧑‍💻", count: 23) + " ")
        #expect(result.match == "Café tickets")
        #expect(result.suffix.hasPrefix(" Friday "))
        #expect(result.suffix.hasSuffix("…"))
    }
    
    @Test("An indexed match without a literal substring retains the preview without highlighting")
    func tokenMatch() {
        let result = RoomSearchSnippet(body: "A short message", query: "message short")
        #expect(result.prefix == "A short message")
        #expect(result.match.isEmpty)
        #expect(result.suffix.isEmpty)
    }
    
    @Test("Rapid edits submit only the latest non-empty query")
    func rapidEdits() async throws {
        let service = SearchServiceProxyMock(.init())
        let viewModel = makeViewModel([service], debounce: .milliseconds(20))
        let context = viewModel.context
        #expect(context.viewState.phase == .initial)
        context.send(viewAction: .updateQuery("   "))
        #expect(context.viewState.phase == .initial)
        let loaded = deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }
        context.send(viewAction: .updateQuery("bo"))
        context.send(viewAction: .updateQuery(" book "))
        #expect(context.viewState.phase == .loading)
        try await loaded.fulfill()
        #expect(service.setQueryReceivedInvocations == ["book"])
    }
    
    @Test("Only unique events in this chat can be selected, even after a repeated query")
    func repeatedQuery() async throws {
        let old = SearchServiceProxyMock.Configuration()
        let current = SearchServiceProxyMock.Configuration()
        let viewModel = makeViewModel([SearchServiceProxyMock(old), SearchServiceProxyMock(current)])
        let context = viewModel.context
        #expect(context.viewState.results.isEmpty)
        try await search(context, expecting: .complete)
        old.results.send([result("$one")])
        let previous = context.viewState.generation
        #expect(context.viewState.results.count == 1)
        context.send(viewAction: .updateQuery(""))
        #expect(context.viewState.results.isEmpty)
        try await search(context, expecting: .complete)
        current.results.send([result("$other", roomID: "!other:example.org"), result("$one"), result("$one"), result("")])
        old.results.send([result("$late")])
        old.pagination.send(.loading)
        #expect(context.viewState.results.map(\.eventID) == ["$one"])
        #expect(context.viewState.phase == .complete)
        
        let generation = context.viewState.generation
        context.send(viewAction: .selectEvent("$one", generation: previous))
        context.send(viewAction: .selectEvent("$other", generation: generation))
        #expect(context.viewState.results.count == 1)
        let selected = deferFulfillment(viewModel.actionsPublisher) { $0 == .selectEvent(eventID: "$one") }
        context.send(viewAction: .selectEvent("$one", generation: generation))
        try await selected.fulfill()
        #expect(context.viewState.results.isEmpty)
    }
    
    @Test("Empty and unresolved pages allow one request per tap until the end")
    func emptyPages() async throws {
        let configuration = SearchServiceProxyMock.Configuration()
        configuration.pagination.send(.idle(endReached: false))
        let service = SearchServiceProxyMock(configuration)
        let viewModel = makeViewModel([service])
        let context = viewModel.context
        #expect(!service.paginateWithResultCalled)
        try await search(context, expecting: .more)
        #expect(context.viewState.results.isEmpty)
        let action = RoomSearchScreenViewAction.loadMore(context.viewState.generation)
        context.send(viewAction: action)
        context.send(viewAction: action)
        #expect(context.viewState.phase == .loading)
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .more }.fulfill()
        #expect(service.paginateWithResultCallsCount == 1)
        context.send(viewAction: action)
        configuration.results.send([result("$later")])
        configuration.pagination.send(.idle(endReached: true))
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }.fulfill()
        context.send(viewAction: action)
        #expect(context.viewState.results.map(\.eventID) == ["$later"])
        #expect(service.paginateWithResultCallsCount == 2)
    }
    
    @Test("An unavailable service or failed query can be retried with a fresh service", arguments: [true, false])
    func initialFailure(unavailable: Bool) async throws {
        let failed = SearchServiceProxyMock(.init(query: .failure(.sdkError(CancellationError()))))
        let next = SearchServiceProxyMock(.init())
        let viewModel = makeViewModel([unavailable ? nil : failed, next])
        let context = viewModel.context
        #expect(context.viewState.phase == .initial)
        try await search(context, expecting: .failed)
        #expect(!next.setQueryCalled)
        context.send(viewAction: .retry(context.viewState.generation))
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }.fulfill()
        #expect(next.setQueryReceivedInvocations == ["book"])
    }
    
    @Test("Page errors keep existing matches until Retry restarts the query")
    func pageFailure() async throws {
        let configuration = SearchServiceProxyMock.Configuration(page: .failure(.sdkError(CancellationError())))
        configuration.results.send([result("$first")])
        configuration.pagination.send(.idle(endReached: false))
        let next = SearchServiceProxyMock(.init())
        let viewModel = makeViewModel([SearchServiceProxyMock(configuration), next])
        let context = viewModel.context
        #expect(context.viewState.phase == .initial)
        try await search(context, expecting: .more)
        context.send(viewAction: .loadMore(context.viewState.generation))
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .pageFailed }.fulfill()
        configuration.pagination.send(.idle(endReached: false))
        #expect(context.viewState.phase == .pageFailed)
        #expect(context.viewState.results.count == 1)
        context.send(viewAction: .retry(context.viewState.generation))
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }.fulfill()
        #expect(context.viewState.results.isEmpty)
        #expect(next.setQueryReceivedInvocations == ["book"])
    }
    
    @Test("Replacing and closing a query revoke only its own SDK service")
    func cancelScopedService() async throws {
        let first = SearchServiceProxyMock(.init())
        let second = SearchServiceProxyMock(.init())
        let viewModel = makeViewModel([first, second])
        let context = viewModel.context
        try await search(context, expecting: .complete)
        context.send(viewAction: .updateQuery("chapter"))
        #expect(first.cancelRoomSearchCallsCount == 1)
        try await deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }.fulfill()
        #expect(!second.cancelRoomSearchCalled)
        context.send(viewAction: .stop)
        #expect(second.cancelRoomSearchCallsCount == 1)
        #expect(context.viewState.results.isEmpty)
    }
    
    @Test("A suspended first query is revoked before another starts and cannot replace its results")
    func suspendedRequest() async throws {
        let old = SearchServiceProxyMock(.init())
        let current = SearchServiceProxyMock.Configuration()
        current.results.send([result("$later")])
        let next = SearchServiceProxyMock(current)
        let viewModel = makeViewModel([old, next])
        let context = viewModel.context
        let changes = PassthroughSubject<Bool, Never>()
        var gate: CheckedContinuation<Void, Never>?
        old.setQueryClosure = { @MainActor _ in
            await withCheckedContinuation { continuation in
                gate = continuation
                changes.send(true)
            }
            changes.send(false)
            return .failure(.sdkError(CancellationError()))
        }
        #expect(context.viewState.phase == .initial)
        let entered = deferFulfillment(changes) { $0 }
        context.send(viewAction: .updateQuery("book"))
        try await entered.fulfill()
        let suspended = try #require(gate)
        defer { gate?.resume() }
        #expect(!old.cancelRoomSearchCalled)
        #expect(!next.setQueryCalled)
        let loaded = deferFulfillment(context.observe(\.viewState.phase)) { $0 == .complete }
        context.send(viewAction: .updateQuery("chapter"))
        #expect(old.cancelRoomSearchCallsCount == 1)
        try await loaded.fulfill()
        #expect(context.viewState.results.map(\.eventID) == ["$later"])
        let returned = deferFulfillment(changes) { !$0 }
        gate = nil
        suspended.resume()
        try await returned.fulfill()
        #expect(context.viewState.phase == .complete)
        #expect(context.viewState.query == "chapter")
        #expect(context.viewState.results.map(\.eventID) == ["$later"])
        #expect(!next.cancelRoomSearchCalled)
    }
    
    @Test("Revocation clears selected results and does not permit a stale jump")
    func revoke() async throws {
        let configuration = SearchServiceProxyMock.Configuration()
        let viewModel = makeViewModel([SearchServiceProxyMock(configuration)])
        let context = viewModel.context
        try await search(context, expecting: .complete)
        configuration.results.send([result("$saved")])
        #expect(context.viewState.results.count == 1)
        let generation = context.viewState.generation
        configuration.results.send([])
        context.send(viewAction: .selectEvent("$saved", generation: generation))
        #expect(context.viewState.query == "book")
        #expect(context.viewState.results.isEmpty)
    }
    
    @Test("Cancel clears the query and prevents delayed results from reopening search")
    func cancel() async throws {
        let configuration = SearchServiceProxyMock.Configuration()
        let viewModel = makeViewModel([SearchServiceProxyMock(configuration)])
        let context = viewModel.context
        try await search(context, expecting: .complete)
        #expect(context.viewState.query == "book")
        let cancelled = deferFulfillment(viewModel.actionsPublisher) { $0 == .cancel }
        context.send(viewAction: .cancel)
        try await cancelled.fulfill()
        configuration.results.send([result("$late")])
        context.send(viewAction: .updateQuery("late"))
        #expect(context.viewState.query.isEmpty)
        #expect(context.viewState.results.isEmpty)
    }
    
    private func makeViewModel(_ services: [SearchServiceProxyMock?], debounce: Duration = .zero) -> RoomSearchScreenViewModel {
        var remaining = services.makeIterator()
        return RoomSearchScreenViewModel(roomID: "!chat:example.org", roomName: "Books", ownUserID: "@self:example.org", mediaProvider: MediaProviderMock(.init()), debounce: debounce) {
            remaining.next() ?? nil
        }
    }
    
    private func search(_ context: RoomSearchScreenViewModel.Context, expecting phase: RoomSearchScreenViewState.Phase) async throws {
        let loaded = deferFulfillment(context.observe(\.viewState.phase)) { $0 == phase }
        context.send(viewAction: .updateQuery("book"))
        try await loaded.fulfill()
    }
    
    private func result(_ id: String, roomID: String = "!chat:example.org") -> SearchServiceResult {
        .init(roomID: roomID, eventID: id, sender: .test, content: .message(.text(.init(body: "book"))), timestamp: .distantPast)
    }
}

private extension SearchServiceProxyMock {
    nonisolated struct Configuration {
        let results = CurrentValueSubject<[SearchServiceResult], Never>([])
        let pagination = CurrentValueSubject<SearchServicePaginationState, Never>(.idle(endReached: true))
        var query: Result<Void, SearchServiceProxyError> = .success(())
        var page: Result<Void, SearchServiceProxyError> = .success(())
    }
    
    convenience init(_ configuration: Configuration) {
        self.init()
        resultsPublisher = configuration.results.asCurrentValuePublisher()
        paginationStatePublisher = configuration.pagination.asCurrentValuePublisher()
        setQueryReturnValue = configuration.query
        paginateWithResultReturnValue = configuration.page
    }
}
