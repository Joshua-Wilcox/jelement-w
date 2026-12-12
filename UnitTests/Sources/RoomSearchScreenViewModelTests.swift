// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import Foundation
import Testing

struct RoomSearchScreenViewModelTests {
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
        return RoomSearchScreenViewModel(roomID: "!chat:example.org", roomName: "Books", mediaProvider: MediaProviderMock(.init()), debounce: debounce) {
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
