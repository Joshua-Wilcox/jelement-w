//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ComposerDraftServiceTests {
    private let roomID = "!drafts:example.org"
    private let original = ComposerDraftProxy(plainText: "First draft", htmlText: nil, draftType: .newMessage)
    private let replacement = ComposerDraftProxy(plainText: "New draft", htmlText: nil, draftType: .newMessage)
    
    @Test("A successful save persists a normalized preview and a clear removes it across relaunch")
    func relaunch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ComposerDraftPreviewStore(sessionDirectory: directory)
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let service = makeService(store: store, room: room)
        let draft = ComposerDraftProxy(plainText: "  See\r\nyou\tsoon  ", htmlText: nil, draftType: .newMessage)
        
        #expect(store.snapshotsPublisher.value.isEmpty)
        try await service.persistDraft(draft).value.get()
        let preview = ComposerDraftPreview(plainText: "See you soon", kind: .message)
        #expect(store.snapshotsPublisher.value == [roomID: preview])
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value == [roomID: preview])
        
        try await service.persistDraft(nil).value.get()
        #expect(store.snapshotsPublisher.value.isEmpty)
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value.isEmpty)
    }
    
    @Test("A failed save, clear or load keeps the last confirmed preview across relaunch")
    func failedOperations() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ComposerDraftPreviewStore(sessionDirectory: directory)
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let service = makeService(store: store, room: room)
        try await service.persistDraft(original).value.get()
        let confirmed = store.snapshotsPublisher.value
        #expect(confirmed[roomID]?.plainText == original.plainText)
        
        room.saveDraftThreadRootEventIDReturnValue = .failure(.sdkError(RoomProxyMockError.generic))
        room.clearDraftThreadRootEventIDReturnValue = .failure(.sdkError(RoomProxyMockError.generic))
        room.loadDraftThreadRootEventIDReturnValue = .failure(.sdkError(RoomProxyMockError.generic))
        
        await #expect(throws: ComposerDraftServiceError.failedToSaveDraft) { try await service.persistDraft(replacement).value.get() }
        await #expect(throws: ComposerDraftServiceError.failedToClearDraft) { try await service.persistDraft(nil).value.get() }
        await #expect(throws: ComposerDraftServiceError.failedToLoadDraft) { try await service.loadDraft().get() }
        #expect(store.snapshotsPublisher.value == confirmed)
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value == confirmed)
    }
    
    @Test("A legacy rich reply is indexed on open without storing its HTML or reply target")
    func legacyLoad() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = ComposerDraftProxy(plainText: "__See you__\nsoon",
                                       htmlText: "<strong>See you</strong>\nsoon",
                                       draftType: .reply(eventID: "$target"))
        let room = JoinedRoomProxyMock(.init(id: roomID, composerDraft: draft.toRust))
        let store = ComposerDraftPreviewStore(sessionDirectory: directory)
        let service = makeService(store: store, room: room)
        
        #expect(store.snapshotsPublisher.value.isEmpty)
        #expect(!room.loadDraftThreadRootEventIDCalled)
        #expect(try await service.loadDraft().get() == draft)
        #expect(store.snapshotsPublisher.value[roomID] == .init(plainText: "See you soon", kind: .reply))
        
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let persisted = try String(contentsOf: file, encoding: .utf8)
        #expect(!persisted.contains("<strong>"))
        #expect(!persisted.contains("$target"))
    }
    
    @Test("Long previews truncate at a grapheme boundary and keep mention display text")
    func longPreview() async throws {
        let store = ComposerDraftPreviewStore()
        let service = makeService(store: store, room: JoinedRoomProxyMock(.init(id: roomID)))
        let emoji = "👨‍👩‍👧‍👦"
        let draft = ComposerDraftProxy(plainText: "[Jamie](https://matrix.to/#/@jamie:example.org) " + String(repeating: emoji, count: 160),
                                       htmlText: nil,
                                       draftType: .newMessage)
        
        #expect(store.snapshotsPublisher.value.isEmpty)
        try await service.persistDraft(draft).value.get()
        let preview = try #require(store.snapshotsPublisher.value[roomID]?.plainText)
        #expect(preview == "Jamie " + String(repeating: emoji, count: 153) + "…")
        #expect(preview.count == 160)
    }
    
    @Test("Edits, empty replies and attachment drafts leave no message preview")
    func unsupportedDrafts() async throws {
        let store = ComposerDraftPreviewStore()
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let service = makeService(store: store, room: room)
        try await service.persistDraft(original).value.get()
        #expect(store.snapshotsPublisher.value[roomID] != nil)
        
        let edit = ComposerDraftProxy(plainText: "Private edit", htmlText: nil, draftType: .edit(eventID: "$edit"))
        try await service.persistDraft(edit).value.get()
        #expect(store.snapshotsPublisher.value.isEmpty)
        #expect(room.saveDraftThreadRootEventIDReceivedArguments?.draft.plainText == edit.plainText)
        
        let emptyReply = ComposerDraftProxy(plainText: "\n\t", htmlText: "<p></p>", draftType: .reply(eventID: "$quoted"))
        try await service.persistDraft(emptyReply).value.get()
        #expect(store.snapshotsPublisher.value.isEmpty)
        
        let attachment = DraftAttachment.audio(audioInfo: .init(duration: nil, size: 4, mimetype: "audio/ogg"),
                                               source: .data(bytes: Data([1, 2, 3, 4]), filename: "draft.ogg"))
        room.loadDraftThreadRootEventIDReturnValue = .success(.init(plainText: "Attachment caption",
                                                                    htmlText: nil,
                                                                    draftType: .newMessage,
                                                                    attachments: [attachment]))
        #expect(try await service.loadDraft().get()?.plainText == "Attachment caption")
        #expect(store.snapshotsPublisher.value.isEmpty)
    }
    
    @Test("A thread save and clear use the thread root and leave the parent preview alone")
    func threadDraft() async throws {
        let store = ComposerDraftPreviewStore()
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let main = makeService(store: store, room: room)
        let thread = makeService(store: store, room: room, threadRootEventID: "$thread")
        try await main.persistDraft(original).value.get()
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        
        try await thread.persistDraft(replacement).value.get()
        #expect(room.saveDraftThreadRootEventIDReceivedArguments?.threadRootEventID == "$thread")
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        
        try await thread.persistDraft(nil).value.get()
        #expect(room.clearDraftThreadRootEventIDReceivedInvocations == ["$thread"])
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
    }
    
    @Test("Account stores isolate the same room ID and logout invalidates only the retired store")
    func accountIsolation() async throws {
        let aliceDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: aliceDirectory) }
        let bobDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: bobDirectory) }
        let aliceStore = ComposerDraftPreviewStore(sessionDirectory: aliceDirectory)
        let bobStore = ComposerDraftPreviewStore(sessionDirectory: bobDirectory)
        let alice = makeService(store: aliceStore, room: JoinedRoomProxyMock(.init(id: roomID)))
        let bob = makeService(store: bobStore, room: JoinedRoomProxyMock(.init(id: roomID)))
        
        try await alice.persistDraft(original).value.get()
        try await bob.persistDraft(replacement).value.get()
        #expect(aliceStore.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        #expect(bobStore.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        
        aliceStore.invalidate()
        await #expect(throws: ComposerDraftServiceError.inactiveSession) { try await alice.persistDraft(original).value.get() }
        #expect(aliceStore.snapshotsPublisher.value.isEmpty)
        #expect(ComposerDraftPreviewStore(sessionDirectory: aliceDirectory).snapshotsPublisher.value.isEmpty)
        #expect(ComposerDraftPreviewStore(sessionDirectory: bobDirectory).snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
    }
    
    @Test("A queued clear waits for the older SDK save and suppresses its intermediate preview")
    func clearDuringSave() async throws {
        let saveGate = DraftTestGate()
        defer { saveGate.open() }
        let saveStarted = PassthroughSubject<Void, Never>()
        let deferredSaveStarted = deferFulfillment(saveStarted, timeout: .seconds(5)) { _ in true }
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ComposerDraftPreviewStore(sessionDirectory: directory)
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let service = makeService(store: store, room: room)
        let reopened = makeService(store: store, room: room)
        try await service.persistDraft(original).value.get()
        
        var previews = [String?]()
        let subscription = store.snapshotsPublisher.sink { previews.append($0[roomID]?.plainText) }
        defer { subscription.cancel() }
        room.saveDraftThreadRootEventIDClosure = { [weak room] draft, _ in
            saveStarted.send(())
            guard await (try? saveGate.wait()) != nil else { return .failure(.sdkError(RoomProxyMockError.generic)) }
            room?.loadDraftThreadRootEventIDReturnValue = .success(draft)
            return .success(())
        }
        room.clearDraftThreadRootEventIDClosure = { [weak room] _ in
            room?.loadDraftThreadRootEventIDReturnValue = .success(nil)
            return .success(())
        }
        
        let save = service.persistDraft(replacement)
        try await deferredSaveStarted.fulfill()
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value.isEmpty)
        let clear = reopened.persistDraft(nil)
        #expect(!room.clearDraftThreadRootEventIDCalled)
        saveGate.open()
        
        try await save.value.get()
        try await clear.value.get()
        #expect(try await reopened.loadDraft().get() == nil)
        #expect(previews == [original.plainText, nil])
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value.isEmpty)
    }
    
    @Test("The latest SDK load wins when an earlier cancelled read still returns a draft")
    func overlappingLoads() async throws {
        let loadGate = DraftTestGate()
        defer { loadGate.open() }
        let loadStarted = PassthroughSubject<Void, Never>()
        let deferredLoadStarted = deferFulfillment(loadStarted, timeout: .seconds(5)) { _ in true }
        let store = ComposerDraftPreviewStore()
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let service = makeService(store: store, room: room)
        let oldDraft = original.toRust
        let newDraft = replacement.toRust
        room.loadDraftThreadRootEventIDClosure = { [weak room] _ in
            guard room?.loadDraftThreadRootEventIDCallsCount == 1 else { return .success(newDraft) }
            loadStarted.send(())
            _ = try? await loadGate.wait()
            #expect(Task.isCancelled)
            return .success(oldDraft)
        }
        
        let olderLoad = Task { await service.loadDraft() }
        try await deferredLoadStarted.fulfill()
        #expect(store.snapshotsPublisher.value.isEmpty)
        
        #expect(try await service.loadDraft().get() == replacement)
        loadGate.open()
        await #expect(throws: ComposerDraftServiceError.cancelledLoad) { try await olderLoad.value.get() }
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
    }
    
    @Test("A send that completes after a new composer writes cannot clear the new draft")
    func sendOwnership() async throws {
        let store = ComposerDraftPreviewStore()
        let room = JoinedRoomProxyMock(.init(id: roomID))
        let previous = makeService(store: store, room: room)
        let current = makeService(store: store, room: room)
        try await previous.persistDraft(original).value.get()
        let sendID = previous.beginSend()
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        
        let save = current.persistDraft(replacement)
        #expect(!previous.finishSend(id: sendID))
        try await save.value.get()
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        
        let currentSendID = current.beginSend()
        #expect(current.finishSend(id: currentSendID))
        try await current.persistDraft(nil).value.get()
        #expect(store.snapshotsPublisher.value.isEmpty)
    }
    
    private func makeService(store: ComposerDraftPreviewStore, room: JoinedRoomProxyMock, threadRootEventID: String? = nil) -> ComposerDraftService {
        let factory = RoomTimelineItemFactory(userID: room.ownUserID,
                                              attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()),
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: room.ownUserID))
        return ComposerDraftService(roomProxy: room, timelineItemFactory: factory, threadRootEventID: threadRootEventID, previewStore: store)
    }
    
    private func temporaryDirectory() throws -> URL {
        let directory = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

struct DraftTestGate {
    private let continuation: AsyncStream<Void>.Continuation
    private let waitTask: Task<Void, Error>
    
    init() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        self.continuation = continuation
        let deferred = deferFulfillment(stream, timeout: .seconds(5)) { _ in true }
        waitTask = Task { try await deferred.fulfill() }
    }
    
    func wait() async throws {
        try await waitTask.value
    }
    
    func open() {
        continuation.yield(())
        continuation.finish()
    }
}
