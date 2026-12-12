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
    
    @Test("Moving a label preserves concurrent edits, appearance and membership across relaunch")
    func reorder() throws {
        let store = InboxLabelStore(file: file)
        let other = InboxLabel(name: "Trips", roomIDs: ["a", "missing"], icon: .pin, colour: .purple)
        try store.save(label)
        try store.save(other)
        let order = [label.id, other.id]
        #expect(store.labelsPublisher.value == [label, other])
        var updated = label
        updated.name = "Friends"
        updated.roomIDs.insert("b")
        try store.save(updated, replacing: label)
        try store.move(from: IndexSet(integer: 0), to: 2, in: order)
        #expect(InboxLabelStore(file: file).labelsPublisher.value == [other, updated])
        #expect(throws: InboxLabelStore.Failure.stale) { try store.move(from: IndexSet(integer: 0), to: 2, in: order) }
        #expect(store.labelsPublisher.value == [other, updated])
    }
    
    @Test("Invalid offsets and a newer file cannot be overwritten by a drag")
    func invalidMove() throws {
        let store = InboxLabelStore(file: file)
        let other = InboxLabel(name: "Trips", roomIDs: ["b"])
        try store.save(label)
        try store.save(other)
        let order = [label.id, other.id]
        #expect(store.labelsPublisher.value == [label, other])
        for (index, destination) in [(2, 0), (0, -1), (0, 3)] {
            #expect(throws: InboxLabelStore.Failure.stale) { try store.move(from: IndexSet(integer: index), to: destination, in: order) }
        }
        try InboxLabelStore(file: file).delete(other)
        #expect(throws: InboxLabelStore.Failure.stale) { try store.move(from: IndexSet(integer: 0), to: 2, in: order) }
        #expect(store.labelsPublisher.value == [label, other])
        #expect(InboxLabelStore(file: file).labelsPublisher.value == [label])
    }
    
    @Test("A missing directory prevents publishing unsaved labels")
    func missingDirectory() {
        let store = InboxLabelStore(file: file.appending(path: "labels.plist"))
        #expect(store.labelsPublisher.value.isEmpty)
        #expect(throws: (any Error).self) { try store.save(label) }
        #expect(store.labelsPublisher.value.isEmpty)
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
        menu.context.send(viewAction: .confirmDeleteLabel(label.id))
        #expect(menu.context.alertInfo == nil)
        #expect(throws: InboxLabelStore.Failure.unavailable) { try store.move(from: IndexSet(integer: 0), to: 1, in: [label.id]) }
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

struct InboxMenuScreenViewModelTests {
    private let store = InboxLabelStore.inMemory()
    private let first = InboxLabel(name: "Friends", roomIDs: ["a"])
    private let second = InboxLabel(name: "Work", roomIDs: ["b"])
    private let viewModel: InboxMenuScreenViewModel
    
    init() throws {
        try store.save(first)
        try store.save(second)
        viewModel = InboxMenuScreenViewModel(parameters: .init(labels: store, supportsArchive: false, appSettings: .volatile()))
    }
    
    @Test("A change to the list during a drag cancels reordering without moving another label")
    func interruptedDrag() throws {
        let context = viewModel.context
        #expect(context.viewState.labels == [first, second])
        context.send(viewAction: .setReordering(true))
        context.send(viewAction: .moveLabels(IndexSet(integer: 1), to: 0, in: [first.id, second.id]))
        #expect(context.viewState.labels == [second, first])
        #expect(context.viewState.isReordering)
        let third = InboxLabel(name: "Reading", roomIDs: [])
        try store.save(third)
        #expect(!context.viewState.isReordering)
        context.send(viewAction: .moveLabels(IndexSet(integer: 1), to: 0, in: [second.id, first.id]))
        #expect(store.labelsPublisher.value == [second, first, third])
    }
    
    @Test("Duplicate labels have distinct names in both menus and the deletion confirmation", arguments: [true, false])
    func sameName(removeFirst: Bool) throws {
        let context = viewModel.context
        #expect(InboxFolder.label(first.id).title(in: context.viewState.labels) == first.name)
        let other = InboxLabel(name: first.name, roomIDs: ["c"], icon: .folder, colour: .red)
        try store.save(other)
        let labels = context.viewState.labels
        let firstName = UntranslatedL10n.screenLabelDuplicateIndexIos(first.name, 1, 2)
        let otherName = UntranslatedL10n.screenLabelDuplicateIndexIos(first.name, 2, 2)
        #expect(InboxFolder.label(first.id).title(in: labels) == firstName)
        #expect(InboxFolder.label(other.id).title(in: labels) == otherName)
        #expect(first.displayName(in: labels) == firstName)
        #expect(other.displayName(in: labels) == otherName)
        #expect(context.alertInfo == nil)
        context.send(viewAction: .confirmDeleteLabel(removeFirst ? first.id : other.id))
        let alert = try #require(context.alertInfo)
        #expect(alert.title == UntranslatedL10n.screenLabelDeleteTitleIos(removeFirst ? firstName : otherName))
        let confirm = try #require(alert.primaryButton.action)
        confirm()
        #expect(context.viewState.labels == (removeFirst ? [second, other] : [first, second]))
        #expect((removeFirst ? other : first).displayName(in: context.viewState.labels) == first.name)
    }
    
    @Test("Menu only deletes the confirmed label and retains changes to other labels")
    func confirmDelete() throws {
        let context = viewModel.context
        #expect(context.alertInfo == nil)
        context.send(viewAction: .confirmDeleteLabel(first.id))
        let alert = try #require(context.alertInfo)
        #expect(alert.message == UntranslatedL10n.screenLabelDeleteMessageIos)
        #expect(store.labelsPublisher.value == [first, second])
        try store.toggle(roomID: "a", labelID: second.id)
        let confirm = try #require(alert.primaryButton.action)
        confirm()
        var updated = second
        updated.roomIDs.insert("a")
        #expect(context.viewState.labels == [updated])
    }
    
    @Test("Changes to the label under confirmation prevent deletion and report an error")
    func staleDelete() async throws {
        let context = viewModel.context
        context.send(viewAction: .confirmDeleteLabel(first.id))
        let confirm = try #require(context.alertInfo?.primaryButton.action)
        context.alertInfo = nil
        try store.toggle(roomID: "b", labelID: first.id)
        let updated = store.labelsPublisher.value
        #expect(updated != [first, second])
        let failed = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        confirm()
        try await failed.fulfill()
        #expect(context.alertInfo?.message == UntranslatedL10n.screenLabelErrorChangeIos)
        #expect(store.labelsPublisher.value == updated)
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
