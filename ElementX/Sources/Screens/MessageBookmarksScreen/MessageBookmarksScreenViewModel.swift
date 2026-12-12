// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import Foundation

final class MessageBookmarksScreenViewModel: StateStoreViewModelV2<MessageBookmarksScreenViewState, MessageBookmarksScreenViewAction>, MessageBookmarksScreenViewModelProtocol {
    private let store: MessageBookmarkStore
    private let actions = PassthroughSubject<MessageBookmarksScreenCoordinatorAction, Never>()
    var actionsPublisher: AnyPublisher<MessageBookmarksScreenCoordinatorAction, Never> { actions.eraseToAnyPublisher() }
    
    init(parameters: MessageBookmarksScreenCoordinatorParameters) {
        store = parameters.store
        store.retryLoading()
        super.init(initialViewState: .init(hasLoadError: store.hasLoadError))
        let provider = parameters.staticRoomSummaryProvider
        let roomID = parameters.roomID
        store.bookmarksPublisher.combineLatest(provider.roomListPublisher, provider.statePublisher)
            .sink { [weak self] bookmarks, rooms, status in
                self?.update(bookmarks.filter { roomID == nil || $0.roomID == roomID }, rooms: rooms, status: status)
            }
            .store(in: &cancellables)
        
        // A membership change must never replay a snippet discarded on loss of access.
        parameters.previews.sink { [weak self] previews in
            guard let self else { return }
            state.rows = state.rows.map { row in
                var row = row
                let preview = previews[row.id.eventID]
                row.preview = row.roomName != nil && preview?.roomID == row.id.roomID && preview?.text.isEmpty == false ? preview : nil
                return row
            }
        }
        .store(in: &cancellables)
    }
    
    override func process(viewAction: MessageBookmarksScreenViewAction) {
        switch viewAction {
        case .select(let id):
            guard state.rows.contains(where: { $0.id == id && $0.roomName != nil }) else { return }
            actions.send(.select(roomID: id.roomID, eventID: id.eventID))
        case .remove(let id):
            guard state.rows.contains(where: { $0.id == id }) else { return }
            do {
                try store.setBookmarked(false, roomID: id.roomID, eventID: id.eventID)
            } catch {
                state.bindings.alertInfo = .init(id: "remove", title: L10n.commonError, message: UntranslatedL10n.screenBookmarksErrorRemoveIos)
            }
        case .retry:
            store.retryLoading()
        case .cancel:
            actions.send(.cancel)
        }
    }
    
    private func update(_ bookmarks: [MessageBookmark], rooms: [RoomSummary], status: RoomSummaryProviderState) {
        let index = Dictionary(rooms.map { ($0.id, $0) }) { _, latest in latest }
        let loading = !status.isLoaded || (rooms.isEmpty && status.totalNumberOfRooms != 0)
        let previous = Dictionary(uniqueKeysWithValues: state.rows.map { ($0.id, $0) })
        state.hasLoadError = store.hasLoadError
        state.rows = bookmarks.map { bookmark in
            guard let room = index[bookmark.roomID], room.isJoined, !room.isSpace, !room.isTombstoned, room.joinRequestType == nil else {
                return MessageBookmarkRow(bookmark: bookmark, roomName: nil, loading: loading && index[bookmark.roomID] == nil)
            }
            return MessageBookmarkRow(bookmark: bookmark, roomName: room.name, loading: false, preview: previous[bookmark.id]?.preview)
        }
    }
}
