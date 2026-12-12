// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import Foundation
import Testing

struct InboxSelectionTests {
    @Test("A pin and a row join an existing label without toggling or replacing members")
    func labelMembership() throws {
        let labels = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Weekend", roomIDs: ["other", "pin"])
        try labels.save(label)
        let model = makeViewModel(labels: labels)
        #expect(model.state.sections.pinned.map(\.id) == ["pin"])
        #expect(model.state.selection == nil)
        select(["pin", "chat", "chat", "chat", "left", "space"], in: model)
        #expect(model.state.selection?.ids == ["pin", "chat"])
        model.processSelection(.addToLabel(label.id))
        #expect(labels.labelsPublisher.value.first?.roomIDs == ["other", "pin", "chat"])
        #expect(model.state.selection == nil)
    }
    
    @Test("A removed label leaves selected chats intact")
    func removedLabel() throws {
        let labels = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Weekend", roomIDs: [])
        try labels.save(label)
        let model = makeViewModel(labels: labels)
        select(["pin"], in: model)
        #expect(model.state.bindings.alertInfo == nil)
        try labels.delete(label)
        model.processSelection(.addToLabel(label.id))
        #expect(model.state.selection?.ids == ["pin"])
        #expect(model.state.bindings.alertInfo != nil)
        #expect(labels.labelsPublisher.value.isEmpty)
    }
    
    @Test("A rate limit stops serial writes, leaving failed and unattempted rooms selected")
    func rateLimit() async throws {
        var calls: [String] = []
        let archive = BeeperInboxServiceMock(.init { _, id in
            calls.append(id)
            return id == "chat" ? .failure(.rateLimited(until: .distantFuture)) : .success(())
        })
        let model = makeViewModel(archive: archive)
        select(["pin", "chat", "other"], in: model)
        model.processSelection(.apply(.archive))
        let prompt = try #require(model.state.bindings.alertInfo)
        #expect(calls.isEmpty)
        model.context.alertInfo = nil
        let stopped = deferFulfillment(model.context.$viewState) { $0.bindings.alertInfo != nil && $0.selection?.progress == nil }
        prompt.primaryButton.action?()
        prompt.primaryButton.action?()
        model.processSelection(.apply(.archive))
        model.context.send(viewAction: .markRoomAsUnread(roomIdentifier: "chat"))
        #expect(model.state.selection?.progress?.total == 3)
        try await stopped.fulfill()
        #expect(calls == ["pin", "chat"])
        #expect(model.state.selection?.ids == ["chat", "other"])
        #expect(model.state.pendingRoomActions.isEmpty)
        #expect(model.state.bindings.alertInfo?.message == UntranslatedL10n.screenRoomlistArchiveRateLimitIos)
    }
    
