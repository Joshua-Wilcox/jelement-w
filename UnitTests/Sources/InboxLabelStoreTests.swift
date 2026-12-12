// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import Foundation
import Testing

final class InboxLabelStoreTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let label = InboxLabel(name: "Family", roomIDs: ["a"])
    
    init() {
        try? FileManager.default.removeItem(at: file)
    }
    
    isolated deinit {
        try? FileManager.default.removeItem(at: file)
    }
    
    @Test("Membership and appearance survive reopening and stale edits cannot overwrite newer changes")
    func reopen() throws {
        let store = InboxLabelStore(file: file)
        #expect(store.labelsPublisher.value.isEmpty)
        try store.save(label)
        let other = InboxLabelStore(file: file)
        #expect(other.labelsPublisher.value == [label])
        try store.toggle(roomID: "b", labelID: label.id)
        #expect(throws: InboxLabelStore.Failure.stale) { try store.save(label, replacing: label) }
        #expect(throws: InboxLabelStore.Failure.stale) { try other.delete(label) }
        var updated = label
        updated.roomIDs.insert("b")
        #expect(InboxLabelStore(file: file).labelsPublisher.value == [updated])
    }
    
    @Test("A temporary file read error can recover on reopen without losing existing labels")
    func transientReadFailure() throws {
        try Data("temporary".utf8).write(to: file)
        let store = InboxLabelStore(file: file)
        #expect(store.hasLoadError)
        try PropertyListEncoder().encode([label]).write(to: file)
        store.retryLoading()
        #expect(!store.hasLoadError)
        #expect(store.labelsPublisher.value == [label])
    }
    
    @Test("Menu disables stale membership after a failed reload and retries protected data")
    func reload() throws {
        let store = InboxLabelStore(file: file)
        try store.save(label)
        let saved = try Data(contentsOf: file)
        let menu = InboxMenuScreenViewModel(parameters: .init(labels: store, supportsArchive: false, appSettings: .volatile()))
        try Data("invalid".utf8).write(to: file)
        store.reload()
        #expect(menu.context.viewState.labelReadError)
        #expect(throws: InboxLabelStore.Failure.unavailable) { try store.toggle(roomID: "b", labelID: label.id) }
        try saved.write(to: file)
        menu.context.send(viewAction: .appeared)
        #expect(!menu.context.viewState.labelReadError)
        #expect(menu.context.viewState.labels == [label])
    }
    
    @Test("Unreadable labels are preserved and failed changes are never published")
    func corruptFile() throws {
        let bytes = Data("invalid".utf8)
        try bytes.write(to: file)
        let store = InboxLabelStore(file: file)
        #expect(store.hasLoadError)
        #expect(throws: InboxLabelStore.Failure.unavailable) { try store.save(label) }
        #expect(store.labelsPublisher.value.isEmpty)
        #expect(try Data(contentsOf: file) == bytes)
    }
}

