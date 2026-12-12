// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import Foundation
import Testing

final class MessageBookmarkStoreTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    
    init() { try? FileManager.default.removeItem(at: file) }
    
    isolated deinit { try? FileManager.default.removeItem(at: file) }
    
    @Test("Repeated saves preserve dates and identical event IDs in different rooms remain independent")
    func reopen() throws {
        let store = MessageBookmarkStore(file: file)
        #expect(store.bookmarksPublisher.value.isEmpty)
        try store.setBookmarked(true, roomID: "a", eventID: "1")
        let first = try #require(store.bookmarksPublisher.value.first)
        try store.setBookmarked(true, roomID: "b", eventID: "1")
        try store.setBookmarked(true, roomID: "a", eventID: "1")
        let reopened = MessageBookmarkStore(file: file)
        #expect(reopened.bookmarksPublisher.value.map(\.roomID) == ["b", "a"])
        #expect(reopened.bookmarksPublisher.value.last == first)
        try reopened.setBookmarked(false, roomID: "b", eventID: "1")
        try reopened.setBookmarked(false, roomID: "b", eventID: "1")
        #expect(MessageBookmarkStore(file: file).bookmarksPublisher.value == [first])
    }
    
    @Test("Duplicate records block writes until the file can be loaded again")
    func corruptFile() throws {
        let item = MessageBookmark(roomID: "a", eventID: "1", savedAt: .now)
        let bytes = try PropertyListEncoder().encode([item, item])
        try bytes.write(to: file)
        let store = MessageBookmarkStore(file: file)
        #expect(store.hasLoadError)
        #expect(throws: MessageBookmarkStore.Failure.unavailable) { try store.setBookmarked(true, roomID: "b", eventID: "2") }
        #expect(try Data(contentsOf: file) == bytes)
        try PropertyListEncoder().encode([item]).write(to: file)
        store.retryLoading()
        #expect(!store.hasLoadError)
        #expect(store.bookmarksPublisher.value == [item])
    }
}

final class MessageBookmarksScreenViewModelTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let index = CurrentValueSubject<[RoomSummary], Never>([])
    private let previews = CurrentValueSubject<[String: MessageBookmarkPreview], Never>([:])
    private var model: MessageBookmarksScreenViewModel!
    private var context: MessageBookmarksScreenViewModel.Context { model.context }
    
    init() { try? FileManager.default.removeItem(at: file) }
    
    isolated deinit { try? FileManager.default.removeItem(at: file) }
    
    @Test("Only current previews and local chat names match within the selected room")
    func search() throws {
        try setupViewModel(roomID: "a")
        #expect(context.viewState.rows.count == 1)
        #expect(context.viewState.rows.first?.loading == true)
        let chat = RoomSummary.mock(id: "a", name: "Taylor").applying(LocalContactOverride(name: "Lex"), to: UserProfile(userID: "@a:example.org"))
        index.send([chat])
        context.query = "lex"
        #expect(context.viewState.matches.first?.roomName == "Lex")
        context.query = "station"
        previews.send(["1": .init(roomID: "b", sender: "Jo", text: "Station", isEdited: false)])
        #expect(context.viewState.matches.isEmpty)
        let snippet = MessageBookmarkPreview(roomID: "a", sender: "Jo", text: "Station", isEdited: true)
        previews.send(["1": snippet])
        #expect(context.viewState.matches.first?.preview == snippet)
        previews.send([:])
        #expect(context.viewState.matches.isEmpty)
        previews.send(["1": snippet])
        index.send([])
        #expect(context.viewState.rows.first?.preview == nil)
        index.send([chat])
        #expect(context.viewState.matches.isEmpty)
        previews.send(["1": snippet])
        #expect(context.viewState.matches.count == 1)
        index.send([.mock(id: "a", name: "Left", isJoined: false)])
        #expect(context.viewState.matches.isEmpty)
        #expect(context.viewState.rows.first?.loading == false)
        #expect(context.viewState.rows.first?.roomName == nil)
    }
    
    @Test("Unavailable bookmarks can be removed and failed removals preserve the row and show an alert")
    func removal() throws {
        try setupViewModel(roomID: nil)
        index.send([.mock(id: "b", name: "Book club")])
        #expect(context.viewState.rows.count == 2)
        context.send(viewAction: .remove(.init(roomID: "a", eventID: "1")))
        #expect(context.viewState.rows.map(\.id.roomID) == ["b"])
        #expect(context.alertInfo == nil)
        try Data("invalid".utf8).write(to: file)
        context.send(viewAction: .remove(.init(roomID: "b", eventID: "1")))
        #expect(context.viewState.rows.count == 1)
        #expect(context.alertInfo != nil)
    }
    
    private func setupViewModel(roomID: String?) throws {
        let store = MessageBookmarkStore(file: file)
        try store.setBookmarked(true, roomID: "a", eventID: "1")
        try store.setBookmarked(true, roomID: "b", eventID: "1")
        let provider = RoomSummaryProviderMock(.init(state: .loaded([])))
        provider.roomListPublisher = index.asCurrentValuePublisher()
        provider.statePublisher = .init(.loaded(totalNumberOfRooms: 2))
        model = MessageBookmarksScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, roomID: roomID, previews: previews.asCurrentValuePublisher()))
    }
}