    @Test("Restoring a selected archived chat completes and exits selection")
    func restore() async throws {
        var restored: [String] = []
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["chat"])) { action, id in
            if case .restore = action { restored.append(id) }
            return .success(())
        })
        let model = makeViewModel(archive: archive)
        model.context.send(viewAction: .showInbox(.folder(.archive)))
        select(["chat"], in: model)
        #expect(model.state.targets(for: .restore) == ["chat"])
        #expect(model.state.targets(for: .archive).isEmpty)
        let done = deferFulfillment(model.context.$viewState) { $0.selection == nil }
        model.processSelection(.apply(.restore))
        try await done.fulfill()
        #expect(restored == ["chat"])
    }
    
    @Test("A cancelled confirmation cannot start writes in a later selection")
    func cancelConfirmation() throws {
        let model = makeViewModel(archive: BeeperInboxServiceMock(.init()))
        select(["chat", "pin"], in: model)
        model.processSelection(.apply(.archive))
        let prompt = try #require(model.state.bindings.alertInfo)
        model.processSelection(.cancel)
        #expect(model.state.selection == nil)
        select(["chat", "pin"], in: model)
        prompt.primaryButton.action?()
        #expect(model.state.selection?.progress == nil)
    }
    
    @Test("A changed placement invalidates confirmation and drops the hidden pin")
    func staleConfirmation() throws {
        var calls = 0
        let archive = BeeperInboxServiceMock(.init { _, _ in
            calls += 1
            return .success(())
        })
        let model = makeViewModel(archive: archive)
        select(["pin", "chat"], in: model)
        model.processSelection(.apply(.archive))
        let prompt = try #require(model.state.bindings.alertInfo)
        #expect(model.state.selection?.ids == ["pin", "chat"])
        archive.snapshots.send(.init(archivedRoomIDs: ["pin"]))
        prompt.primaryButton.action?()
        #expect(model.state.selection?.ids == ["chat"])
        #expect(model.state.selection?.progress == nil)
        #expect(calls == 0)
    }
    
    @Test("Catching up and pending actions suspend writes while incomplete evidence remains retryable")
    func incompletePlacement() {
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(isCatchingUp: true)))
        let model = makeViewModel(archive: archive)
        select(["pin"], in: model)
        #expect(!model.state.canUpdate("pin"))
        model.processSelection(.apply(.archive))
        #expect(model.state.selection?.progress == nil)
        archive.snapshots.send(.init(incompleteRoomIDs: ["pin"]))
        #expect(model.state.canUpdate("pin"))
        archive.snapshots.send(.init(busyRoomIDs: ["pin"]))
        #expect(!model.state.canUpdate("pin"))
        archive.snapshots.send(.init())
        #expect(model.state.canUpdate("pin"))
        model.state.pendingTagRoomIDs.insert("pin")
        #expect(!model.state.canUpdate("pin"))
    }
    
    @Test("Mark as read honours receipt privacy and retains a failed chat", arguments: [true, false])
    func receiptFailure(_ sharePresence: Bool) async throws {
        let room = JoinedRoomProxyMock(.init(id: "chat"))
        room.markAsReadReceiptTypeReturnValue = .failure(.eventNotFound)
        let model = makeViewModel(room: room)
        model.userSession.userSettings.account.sharePresence = sharePresence
        select(["chat"], in: model)
        #expect(model.state.targets(for: .read) == ["chat"])
        let failed = deferFulfillment(model.context.$viewState) { $0.bindings.alertInfo != nil }
        model.processSelection(.apply(.read))
        try await failed.fulfill()
        #expect(room.flagAsUnreadReceivedInvocations == [false])
        #expect(room.markAsReadReceiptTypeReceivedInvocations == [sharePresence ? .read : .readPrivate])
        #expect(model.state.selection?.ids == ["chat"])
    }
    
    @Test("A chat removed from the label while its manual mark clears sends no receipt", arguments: [true, false])
    func lostSelection(_ sharePresence: Bool) async throws {
        let store = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Work", roomIDs: ["chat", "pin"])
        try store.save(label)
        let room = JoinedRoomProxyMock(.init(id: "chat"))
        let model = makeViewModel(labels: store, room: room)
        model.userSession.userSettings.account.sharePresence = sharePresence
        model.context.send(viewAction: .showInbox(.folder(.label(label.id))))
        select(["chat"], in: model)
        room.flagAsUnreadClosure = { _ in
            try? store.toggle(roomID: "chat", labelID: label.id)
            return .success(())
        }
        let stopped = deferFulfillment(model.context.$viewState) { $0.bindings.alertInfo != nil }
        model.processSelection(.apply(.read))
        try await stopped.fulfill()
        #expect(model.state.selection?.ids.isEmpty == true)
        #expect(room.markAsReadReceiptTypeCallsCount == 0)
        #expect(model.state.bindings.alertInfo?.message == UntranslatedL10n.screenRoomlistFlagClearedOnlyIos)
    }
    
    @Test("A manual unread mark alone clears without a public receipt")
    func manualOnly() async throws {
        let room = JoinedRoomProxyMock(.init(id: "chat"))
        let model = makeViewModel(room: room, unreadCount: 0)
        model.userSession.userSettings.account.sharePresence = true
        select(["chat"], in: model)
        let finished = deferFulfillment(model.context.$viewState) { $0.selection == nil }
        model.processSelection(.apply(.read))
        try await finished.fulfill()
        #expect(room.flagAsUnreadReceivedInvocations == [false])
        #expect(room.markAsReadReceiptTypeCallsCount == 0)
    }
    
    @Test("Uncertain archive still permits explicit reconciliation through the service")
    func archiveReadback() async throws {
        var changes = [String]()
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(incompleteRoomIDs: ["chat"])) { _, id in
            changes.append(id)
            return .success(())
        })
        let model = makeViewModel(archive: archive)
        select(["chat"], in: model)
        let finished = deferFulfillment(model.context.$viewState) { $0.selection == nil }
        model.processSelection(.apply(.archive))
        try await finished.fulfill()
        #expect(changes == ["chat"])
    }
    
    @Test("Cancelling during a write cannot send the next receipt or edit a replacement selection")
    func replaceSelection() async throws {
        let room = JoinedRoomProxyMock(.init(id: "chat"))
        let model = makeViewModel(room: room)
        select(["chat"], in: model)
        room.flagAsUnreadClosure = { [weak model] _ in
            model?.processSelection(.cancel)
            model?.processSelection(.begin)
            model?.processSelection(.toggle("pin"))
            return .success(())
        }
        let finished = deferFulfillment(model.context.$viewState) { $0.selection?.ids == ["pin"] && $0.pendingRoomActions.isEmpty }
        model.processSelection(.apply(.read))
        try await finished.fulfill()
        #expect(room.markAsReadReceiptTypeCallsCount == 0)
        #expect(model.state.selection?.ids == ["pin"])
        #expect(model.state.bindings.alertInfo == nil)
    }
    
    @Test("Changing folders cancels selection and another account starts fresh")
    func changeAccount() {
        let model = makeViewModel()
        select(["pin"], in: model)
        #expect(model.state.selection?.ids == ["pin"])
        let other = makeViewModel(userID: "@other:example.com")
        #expect(other.state.selection == nil)
        model.context.send(viewAction: .showInbox(.folder(.drafts)))
        #expect(model.state.selection == nil)
    }
    
    @Test("Mixed label selections count only affected chats and restoring priority never pins them")
    func mixedPriority() async throws {
        let labels = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Weekend", roomIDs: ["chat", "pin", "other"])
        try labels.save(label)
        let chat = JoinedRoomProxyMock(.init(id: "chat"))
        let info = priorityInfo(for: chat, lowPriority: true)
        chat.setLowPriorityClosure = { _ in
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat")))
            return .success(())
        }
        let model = makeViewModel(labels: labels, room: chat, lowPriority: true)
        model.context.send(viewAction: .showInbox(.folder(.label(label.id))))
        select(["pin", "chat", "other"], in: model)
        #expect(model.state.targets(for: .lowPriority) == ["pin", "other"])
        #expect(model.state.targets(for: .normalPriority) == ["chat"])
        model.processSelection(.apply(.normalPriority))
        let prompt = try #require(model.state.bindings.alertInfo)
        #expect(prompt.message == UntranslatedL10n.screenRoomlistConfirmSelectionIos(1, 3))
        model.context.alertInfo = nil
        let done = deferFulfillment(model.context.$viewState) { $0.selection?.ids == ["pin", "other"] && $0.selection?.progress == nil }
        prompt.primaryButton.action?()
        try await done.fulfill()
        #expect(chat.setLowPriorityReceivedInvocations == [false])
        #expect(!chat.flagAsFavouriteCalled)
        #expect(!chat.markAsReadReceiptTypeCalled)
        #expect(!chat.flagAsUnreadCalled)
        #expect(labels.labelsPublisher.value == [label])
    }
    
    @Test("Disabling Low Priority removes both actions and invalidates a pending unpin confirmation")
    func disabledPriority() throws {
        let model = makeViewModel()
        select(["pin"], in: model)
        model.processSelection(.apply(.lowPriority))
        let prompt = try #require(model.state.bindings.alertInfo)
        #expect(prompt.message == UntranslatedL10n.screenRoomlistConfirmLowPriorityIos(1, 1))
        model.state.lowPriorityEnabled = false
        #expect(model.state.targets(for: .lowPriority).isEmpty)
        #expect(model.state.targets(for: .normalPriority).isEmpty)
        prompt.primaryButton.action?()
        #expect(model.state.selection?.progress == nil)
        #expect(model.state.selection?.ids == ["pin"])
    }
    
    @Test("Removing a label member during lookup prevents the priority write")
    func priorityLabelRemoval() async throws {
        let labels = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Weekend", roomIDs: ["chat", "pin"])
        try labels.save(label)
        let chat = JoinedRoomProxyMock(.init(id: "chat"))
        let model = makeViewModel(labels: labels) { _ in
            try? labels.toggle(roomID: "chat", labelID: label.id)
            return .joined(chat)
        }
        model.context.send(viewAction: .showInbox(.folder(.label(label.id))))
        select(["chat", "pin"], in: model)
        #expect(model.state.selection?.ids == ["chat", "pin"])
        try await moveToLowPriority(in: model)
        #expect(!chat.setLowPriorityCalled)
        #expect(model.state.selection?.ids == ["pin"])
        #expect(model.state.pendingTagRoomIDs.isEmpty)
    }
    
    @Test("A partial priority failure leaves the failed and unattempted chats for review")
    func priorityFailure() async throws {
        let pin = JoinedRoomProxyMock(.init(id: "pin"))
        let info = priorityInfo(for: pin, lowPriority: false)
        pin.setLowPriorityClosure = { _ in
            let updated = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "pin"))
            updated.isLowPriority = true
            info.send(updated)
            return .success(())
        }
        let chat = JoinedRoomProxyMock(.init(id: "chat"))
        chat.setLowPriorityReturnValue = .failure(.eventNotFound)
        let model = makeViewModel { .joined($0 == "pin" ? pin : chat) }
        select(["pin", "chat", "other"], in: model)
        #expect(model.state.tagRetries.isEmpty)
        try await moveToLowPriority(in: model)
        #expect(pin.setLowPriorityReceivedInvocations == [true])
        #expect(chat.setLowPriorityReceivedInvocations == [true])
        #expect(model.state.selection?.ids == ["chat", "other"])
        #expect(model.state.bindings.alertInfo?.message == UntranslatedL10n.screenRoomlistPriorityStoppedIos)
        #expect(model.state.tagRetries.first?.roomID == "chat")
        #expect(model.state.tagRetries.first?.change == .lowPriority(true))
    }
    
    @Test("Cancelling a priority batch during sync leaves the claim protected and skips the next chat")
    func cancelPriority() async throws {
        let chat = JoinedRoomProxyMock(.init(id: "chat"))
        let model = makeViewModel(room: chat)
        select(["chat", "other"], in: model)
        model.processSelection(.apply(.lowPriority))
        let prompt = try #require(model.state.bindings.alertInfo)
        #expect(!chat.setLowPriorityCalled)
        model.context.alertInfo = nil
        let waiting = deferFulfillment(model.userSession.roomTags.updates) { $0["chat"]?.phase == .waiting }
        prompt.primaryButton.action?()
        try await waiting.fulfill()
        let stopped = deferFulfillment(model.context.$viewState) { $0.pendingRoomActions.isEmpty }
        model.processSelection(.cancel)
        select(["pin"], in: model)
        try await stopped.fulfill()
        #expect(model.state.selection?.ids == ["pin"])
        #expect(model.state.pendingTagRoomIDs == ["chat"])
        #expect(chat.setLowPriorityReceivedInvocations == [true])
        #expect(model.state.bindings.alertInfo == nil)
    }
    
    private func moveToLowPriority(in model: HomeScreenViewModel) async throws {
        model.processSelection(.apply(.lowPriority))
        let prompt = try #require(model.state.bindings.alertInfo)
        model.context.alertInfo = nil
        let stopped = deferFulfillment(model.context.$viewState) { $0.bindings.alertInfo != nil && $0.selection?.progress == nil }
        prompt.primaryButton.action?()
        try await stopped.fulfill()
    }
    
    private func priorityInfo(for room: JoinedRoomProxyMock, lowPriority: Bool) -> CurrentValueSubject<RoomInfoProxyProtocol, Never> {
        let initial = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: room.id))
        initial.isLowPriority = lowPriority
        let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(initial)
        room.infoPublisher = info.asCurrentValuePublisher()
        return info
    }
    
    private func select(_ ids: [String], in model: HomeScreenViewModel) {
        model.processSelection(.begin)
        for id in ids { model.processSelection(.toggle(id)) }
    }
    
    private func makeViewModel(userID: String = "@alice:example.com",
                               archive: BeeperInboxServiceMock? = nil,
                               labels: InboxLabelStore = .inMemory(),
                               room: JoinedRoomProxyMock? = nil,
                               unreadCount: UInt = 1,
                               lowPriority: Bool = false,
                               lookup: ((String) async -> RoomProxyType?)? = nil) -> HomeScreenViewModel {
        var chat = RoomSummary.mock(id: "chat", name: "Grace", isLowPriority: lowPriority, unreadMessagesCount: unreadCount)
        chat.isMarkedUnread = true
        let rooms: [RoomSummary] = [.mock(id: "pin", name: "Mira", isFavourite: true), chat,
                                    .mock(id: "other", name: "Finn"), .mock(id: "left", name: "Left", isJoined: false),
                                    .mock(id: "space", name: "Space", isSpace: true)]
        let provider = RoomSummaryProviderMock(.init(state: .loaded(rooms)))
        let client = ClientProxyMock(.init(userID: userID, roomSummaryProvider: provider))
        client.staticRoomSummaryProvider = RoomSummaryProviderMock(.init(state: .loaded(rooms)))
        client.beeperInbox = archive
        if let room { client.roomForIdentifierClosure = { _ in .joined(room) } }
        if let lookup { client.roomForIdentifierClosure = lookup }
        let session = UserSessionMock(.init(clientProxy: client, userSettings: .mock(), inboxLabels: labels))
        session.userSettings.app.lowPriorityFilterEnabled = true
        return HomeScreenViewModel(userSession: session,
                                   availableSessionsPublisher: .init([.init(userSession: session)]),
                                   selectedRoomPublisher: CurrentValueSubject<String?, Never>(nil).asCurrentValuePublisher(),
                                   analyticsService: AnalyticsServiceMock(.init()),
                                   bugReportService: BugReportServiceMock(.init()),
                                   userIndicatorController: UserIndicatorControllerMock())
    }
}