struct InboxLabelEditorScreenViewModelTests {
    @Test("Local names find Low Priority chats and edits retain members missing from sync")
    func partialIndex() throws {
        let store = InboxLabelStore.inMemory()
        let original = InboxLabel(name: "Friends", roomIDs: ["missing"])
        try store.save(original)
        let chat = RoomSummary.mock(id: "a", name: "Taylor", isLowPriority: true)
            .applying(LocalContactOverride(name: "Lex"), to: UserProfile(userID: "@a:example.org"))
        let provider = RoomSummaryProviderMock(.init(state: .loaded([chat, .mock(id: "b", name: "Space", isSpace: true), .mock(id: "c", name: "Left", isJoined: false)])))
        let viewModel = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, mediaProvider: MediaProviderMock(.init()), labelID: original.id))
        let context = viewModel.context
        #expect(context.viewState.matches.map(\.id) == ["a"])
        context.query = "no match"
        #expect(context.viewState.matches.isEmpty)
        context.query = "lex"
        #expect(context.viewState.matches.map(\.name) == ["Lex"])
        context.send(viewAction: .toggle("a"))
        context.draft.name = "  Close friends "
        context.draft.icon = .home
        context.draft.colour = .green
        context.send(viewAction: .save)
        #expect(store.labelsPublisher.value == [InboxLabel(id: original.id, name: "Close friends", roomIDs: ["missing", "a"], icon: .home, colour: .green)])
    }
    
    @Test("New selections are removed on explicit membership loss, but not on a missing batch")
    func eligibility() {
        let index = CurrentValueSubject<[RoomSummary], Never>([])
        let provider = RoomSummaryProviderMock(.init(state: .loaded([])))
        provider.roomListPublisher = index.asCurrentValuePublisher()
        provider.statePublisher = .init(.loaded(totalNumberOfRooms: 500))
        let store = InboxLabelStore.inMemory()
        let model = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, mediaProvider: MediaProviderMock(.init())))
        let context = model.context
        #expect(!context.viewState.loaded)
        index.send([.mock(id: "a", name: "Team")])
        #expect(context.viewState.loaded)
        context.send(viewAction: .toggle("a"))
        index.send([])
        #expect(context.draft.roomIDs == ["a"])
        index.send([.mock(id: "a", name: "Team", isJoined: false)])
        #expect(context.draft.roomIDs.isEmpty)
        context.draft.name = "Work"
        context.send(viewAction: .save)
        #expect(store.labelsPublisher.value.isEmpty)
        let empty = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: RoomSummaryProviderMock(.init(state: .loaded([]))), mediaProvider: MediaProviderMock(.init())))
        #expect(empty.context.viewState.loaded)
    }
    
    @Test("Concurrent membership changes can be reloaded before retrying a rename")
    func staleRename() throws {
        let store = InboxLabelStore.inMemory()
        let original = InboxLabel(name: "Friends", roomIDs: ["a"])
        try store.save(original)
        let provider = RoomSummaryProviderMock(.init(state: .loaded([])))
        let model = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, mediaProvider: MediaProviderMock(.init()), labelID: original.id))
        try store.toggle(roomID: "b", labelID: original.id)
        model.context.draft.name = "Family"
        model.context.send(viewAction: .save)
        let reload = try #require(model.context.alertInfo?.primaryButton.action)
        reload()
        #expect(model.context.draft.roomIDs == ["a", "b"])
        model.context.draft.name = "Family"
        model.context.send(viewAction: .save)
        #expect(store.labelsPublisher.value == [InboxLabel(id: original.id, name: "Family", roomIDs: ["a", "b"])])
    }
    
    @Test("An existing unavailable member can be removed without losing missing rooms")
    func removeUnavailable() throws {
        let store = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Reading", roomIDs: ["gone", "loading"])
        try store.save(label)
        let provider = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "gone", name: "Library", isSpace: true)])))
        let model = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, mediaProvider: MediaProviderMock(.init()), labelID: label.id))
        #expect(model.context.viewState.unavailableRooms.map(\.id) == ["gone"])
        model.context.send(viewAction: .toggle("gone"))
        model.context.send(viewAction: .save)
        #expect(store.labelsPublisher.value.first?.roomIDs == ["loading"])
    }
    
    @Test("Deletion waits for confirmation and leaves the chat index unchanged")
    func confirmDelete() throws {
        let store = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Book club", roomIDs: ["a"])
        try store.save(label)
        let provider = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "a", name: "Reading")])))
        let viewModel = InboxLabelEditorScreenViewModel(parameters: .init(store: store, staticRoomSummaryProvider: provider, mediaProvider: MediaProviderMock(.init()), labelID: label.id))
        viewModel.context.send(viewAction: .confirmDelete)
        #expect(store.labelsPublisher.value == [label])
        let confirm = try #require(viewModel.context.alertInfo?.primaryButton.action)
        confirm()
        #expect(store.labelsPublisher.value.isEmpty)
        #expect(provider.roomListPublisher.value.map(\.id) == ["a"])
    }
}
