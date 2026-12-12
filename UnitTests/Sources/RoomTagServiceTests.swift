//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct RoomTagServiceTests {
    private let client = ClientProxyMock(.init())
    private let room = JoinedRoomProxyMock(.init(id: "chat"))
    private let index = CurrentValueSubject<[RoomSummary], Never>([])
    private let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat")))
    private let timer = Timer()
    private let session: UserSessionMock
    private let home: HomeScreenViewModel
    
    init() {
        let provider = RoomSummaryProviderMock(.init(state: .loaded([])))
        provider.roomListPublisher = index.asCurrentValuePublisher()
        client.staticRoomSummaryProvider = provider
        client.roomForIdentifierClosure = { [room] _ in .joined(room) }
        room.infoPublisher = info.asCurrentValuePublisher()
        let settings = UserSettings.mock()
        settings.app.lowPriorityFilterEnabled = true
        let service = RoomTagService(client: client) { [timer] in timer.fire = $0 }
        session = UserSessionMock(.init(clientProxy: client, userSettings: settings, roomTags: service))
        home = HomeScreenViewModel(userSession: session,
                                   availableSessionsPublisher: .init([UserSessionDetails(userSession: session)]),
                                   selectedRoomPublisher: .init(nil),
                                   analyticsService: AnalyticsServiceMock(.init()),
                                   bugReportService: BugReportServiceMock(.init()),
                                   userIndicatorController: UserIndicatorControllerMock())
    }
    
    @Test("Home claims before lookup and Chat Info waits for a complete echo from either source", arguments: [true, false])
    func homeFirst(infoFirst: Bool) async throws {
        let details = makeDetails()
        #expect(!details.state.tagsBusy)
        #expect(home.state.pendingTagRoomIDs.isEmpty)
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true))
        #expect(details.state.writingTag)
        details.context.send(viewAction: .setLowPriority(true))
        try await waitFor(.waiting)
        #expect(room.flagAsFavouriteReceivedInvocations == [true])
        #expect(!room.setLowPriorityCalled)
        
        let oldTimeout = try #require(timer.fire)
        index.send([.mock(id: "chat", name: "Chat", isLowPriority: true, isFavourite: true)])
        #expect(details.state.tagsBusy)
        let pinned = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        pinned.isFavourite = true
        let summary = RoomSummary.mock(id: "chat", name: "Chat", isFavourite: true)
        if infoFirst { info.send(pinned) } else { index.send([summary]) }
        #expect(home.state.pendingTagRoomIDs.isEmpty)
        #expect(!details.state.tagsBusy)
        
        details.context.send(viewAction: .setLowPriority(true))
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: false))
        try await waitFor(.waiting)
        oldTimeout()
        #expect(details.state.tagSync == .waiting)
        if infoFirst { index.send([summary]) } else { info.send(pinned) }
        #expect(room.flagAsFavouriteReceivedInvocations == [true])
        #expect(room.setLowPriorityReceivedInvocations == [true])
        #expect(home.state.pendingTagRoomIDs == ["chat"])
        let priority = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        priority.isLowPriority = true
        info.send(priority)
        #expect(home.state.pendingTagRoomIDs.isEmpty)
    }
    
    @Test("A reopened Chat Info shares the Home retry and stale buttons and timers cannot claim another attempt")
    func reopenAndRetry() async throws {
        var details: RoomDetailsScreenViewModel? = makeDetails()
        #expect(home.state.tagRetries.isEmpty)
        details?.context.send(viewAction: .toggleFavourite(isFavourite: true))
        details = nil
        try await waitFor(.waiting)
        let originalTimeout = try #require(timer.fire)
        originalTimeout()
        let original = try #require(home.state.tagRetries.first)
        let reopened = makeDetails()
        #expect(reopened.state.tagSync == .overdue)
        room.flagAsFavouriteReturnValue = .failure(.eventNotFound)
        home.context.send(viewAction: .retryTag(roomID: "chat", id: original.id))
        reopened.context.send(viewAction: .retryTag(original.id))
        try await waitFor(.retryFailed)
        #expect(room.flagAsFavouriteReceivedInvocations == [true, true])
        #expect(home.state.tagRetries.first?.phase == .retryFailed)
        #expect(home.context.alertInfo == nil)
        let failed = try #require(reopened.state.tagStatus)
        room.flagAsFavouriteReturnValue = .success(())
        reopened.context.send(viewAction: .retryTag(failed.id))
        try await waitFor(.waiting)
        originalTimeout()
        #expect(reopened.state.tagSync == .waiting)
        timer.fire?()
        home.context.send(viewAction: .retryTag(roomID: "chat", id: original.id))
        #expect(reopened.state.tagSync == .overdue)
        #expect(room.flagAsFavouriteReceivedInvocations == [true, true, true])
        index.send([.mock(id: "chat", name: "Chat", isFavourite: true)])
        #expect(home.state.tagRetries.isEmpty)
        #expect(!reopened.state.tagsBusy)
    }
    
    @Test("Matching cached tags and unrelated index changes cannot confirm a write")
    func staleBaseline() async throws {
        let cached = RoomSummary.mock(id: "chat", name: "Chat", isFavourite: true)
        index.send([cached])
        #expect(home.state.pendingTagRoomIDs.isEmpty)
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true))
        try await waitFor(.waiting)
        index.send([])
        index.send([cached, .mock(id: "other", name: "Other")])
        #expect(home.state.pendingTagRoomIDs == ["chat"])
        index.send([.mock(id: "chat", name: "Chat")])
        index.send([cached])
        #expect(home.state.pendingTagRoomIDs.isEmpty)
    }
    
    @Test("A stale tap is already complete when both SDK sources have caught up", arguments: [true, false])
    func alreadyApplied(pin: Bool) async throws {
        let latest = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        latest.isFavourite = pin
        latest.isLowPriority = !pin
        info.send(latest)
        let row = RoomSummary.mock(id: "chat", name: "Updated", isLowPriority: !pin, isFavourite: pin)
        index.send([row])
        #expect(session.roomTags.updates.value.isEmpty)
        for _ in 0..<2 {
            home.context.send(viewAction: pin ? .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true) : .setLowPriority(roomID: "chat", isLowPriority: true))
            try await deferFulfillment(session.roomTags.updates) { $0.isEmpty }.fulfill()
            index.send([row])
            #expect(home.state.pendingTagRoomIDs.isEmpty)
            #expect(timer.fire == nil)
        }
        #expect(!room.flagAsFavouriteCalled)
        #expect(!room.setLowPriorityCalled)
    }
    
    @Test("Partial changes can be completed from a surviving window in either echo order", arguments: [true, false], [true, false])
    func incompleteChange(pin: Bool, earlyEcho: Bool) async throws {
        let baseline = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        baseline.isFavourite = !pin
        baseline.isLowPriority = pin
        info.send(baseline)
        let dual = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        dual.isFavourite = true
        dual.isLowPriority = true
        if pin {
            room.flagAsFavouriteClosure = { [info] _ in
                if earlyEcho { info.send(dual) }
                return .failure(.eventNotFound)
            }
        } else {
            room.setLowPriorityClosure = { [info] _ in
                if earlyEcho { info.send(dual) }
                return .failure(.eventNotFound)
            }
        }
        var details: RoomDetailsScreenViewModel? = makeDetails()
        #expect(details?.state.tagsBusy == false)
        details?.context.send(viewAction: pin ? .toggleFavourite(isFavourite: true) : .setLowPriority(true))
        details = nil
        try await waitFor(.failed)
        if !earlyEcho { info.send(dual) }
        let failed = try #require(home.state.tagRetries.first)
        #expect(failed.change == (pin ? .favourite(true) : .lowPriority(true)))
        #expect(makeDetails().state.tagSync == .failed)
        room.flagAsFavouriteClosure = nil
        room.setLowPriorityClosure = nil
        room.flagAsFavouriteReturnValue = .success(())
        room.setLowPriorityReturnValue = .success(())
        home.context.send(viewAction: .retryTag(roomID: "chat", id: failed.id))
        home.context.send(viewAction: .dismissTagFailure(roomID: "chat", id: failed.id))
        try await waitFor(.waiting)
        #expect(room.flagAsFavouriteReceivedInvocations == (pin ? [true, true] : []))
        #expect(room.setLowPriorityReceivedInvocations == (pin ? [] : [true, true]))
        index.send([.mock(id: "chat", name: "Fixed", isLowPriority: !pin, isFavourite: pin)])
        #expect(home.state.tagRetries.isEmpty)
        #expect(home.state.pendingTagRoomIDs.isEmpty)
    }
    
    @Test("A transient matching index update cannot hide a partially applied change", arguments: [true, false])
    func supersededEcho(pin: Bool) async throws {
        let dual = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        dual.isFavourite = true
        dual.isLowPriority = true
        let emit = { [info, index] in
            index.send([.mock(id: "chat", name: "Chat", isLowPriority: !pin, isFavourite: pin)])
            info.send(dual)
        }
        if pin {
            room.flagAsFavouriteClosure = { _ in
                emit()
                return .failure(.eventNotFound)
            }
        } else {
            room.setLowPriorityClosure = { _ in
                emit()
                return .failure(.eventNotFound)
            }
        }
        let change = pin ? RoomTagService.Change.favourite(true) : .lowPriority(true)
        session.roomTags.submit(change, roomID: "chat", onFavourite: { }, onFailure: { })
        try await waitFor(.failed)
        let failed = try #require(home.state.tagRetries.first)
        #expect(failed.change == change)
        room.flagAsFavouriteClosure = nil
        room.setLowPriorityClosure = nil
        room.flagAsFavouriteReturnValue = .success(())
        room.setLowPriorityReturnValue = .success(())
        session.roomTags.retry(roomID: "chat", id: failed.id)
        try await waitFor(.waiting)
        let fixed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
        fixed.isFavourite = pin
        fixed.isLowPriority = !pin
        info.send(fixed)
        #expect(home.state.pendingTagRoomIDs.isEmpty)
        #expect(room.flagAsFavouriteReceivedInvocations == (pin ? [true, true] : []))
        #expect(room.setLowPriorityReceivedInvocations == (pin ? [] : [true, true]))
    }
    
    @Test("An explicit non-member lookup ends the claim, but a missing lookup can recover", arguments: Lookup.allCases)
    private func lookupMembership(_ result: Lookup) async throws {
        client.roomForIdentifierClosure = { _ in
            switch result {
            case .invited: .invited(InvitedRoomProxyMock(.init()))
            case .knocked: .knocked(KnockedRoomProxyMock(.init()))
            case .banned: .banned(BannedRoomProxyMock(.init()))
            case .left: .left
            case .missing: nil
            }
        }
        session.roomTags.submit(.favourite(true), roomID: "chat", onFavourite: { }, onFailure: { })
        if result == .missing {
            try await waitFor(.failed)
            let failed = try #require(home.state.tagRetries.first)
            client.roomForIdentifierClosure = { [room] _ in .joined(room) }
            session.roomTags.retry(roomID: "chat", id: failed.id)
            try await waitFor(.waiting)
            #expect(room.flagAsFavouriteCalled)
        } else {
            try await deferFulfillment(session.roomTags.updates) { $0.isEmpty }.fulfill()
            #expect(home.state.pendingTagRoomIDs.isEmpty)
            #expect(home.state.tagRetries.isEmpty)
            #expect(!room.flagAsFavouriteCalled)
        }
    }
    
    @Test("An echo during the setter is retained while another window remains blocked")
    func earlyEcho() async throws {
        let details = makeDetails()
        #expect(!details.state.tagsBusy)
        room.flagAsFavouriteClosure = { [info] _ in
            let confirmed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            confirmed.isFavourite = true
            info.send(confirmed)
            #expect(details.state.writingTag)
            details.context.send(viewAction: .setLowPriority(true))
            return .success(())
        }
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true))
        try await deferFulfillment(session.roomTags.updates) { $0.isEmpty }.fulfill()
        #expect(room.flagAsFavouriteCalled)
        #expect(!room.setLowPriorityCalled)
        #expect(!details.state.tagsBusy)
        room.flagAsFavouriteClosure = nil
    }
    
    @Test("Other rooms and sessions can write independently and releasing a session discards its timeout")
    func independentClaims() async throws {
        var other: UserSessionMock? = UserSessionMock(.init(clientProxy: client))
        weak var released = other?.roomTags
        #expect(released != nil)
        let second = JoinedRoomProxyMock(.init(id: "second"))
        #expect(session.roomTags.updates.value.isEmpty)
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true))
        session.roomTags.submit(.lowPriority(true), roomID: "second", room: second, onFavourite: { }, onFailure: { Issue.record("Unexpected tag failure") })
        other?.roomTags.submit(.lowPriority(true), roomID: "chat", room: room, onFavourite: { }, onFailure: { Issue.record("Unexpected tag failure") })
        let serviceUpdates = try #require(other?.roomTags.updates)
        try await deferFulfillment(serviceUpdates) { $0["chat"]?.phase == .waiting }.fulfill()
        try await deferFulfillment(session.roomTags.updates) { $0.count == 2 && $0.values.allSatisfy { $0.phase == .waiting } }.fulfill()
        #expect(second.setLowPriorityCalled)
        #expect(room.setLowPriorityCalled)
        other = nil
        #expect(released == nil)
        index.send([.mock(id: "second", name: "Second", isLowPriority: true)])
        #expect(home.state.pendingTagRoomIDs == ["chat"])
    }
    
    @Test("Leaving while waiting drops tag controls and the previous window cannot retry", arguments: [true, false])
    func leftRoom(fromIndex: Bool) async throws {
        home.context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "chat", isFavourite: true))
        try await waitFor(.waiting)
        timer.fire?()
        let previous = try #require(session.roomTags.updates.value["chat"])
        #expect(previous.phase == .overdue)
        if fromIndex {
            index.send([.mock(id: "chat", name: "Chat", isJoined: false)])
        } else {
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", membership: .left)))
        }
        #expect(session.roomTags.updates.value["chat"] == nil)
        #expect(home.state.pendingTagRoomIDs.isEmpty)
        session.roomTags.retry(roomID: "chat", id: previous.id)
        #expect(session.roomTags.updates.value.isEmpty)
        #expect(room.flagAsFavouriteReceivedInvocations == [true])
    }
    
    @Test("An index echo superseded by both tags cannot advance a priority batch")
    func prioritySuperseded() async throws {
        index.send([.mock(id: "chat", name: "Chat", isFavourite: true)])
        #expect(session.roomTags.updates.value.isEmpty)
        room.setLowPriorityClosure = { [index, info] _ in
            index.send([.mock(id: "chat", name: "Chat", isLowPriority: true)])
            let partial = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            partial.isFavourite = true
            partial.isLowPriority = true
            info.send(partial)
            return .success(())
        }
        let stopped = try await startPriorityChange()
        let timeout = try #require(timer.fire)
        timeout()
        let confirmed = try await stopped.fulfill()
        #expect(confirmed == false)
        #expect(home.state.tagRetries.first?.phase == .overdue)
    }
    
    @Test("A blocked attempt cannot inherit a different window’s confirmation")
    func priorityConflict() async throws {
        #expect(session.roomTags.updates.value.isEmpty)
        session.roomTags.submit(.lowPriority(true), roomID: "chat", onFavourite: { }, onFailure: { })
        try await waitFor(.waiting)
        let confirmed = await session.roomTags.setLowPriority(true, roomID: "chat") { true }
        #expect(!confirmed)
        #expect(room.setLowPriorityReceivedInvocations == [true])
        index.send([.mock(id: "chat", name: "Chat", isLowPriority: true)])
        #expect(session.roomTags.updates.value.isEmpty)
    }
    
    @Test("An unchanged SDK result times out and a later successful retry cannot complete the batch")
    func priorityRetry() async throws {
        #expect(session.roomTags.updates.value.isEmpty)
        let stopped = try await startPriorityChange()
        let timeout = try #require(timer.fire)
        timeout()
        let status = try #require(session.roomTags.updates.value["chat"])
        #expect(status.phase == .overdue)
        session.roomTags.retry(roomID: "chat", id: status.id)
        try await waitFor(.waiting)
        index.send([.mock(id: "chat", name: "Chat", isLowPriority: true)])
        #expect(session.roomTags.updates.value.isEmpty)
        #expect(room.setLowPriorityReceivedInvocations == [true, true])
        let confirmed = try await stopped.fulfill()
        #expect(confirmed == false)
    }
    
    @Test("Leaving a chat while waiting for priority sync fails the attempt")
    func priorityDeparture() async throws {
        #expect(session.roomTags.updates.value.isEmpty)
        let stopped = try await startPriorityChange()
        info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", membership: .left)))
        let confirmed = try await stopped.fulfill()
        #expect(confirmed == false)
        #expect(session.roomTags.updates.value.isEmpty)
        #expect(home.state.tagRetries.isEmpty)
    }
    
    private enum Lookup: CaseIterable {
        case invited, knocked, banned, left, missing
    }
    
    private final class Timer {
        var fire: (@MainActor @Sendable () -> Void)?
    }
    
    private func startPriorityChange() async throws -> DeferredFulfillment<Bool?> {
        let outcome = CurrentValueSubject<Bool?, Never>(nil)
        let stopped = deferFulfillment(outcome) { $0 != nil }
        Task {
            let confirmed = await session.roomTags.setLowPriority(true, roomID: "chat") { true }
            outcome.send(confirmed)
        }
        try await waitFor(.waiting)
        return stopped
    }
    
    private func waitFor(_ phase: RoomTagService.Phase) async throws {
        try await deferFulfillment(session.roomTags.updates) { $0["chat"]?.phase == phase }.fulfill()
    }
    
    private func makeDetails() -> RoomDetailsScreenViewModel {
        RoomDetailsScreenViewModel(roomProxy: room,
                                   userSession: session,
                                   analyticsService: AnalyticsServiceMock(.init()),
                                   userIndicatorController: UserIndicatorControllerMock(),
                                   notificationSettingsProxy: NotificationSettingsProxyMock(with: .init()),
                                   attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
    }
}
