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
import WysiwygComposer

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
        let room = JoinedRoomProxyMock(.init(id: roomID, composerDraft: draft.rustDraft(keeping: [])))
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
        let room = makeDraftRoom(id: roomID)
        let main = makeService(store: store, room: room)
        let thread = makeService(store: store, room: room, threadRootEventID: "$thread")
        try await main.persistDraft(original).value.get()
        let mainSend = main.beginSend()
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        
        try await thread.persistDraft(replacement).value.get()
        #expect(room.saveDraftThreadRootEventIDReceivedArguments?.threadRootEventID == "$thread")
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        try await main.finishSend(id: mainSend, restoring: nil).value.get()
        #expect(try await thread.loadDraft().get() == replacement)
        #expect(store.snapshotsPublisher.value.isEmpty)
        
        try await main.persistDraft(original).value.get()
        try await thread.finishSend(id: thread.beginSend(), restoring: nil).value.get()
        #expect(room.clearDraftThreadRootEventIDReceivedInvocations == [nil, "$thread"])
        #expect(try await main.loadDraft().get() == original)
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
        let clear = service.persistDraft(nil)
        #expect(!room.clearDraftThreadRootEventIDCalled)
        saveGate.open()
        
        try await save.value.get()
        try await clear.value.get()
        #expect(try await reopened.loadDraft().get() == nil)
        #expect(previews == [original.plainText, nil])
        #expect(ComposerDraftPreviewStore(sessionDirectory: directory).snapshotsPublisher.value.isEmpty)
    }
    
    enum ReadInterleaving: CaseIterable { case unchanged, cancelledCaller, write }
    
    @Test("Concurrent readers see the same SDK draft and only obsolete or cancelled reads are discarded", arguments: ReadInterleaving.allCases)
    func overlappingLoads(interleaving: ReadInterleaving) async throws {
        let gate = DraftTestGate()
        defer { gate.open() }
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let writer = makeService(store: store, room: room)
        let first = makeService(store: store, room: room)
        let second = makeService(store: store, room: room)
        #expect(try await writer.loadDraft().get() == original)
        
        let read = try #require(room.loadDraftThreadRootEventIDClosure)
        let started = PassthroughSubject<Void, Never>()
        let bothStarted = deferFulfillment(started.collect(2).map(\.count), timeout: .seconds(5)) { $0 == 2 }
        room.loadDraftThreadRootEventIDClosure = { root in
            let snapshot = await read(root)
            started.send(())
            try? await gate.wait()
            return snapshot
        }
        let a = Task { await first.loadDraft() }
        let b = Task { await second.loadDraft() }
        try await bothStarted.fulfill()
        switch interleaving {
        case .unchanged: break
        case .cancelledCaller: a.cancel()
        case .write: try await writer.persistDraft(replacement).value.get()
        }
        gate.open()
        if interleaving == .unchanged {
            #expect(try await a.value.get() == original)
        } else if interleaving == .write {
            await #expect(throws: ComposerDraftServiceError.supersededLoad) { try await a.value.get() }
        } else {
            await #expect(throws: ComposerDraftServiceError.cancelledLoad) { try await a.value.get() }
        }
        if interleaving == .write {
            await #expect(throws: ComposerDraftServiceError.supersededLoad) { try await b.value.get() }
            #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        } else {
            #expect(try await b.value.get() == original)
            #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
        }
    }
    
    enum RestorationAction: CaseIterable { case untouched, type, leave }
    
    @Test("Restoration follows two intervening writes only while the composer stays open and untouched", arguments: RestorationAction.allCases)
    func repeatedInvalidation(action: RestorationAction) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let writer = makeService(store: store, room: room)
        #expect(try await writer.loadDraft().get() == original)
        let toolbar = makeToolbar(store: store, room: room)
        let read = try #require(room.loadDraftThreadRootEventIDClosure)
        let first = DraftTestGate()
        let second = DraftTestGate()
        defer {
            first.open()
            second.open()
        }
        let started = PassthroughSubject<String, Never>()
        let firstRead = deferFulfillment(started, timeout: .seconds(5)) { $0 == original.plainText }
        let secondRead = deferFulfillment(started, timeout: .seconds(5)) { $0 == replacement.plainText }
        let initial = original.plainText
        let intermediate = replacement.plainText
        room.loadDraftThreadRootEventIDClosure = { root in
            let snapshot = await read(root)
            if case .success(let draft?) = snapshot {
                started.send(draft.plainText)
                if draft.plainText == initial { try? await first.wait() }
                if draft.plainText == intermediate { try? await second.wait() }
            }
            return snapshot
        }
        let load = Task { await toolbar.loadDraft() }
        try await firstRead.fulfill()
        try await writer.persistDraft(replacement).value.get()
        first.open()
        try await secondRead.fulfill()
        #expect(toolbar.context.plainComposerText.string.isEmpty)
        try await writer.persistDraft(.init(plainText: "Latest", htmlText: nil, draftType: .newMessage)).value.get()
        switch action {
        case .untouched: break
        case .type: toolbar.context.plainComposerText = .init(string: "Typing")
        case .leave: toolbar.stop()
        }
        second.open()
        await load.value
        let expected = switch action {
        case .untouched: "Latest"
        case .type: "Typing"
        case .leave: ""
        }
        #expect(toolbar.context.plainComposerText.string == expected)
        #expect(room.loadDraftThreadRootEventIDCallsCount == (action == .untouched ? 4 : 3))
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == "Latest")
    }
    
    @Test("A send clears only its submitted room revision even when the other window saved before submission", arguments: [true, false])
    func sendOwnership(saveBeforeSubmission: Bool) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let previous = makeService(store: store, room: room)
        let current = makeService(store: store, room: room)
        #expect(try await previous.loadDraft().get() == original)
        #expect(try await current.loadDraft().get() == original)
        if saveBeforeSubmission { try await current.persistDraft(replacement).value.get() }
        let sendID = previous.beginSend()
        if !saveBeforeSubmission { try await current.persistDraft(replacement).value.get() }
        
        await #expect(throws: ComposerDraftServiceError.conflictingRevision) { try await previous.finishSend(id: sendID, restoring: nil).value.get() }
        #expect(!room.clearDraftThreadRootEventIDCalled)
        #expect(try await current.loadDraft().get() == replacement)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        
        let currentSendID = current.beginSend()
        try await current.finishSend(id: currentSendID, restoring: nil).value.get()
        #expect(try await current.loadDraft().get() == nil)
        #expect(store.snapshotsPublisher.value.isEmpty)
    }
    
    @Test("A failed submission save cannot lend its cleanup the revision of an older stored draft")
    func failedSubmissionSave() async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let service = makeService(store: store, room: room)
        #expect(try await service.loadDraft().get() == original)
        room.saveDraftThreadRootEventIDClosure = { _, _ in .failure(.sdkError(RoomProxyMockError.generic)) }
        let save = service.persistDraft(replacement)
        let sendID = service.beginSend()
        let clear = service.finishSend(id: sendID, restoring: nil)
        await #expect(throws: ComposerDraftServiceError.failedToSaveDraft) { try await save.value.get() }
        await #expect(throws: ComposerDraftServiceError.conflictingRevision) { try await clear.value.get() }
        #expect(!room.clearDraftThreadRootEventIDCalled)
        #expect(try await service.loadDraft().get() == original)
    }
    
    @Test("Untouched room composers leave another window’s saved text alone", arguments: [nil, "Earlier"] as [String?])
    func untouchedWindow(initialText: String?) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: initialText.map {
            ComposerDraft(plainText: $0, htmlText: nil, draftType: .newMessage, attachments: [])
        })
        let a = makeToolbar(store: store, room: room)
        let b = makeToolbar(store: store, room: room)
        await a.loadDraft()
        await b.loadDraft()
        #expect(a.context.plainComposerText.string == (initialText ?? ""))
        #expect(b.context.plainComposerText.string == (initialText ?? ""))
        b.context.plainComposerText = .init(string: "Second")
        b.saveDraft()
        let reader = makeService(store: store, room: room)
        #expect(try await reader.loadDraft().get()?.plainText == "Second")
        
        a.context.send(viewAction: .composerDisappeared)
        a.stop()
        b.stop()
        #expect(try await reader.loadDraft().get()?.plainText == "Second")
        #expect(room.saveDraftThreadRootEventIDCallsCount == 1)
        #expect(!room.clearDraftThreadRootEventIDCalled)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == "Second")
    }
    
    @Test("Restoring a draft sends no typing activity until the next edit", arguments: [false, true])
    func restoreTyping(rich: Bool) async {
        let draft = ComposerDraft(plainText: "Earlier", htmlText: rich ? "<b>Earlier</b>" : nil, draftType: .newMessage, attachments: [])
        let room = makeDraftRoom(id: roomID, draft: draft)
        let toolbar = makeToolbar(store: ComposerDraftPreviewStore(), room: room)
        var starts = 0
        let subscription = toolbar.actions.sink {
            if case .contentChanged(isEmpty: false) = $0 { starts += 1 }
        }
        defer { subscription.cancel() }
        
        #expect(toolbar.context.plainComposerText.string.isEmpty)
        await toolbar.loadDraft()
        #expect(starts == 0)
        if rich {
            #expect(toolbar.state.wysiwygViewModel.attributedContent.text.string.contains("Earlier"))
            toolbar.state.wysiwygViewModel.setHtmlContent("<b>Edited</b>")
        } else {
            #expect(toolbar.context.plainComposerText.string == "Earlier")
            toolbar.context.plainComposerText = .init(string: "Edited")
        }
        #expect(starts > 0)
    }
    
    @Test("An intentional deletion clears the composer’s own saved draft")
    func deleteSavedText() async throws {
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let store = ComposerDraftPreviewStore()
        let toolbar = makeToolbar(store: store, room: room)
        await toolbar.loadDraft()
        #expect(toolbar.context.plainComposerText.string == original.plainText)
        toolbar.context.plainComposerText = .init(string: "")
        toolbar.stop()
        #expect(try await makeService(store: store, room: room).loadDraft().get() == nil)
        #expect(room.clearDraftThreadRootEventIDCallsCount == 1)
        #expect(store.snapshotsPublisher.value.isEmpty)
    }
    
    @Test("A conflicting edit keeps the newer SDK draft and reports the conflict to the editing window")
    func conflictingEdit() async throws {
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let store = ComposerDraftPreviewStore()
        let a = makeToolbar(store: store, room: room)
        let b = makeToolbar(store: store, room: room)
        await a.loadDraft()
        await b.loadDraft()
        #expect(a.context.plainComposerText.string == original.plainText)
        b.context.plainComposerText = .init(string: replacement.plainText)
        b.saveDraft()
        a.context.plainComposerText = .init(string: "Conflicting edit")
        let alert = deferFulfillment(a.context.$viewState.map { $0.bindings.alertInfo?.message }, timeout: .seconds(5)) {
            $0 == UntranslatedL10n.errorComposerDraftConflictIos
        }
        a.saveDraft()
        try await alert.fulfill()
        #expect(a.context.plainComposerText.string == "Conflicting edit")
        #expect(try await makeService(store: store, room: room).loadDraft().get() == replacement)
        #expect(room.saveDraftThreadRootEventIDCallsCount == 1)
    }
    
    @Test("Immediate Back preserves conflicting text for recovery without replacing the saved draft")
    func conflictOnBack() async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let a = makeToolbar(store: store, room: room)
        var b: ComposerToolbarViewModel? = makeToolbar(store: store, room: room)
        await a.loadDraft()
        await b?.loadDraft()
        #expect(b?.context.plainComposerText.string == original.plainText)
        a.context.plainComposerText = .init(string: replacement.plainText)
        a.stop()
        b?.context.plainComposerText = .init(string: "Unsaved text")
        b?.stop()
        b = nil
        
        let reopened = makeToolbar(store: store, room: room)
        await reopened.loadDraft()
        #expect(reopened.context.plainComposerText.string == replacement.plainText)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        let alert = try #require(reopened.context.viewState.bindings.alertInfo)
        #expect(alert.message == "Unsaved text")
        #expect(alert.primaryButton.title == L10n.actionCopyText)
        let service = makeService(store: store, room: room)
        #expect(service.pendingConflict()?.id == alert.id)
        #expect(makeService(store: store, room: room, threadRootEventID: "thread").pendingConflict() == nil)
        alert.secondaryButton?.action?()
        #expect(service.pendingConflict() == nil)
        #expect(try await service.loadDraft().get() == replacement)
    }
    
    @Test("Only deliberate retyping in a second window protects identical text after acceptance", arguments: [true, false])
    func retypeInSecondWindow(retyped: Bool) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let a = makeToolbar(store: store, room: room)
        let b = makeToolbar(store: store, room: room)
        await a.loadDraft()
        await b.loadDraft()
        #expect(a.context.plainComposerText.string == original.plainText)
        #expect(b.context.plainComposerText.string == original.plainText)
        var completion: ComposerSendCompletion?
        let subscription = a.actions.sink {
            if case .sendMessage(_, _, _, _, let callback) = $0 { completion = callback }
        }
        defer { subscription.cancel() }
        a.context.send(viewAction: .sendMessage)
        let accepted = try #require(completion)
        if retyped {
            b.context.plainComposerText = .init(string: "")
            b.context.plainComposerText = .init(string: original.plainText)
        } else {
            b.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID("$earlier"), type: .default)))
            b.process(timelineAction: .setText(plainText: "Earlier message", htmlText: nil))
            b.process(viewAction: .cancelEdit)
        }
        #expect(b.context.plainComposerText.string == original.plainText)
        b.stop()
        accepted(true)
        let expected = retyped ? original : nil
        #expect(try await makeService(store: store, room: room).loadDraft().get() == expected)
        #expect(room.saveDraftThreadRootEventIDCallsCount == (retyped ? 1 : 0))
        #expect(room.clearDraftThreadRootEventIDCalled == !retyped)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == expected?.plainText)
    }
    
    enum VoiceReplyScenario: CaseIterable { case empty, edited, newerDraft, attachment }
    
    @Test("Cancelling a recording reply clears only the owned text reply and preserves other content", arguments: VoiceReplyScenario.allCases)
    func cancelRecordingReply(scenario: VoiceReplyScenario) async throws {
        let store = ComposerDraftPreviewStore()
        let attachment = DraftAttachment.audio(audioInfo: .init(duration: nil, size: 1, mimetype: "audio/ogg"),
                                               source: .data(bytes: Data([1]), filename: "clip.ogg"))
        let reply = ComposerDraft(plainText: "", htmlText: nil, draftType: .reply(eventId: "target"), attachments: scenario == .attachment ? [attachment] : [])
        let room = makeDraftRoom(id: roomID, draft: reply)
        let timeline = try #require(room.timeline as? TimelineProxyMock)
        timeline.getLoadedReplyDetailsEventIDReturnValue = .failure(.sdkError(RoomProxyMockError.generic))
        let toolbar = makeToolbar(store: store, room: room)
        await toolbar.loadDraft()
        #expect(toolbar.state.composerMode.replyEventID == "target")
        if scenario == .edited { toolbar.context.plainComposerText = .init(string: "Keep this") }
        let recording = ComposerMode.recordVoiceMessage(state: AudioRecorderState())
        toolbar.process(timelineAction: .setMode(mode: recording))
        #expect(toolbar.state.voiceMessageReply?.eventID == "target")
        if scenario == .newerDraft {
            let writer = makeService(store: store, room: room)
            _ = try await writer.loadDraft().get()
            try await writer.persistDraft(replacement).value.get()
        }
        toolbar.context.send(viewAction: .cancelReply)
        #expect(toolbar.state.voiceMessageReply == nil)
        #expect(toolbar.state.composerMode == recording)
        toolbar.stop()
        let reopened = makeToolbar(store: store, room: room)
        await reopened.loadDraft()
        let raw = try await room.loadDraft(threadRootEventID: nil).get()
        #expect(reopened.state.composerMode == .default)
        if scenario == .attachment {
            guard case .audio(_, .data(let bytes, let filename)) = raw?.attachments.first else {
                Issue.record("Missing voice attachment")
                return
            }
            #expect(bytes == Data([1]))
            #expect(filename == "clip.ogg")
            #expect(!room.clearDraftThreadRootEventIDCalled)
            #expect(store.snapshotsPublisher.value.isEmpty)
            return
        }
        let expected: String? = switch scenario {
        case .newerDraft: replacement.plainText
        case .edited: "Keep this"
        case .empty, .attachment: nil
        }
        #expect(raw?.plainText == expected)
        #expect(reopened.context.plainComposerText.string == (expected ?? ""))
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == expected)
        #expect(room.clearDraftThreadRootEventIDCalled == (scenario == .empty))
    }
    
    enum SendOrder: CaseIterable { case earlierSave, laterSave, conflictBeforeBack }
    
    @Test("Acceptance after Back preserves the second window’s draft and drops recovery for sent text", arguments: SendOrder.allCases)
    func roomWindows(order: SendOrder) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID, draft: original.rustDraft(keeping: []))
        let session = UserSessionMock(.init(composerDraftPreviews: store))
        let timeline = TimelineControllerMock(.init(roomProxy: room))
        var a: RoomScreenCoordinator? = makeWindow(session: session, room: room, timeline: timeline)
        let b = makeWindow(session: session, room: room, timeline: TimelineControllerMock(.init(roomProxy: room)))
        let context = try #require(a?.composerContext)
        let restoredA = deferFulfillment(context.$viewState.map(\.bindings.plainComposerText.string), timeout: .seconds(5)) { $0 == original.plainText }
        let restoredB = deferFulfillment(b.composerContext.$viewState.map(\.bindings.plainComposerText.string), timeout: .seconds(5)) { $0 == original.plainText }
        a?.start()
        b.start()
        try await restoredA.fulfill()
        try await restoredB.fulfill()
        
        let gate = DraftTestGate()
        defer { gate.open() }
        let sending = PassthroughSubject<String, Never>()
        let submitted = order == .conflictBeforeBack ? "Send only this" : original.plainText
        let started = deferFulfillment(sending, timeout: .seconds(5)) { $0 == submitted }
        timeline.sendMessageHtmlInReplyToEventIDIntentionalMentionsClosure = { text, _, _, _ in
            sending.send(text)
            guard await (try? gate.wait()) != nil else { return .failure(.sdkError(RoomProxyMockError.generic)) }
            return .success(())
        }
        func saveSecondWindow() async throws {
            b.shareText(replacement.plainText)
            b.stop()
            #expect(try await makeService(store: store, room: room).loadDraft().get() == replacement)
        }
        if order != .laterSave { try await saveSecondWindow() }
        if order == .conflictBeforeBack { a?.shareText(submitted) }
        let conflict = order == .conflictBeforeBack ? deferFulfillment(context.$viewState.map { $0.bindings.alertInfo?.message }, timeout: .seconds(5)) {
            $0 == UntranslatedL10n.errorComposerDraftConflictIos
        } : nil
        let clearedLocally = deferFulfillment(context.$viewState.map(\.bindings.plainComposerText.string), timeout: .seconds(5)) { $0.isEmpty }
        context.send(viewAction: .sendMessage)
        try await started.fulfill()
        try await conflict?.fulfill()
        a?.stop()
        weak var retired = a
        a = nil
        #expect(retired == nil)
        if order == .laterSave { try await saveSecondWindow() }
        gate.open()
        try await clearedLocally.fulfill()
        let reopened = makeService(store: store, room: room)
        #expect(try await reopened.loadDraft().get() == replacement)
        #expect(reopened.pendingConflict() == nil)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == replacement.plainText)
        #expect(!room.clearDraftThreadRootEventIDCalled)
    }
    
    @Test("Deleting and retyping the submitted text creates a new draft revision", arguments: [false, true])
    func retypeDuringSend(rich: Bool) async throws {
        let store = ComposerDraftPreviewStore()
        let room = makeDraftRoom(id: roomID)
        let toolbar = makeToolbar(store: store, room: room)
        await toolbar.loadDraft()
        toolbar.context.composerFormattingEnabled = rich
        func type(_ text: String) {
            if rich {
                toolbar.state.wysiwygViewModel.setHtmlContent(text)
            } else {
                toolbar.context.plainComposerText = .init(string: text)
            }
        }
        type(original.plainText)
        var completion: ComposerSendCompletion?
        let subscription = toolbar.actions.sink {
            if case .sendMessage(_, _, _, _, let callback) = $0 { completion = callback }
        }
        defer { subscription.cancel() }
        toolbar.context.send(viewAction: .sendMessage)
        let accepted = try #require(completion)
        let reader = makeService(store: store, room: room)
        #expect(try await reader.loadDraft().get()?.plainText == original.plainText)
        type("")
        type(original.plainText)
        accepted(true)
        accepted(true)
        toolbar.stop()
        #expect(try await reader.loadDraft().get()?.plainText == original.plainText)
        #expect(room.saveDraftThreadRootEventIDCallsCount == 2)
        #expect(!room.clearDraftThreadRootEventIDCalled)
        #expect(store.snapshotsPublisher.value[roomID]?.plainText == original.plainText)
    }
    
    @Test("Attachment caption edits retain SDK attachment bytes and stay out of the relaunched index", arguments: ["Edited caption", ""])
    func editAttachmentCaption(caption: String) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ComposerDraftPreviewStore(sessionDirectory: directory)
        let bytes = Data([0, 1, 2, 3])
        let attachment = DraftAttachment.audio(audioInfo: .init(duration: nil, size: 4, mimetype: "audio/ogg"),
                                               source: .data(bytes: bytes, filename: "clip.ogg"))
        let room = makeDraftRoom(id: roomID, draft: .init(plainText: "Caption", htmlText: nil, draftType: .newMessage, attachments: [attachment]))
        let toolbar = makeToolbar(store: store, room: room)
        await toolbar.loadDraft()
        #expect(toolbar.context.plainComposerText.string == "Caption")
        #expect(store.snapshotsPublisher.value.isEmpty)
        var previews = [ComposerDraftPreview?]()
        let subscription = store.snapshotsPublisher.sink { previews.append($0[roomID]) }
        defer { subscription.cancel() }
        toolbar.context.send(viewAction: .sendMessage)
        #expect(toolbar.context.viewState.bindings.alertInfo?.message == UntranslatedL10n.errorComposerAttachmentDraftIos)
        toolbar.context.plainComposerText = .init(string: caption)
        toolbar.stop()
        #expect(try await makeService(store: store, room: room).loadDraft().get()?.hasAttachments == true)
        #expect(previews == [nil])
        
        let raw = try #require(try await room.loadDraft(threadRootEventID: nil).get())
        #expect(raw.plainText == caption)
        #expect(raw.attachments.count == 1)
        guard case .audio(let info, .data(let storedBytes, let filename)) = raw.attachments.first else {
            Issue.record("Missing SDK audio attachment")
            return
        }
        #expect(info.mimetype == "audio/ogg")
        #expect(storedBytes == bytes)
        #expect(filename == "clip.ogg")
        let relaunched = ComposerDraftPreviewStore(sessionDirectory: directory)
        #expect(relaunched.snapshotsPublisher.value.isEmpty)
        let reopened = makeToolbar(store: relaunched, room: room)
        await reopened.loadDraft()
        #expect(reopened.context.plainComposerText.string == caption)
        #expect(relaunched.snapshotsPublisher.value.isEmpty)
    }
    
    private func makeToolbar(store: ComposerDraftPreviewStore, room: JoinedRoomProxyMock) -> ComposerToolbarViewModel {
        ComposerToolbarViewModel(roomProxy: room, wysiwygViewModel: WysiwygComposerViewModel(),
                                 completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                 mediaProvider: MediaProviderMock(.init()), mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                 userSettings: .mock(), analyticsService: AnalyticsServiceMock(.init()),
                                 composerDraftService: makeService(store: store, room: room))
    }
    
    private func makeWindow(session: UserSessionMock, room: JoinedRoomProxyMock, timeline: TimelineControllerMock) -> RoomScreenCoordinator {
        RoomScreenCoordinator(parameters: .init(userSession: session, roomProxy: room, timelineController: timeline,
                                                mediaPlayerProvider: MediaPlayerProviderMock(), emojiProvider: EmojiProvider(userSettings: session.userSettings),
                                                linkMetadataProvider: LinkMetadataProvider(), completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                appMediator: AppMediatorMock(.init()), analytics: AnalyticsServiceMock(.init()),
                                                composerDraftService: makeService(store: session.composerDraftPreviews, room: room), timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                userIndicatorController: UserIndicatorControllerMock()))
    }
    
    private func makeService(store: ComposerDraftPreviewStore, room: JoinedRoomProxyMock, threadRootEventID: String? = nil) -> ComposerDraftService {
        let factory = RoomTimelineItemFactory(userID: room.ownUserID,
                                              attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()),
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: room.ownUserID))
        return ComposerDraftService(roomProxy: room, timelineItemFactory: factory, threadRootEventID: threadRootEventID, previewStore: store)
    }
    
    private func makeDraftRoom(id: String, draft: ComposerDraft? = nil) -> JoinedRoomProxyMock {
        let storage = DraftTestStorage(draft: draft)
        let room = JoinedRoomProxyMock(.init(id: id))
        room.loadDraftThreadRootEventIDClosure = { root in await .success(storage.load(root: root)) }
        room.saveDraftThreadRootEventIDClosure = { draft, root in await .success(storage.save(draft, root: root)) }
        room.clearDraftThreadRootEventIDClosure = { root in await .success(storage.save(nil, root: root)) }
        return room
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

private actor DraftTestStorage {
    private var drafts: [String?: ComposerDraft] = [:]
    
    init(draft: ComposerDraft?) {
        drafts[nil] = draft
    }
    
    func load(root: String?) -> ComposerDraft? { drafts[root] }
    func save(_ draft: ComposerDraft?, root: String?) { drafts[root] = draft }
}
