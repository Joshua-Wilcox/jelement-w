// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import Foundation

typealias RoomSearchScreenViewModelType = StateStoreViewModelV2<RoomSearchScreenViewState, RoomSearchScreenViewAction>

final class RoomSearchScreenViewModel: RoomSearchScreenViewModelType, RoomSearchScreenViewModelProtocol {
    private let roomID: String
    private let makeSearchService: () -> SearchServiceProxyProtocol?
    private let debounce: Duration
    private var service: SearchServiceProxyProtocol?
    private var request: Task<Void, Never>?
    private var stopped = false
    private let actions = PassthroughSubject<RoomSearchScreenViewModelAction, Never>()
    var actionsPublisher: AnyPublisher<RoomSearchScreenViewModelAction, Never> { actions.eraseToAnyPublisher() }
    
    init(roomID: String, roomName: String, ownUserID: String, mediaProvider: MediaProviderProtocol, debounce: Duration = .milliseconds(300), makeSearchService: @escaping () -> SearchServiceProxyProtocol?) {
        self.roomID = roomID
        self.makeSearchService = makeSearchService
        self.debounce = debounce
        super.init(initialViewState: .init(roomName: roomName, ownUserID: ownUserID), mediaProvider: mediaProvider)
    }
    
    isolated deinit {
        request?.cancel()
        service?.cancelRoomSearch()
    }
    
    override func process(viewAction: RoomSearchScreenViewAction) {
        guard !stopped else { return }
        switch viewAction {
        case .updateQuery(let text):
            let previous = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
            state.query = text
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard previous != query else { return }
            search(query, delay: debounce)
        case .retry(let generation):
            guard generation == state.generation, state.phase == .failed || state.phase == .pageFailed else { return }
            // A failed page may have consumed the SDK stream, so restart with a fresh service.
            search(state.query.trimmingCharacters(in: .whitespacesAndNewlines), delay: .zero)
        case .loadMore(let generation):
            guard generation == state.generation, state.phase == .more, let service else { return }
            loadMore(service, generation: generation)
        case .selectEvent(let eventID, let generation):
            guard generation == state.generation, state.results.contains(where: { $0.eventID == eventID && $0.roomID == roomID }) else { return }
            stop()
            actions.send(.selectEvent(eventID: eventID))
        case .cancel:
            stop()
            actions.send(.cancel)
        case .stop:
            stop()
        }
    }
    
    private func stop() {
        stopped = true
        invalidate()
        state.query = ""
    }
    
    private func invalidate() {
        request?.cancel()
        request = nil
        cancellables.removeAll()
        // Swift cancellation alone leaves an outstanding UniFFI future alive.
        service?.cancelRoomSearch()
        service = nil
        state.generation = UUID()
        state.results = []
        state.phase = .initial
    }
    
    private func search(_ query: String, delay: Duration) {
        invalidate()
        guard !query.isEmpty else { return }
        state.phase = .loading
        let generation = state.generation
        request = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, self?.state.generation == generation else { return }
            guard let service = self?.makeSearchService() else {
                self?.state.phase = .failed
                return
            }
            self?.service = service
            let result = await service.setQuery(query)
            guard let self, !Task.isCancelled, state.generation == generation else { return }
            switch result {
            case .failure:
                service.cancelRoomSearch()
                self.service = nil
                state.phase = .failed
            case .success:
                observe(service, generation: generation)
            }
        }
    }
    
    private func observe(_ service: SearchServiceProxyProtocol, generation: UUID) {
        request = nil
        service.resultsPublisher.sink { [weak self] results in
            guard let self, state.generation == generation else { return }
            var seen = Set<String>()
            state.results = results.filter { $0.roomID == roomID && !$0.eventID.isEmpty && seen.insert($0.eventID).inserted }
        }.store(in: &cancellables)
        
        service.paginationStatePublisher.sink { [weak self] pagination in
            guard let self, state.generation == generation, request == nil, state.phase != .pageFailed else { return }
            updatePagination(pagination)
        }.store(in: &cancellables)
    }
    
    private func loadMore(_ service: SearchServiceProxyProtocol, generation: UUID) {
        state.phase = .loading
        request = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await service.paginateWithResult()
            guard let self, !Task.isCancelled, state.generation == generation else { return }
            request = nil
            switch result {
            case .success:
                updatePagination(service.paginationStatePublisher.value)
            case .failure:
                state.phase = .pageFailed
            }
        }
    }
    
    private func updatePagination(_ pagination: SearchServicePaginationState) {
        switch pagination {
        case .loading: state.phase = .loading
        case .idle(let endReached): state.phase = endReached ? .complete : .more
        }
    }
}
