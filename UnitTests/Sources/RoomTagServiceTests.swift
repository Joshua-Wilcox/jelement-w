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
    
    private final class Timer {
        var fire: (@MainActor @Sendable () -> Void)?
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
