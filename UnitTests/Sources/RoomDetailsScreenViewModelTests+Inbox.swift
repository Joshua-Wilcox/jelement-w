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

extension RoomDetailsScreenViewModelTests {
    struct Inbox {
        private let room = JoinedRoomProxyMock(.init(id: "chat"))
        private let settings = UserSettings.mock()
        private let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(.init(id: "chat")))
        private var viewModel: RoomDetailsScreenViewModel!
        private var context: RoomDetailsScreenViewModel.Context { viewModel.context }
        
        @Test("Archive and priority actions follow account capabilities and the room network comes from its summary")
        mutating func capabilities() {
            var chat = RoomSummary.mock(id: "chat", name: "Group")
            chat.network = .init(id: "network", name: "Relay")
            setupViewModel(summaries: [chat], lowPriorityEnabled: false)
            #expect(context.viewState.network == chat.network)
            #expect(context.viewState.isArchived == nil)
            #expect(context.viewState.actionCount == 2)
            context.send(viewAction: .archive(restore: false))
            context.send(viewAction: .setLowPriority(true))
            #expect(!context.viewState.inboxBusy)
            settings.app.lowPriorityFilterEnabled = true
            #expect(context.viewState.actionCount == 3)
        }
        
        @Test("Archive waits for the service snapshot and rejects duplicate or stale taps")
        mutating func archive() async throws {
            var writes = [String]()
            let service = BeeperInboxServiceMock(.init { action, id in
                #expect(action == .archive)
                writes.append(id)
                return .success(())
            })
            setupViewModel(service: service)
            #expect(context.viewState.actionCount == 4)
            #expect(context.viewState.isArchived == false)
            context.send(viewAction: .archive(restore: false))
            #expect(context.viewState.writingInbox)
            context.send(viewAction: .archive(restore: false))
            let finished = deferFulfillment(context.observe(\.viewState.writingInbox)) { !$0 }
            try await finished.fulfill()
            #expect(writes == ["chat"])
            #expect(context.viewState.isArchived == false)
            service.snapshots.send(.init(archivedRoomIDs: ["chat"]))
            #expect(context.viewState.isArchived == true)
            context.send(viewAction: .archive(restore: false))
            #expect(!context.viewState.writingInbox)
        }
        
        @Test("A failed restore preserves the archived state and explains the permission error")
        mutating func restoreFailure() async throws {
            let service = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["chat"])) { action, id in
                #expect(action == .restore)
                #expect(id == "chat")
                return .failure(.permissionDenied)
            })
            setupViewModel(service: service)
            #expect(context.viewState.isArchived == true)
            #expect(context.alertInfo == nil)
            let failure = deferFulfillment(context.observe(\.alertInfo)) { $0 != nil }
            context.send(viewAction: .archive(restore: true))
            try await failure.fulfill()
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistArchivePermissionIos)
            #expect(context.viewState.isArchived == true)
            #expect(!context.viewState.inboxBusy)
        }
        
        @Test("Priority blocks conflicting writes until both priority and favourite have synced")
        mutating func priorityEcho() async throws {
            let initial = RoomInfoProxyMock(.init(id: "chat"))
            initial.isFavourite = true
            info.send(initial)
            setupViewModel(service: BeeperInboxServiceMock(.init()))
            #expect(context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            let pending = deferFulfillment(context.observe(\.viewState.awaitingTagSync)) { $0 }
            context.send(viewAction: .setLowPriority(true))
            context.send(viewAction: .toggleFavourite(isFavourite: false))
            try await pending.fulfill()
            #expect(room.setLowPriorityReceivedInvocations == [true])
            #expect(!context.viewState.isLowPriority)
            
            let partial = RoomInfoProxyMock(.init(id: "chat"))
            partial.isFavourite = true
            partial.isLowPriority = true
            let received = deferFulfillment(context.observe(\.viewState.isLowPriority)) { $0 }
            info.send(partial)
            try await received.fulfill()
            #expect(context.viewState.awaitingTagSync)
            context.send(viewAction: .archive(restore: false))
            context.send(viewAction: .toggleFavourite(isFavourite: false))
            #expect(!context.viewState.writingInbox)
            
            let confirmed = RoomInfoProxyMock(.init(id: "chat"))
            confirmed.isLowPriority = true
            let finished = deferFulfillment(context.observe(\.viewState.inboxBusy)) { !$0 }
            info.send(confirmed)
            try await finished.fulfill()
            #expect(!context.isFavourite)
            #expect(room.flagAsFavouriteCallsCount == 0)
        }
        
        @Test("Favouriting a low priority chat waits for the server to clear low priority")
        mutating func favouriteEcho() async throws {
            let initial = RoomInfoProxyMock(.init(id: "chat"))
            initial.isLowPriority = true
            info.send(initial)
            setupViewModel()
            #expect(!context.isFavourite)
            #expect(context.viewState.isLowPriority)
            let pending = deferFulfillment(context.observe(\.viewState.awaitingTagSync)) { $0 }
            context.send(viewAction: .toggleFavourite(isFavourite: true))
            try await pending.fulfill()
            #expect(room.flagAsFavouriteReceivedInvocations == [true])
            #expect(!context.isFavourite)
            context.send(viewAction: .setLowPriority(false))
            #expect(!context.viewState.writingInbox)
            
            let confirmed = RoomInfoProxyMock(.init(id: "chat"))
            confirmed.isFavourite = true
            let finished = deferFulfillment(context.observe(\.viewState.inboxBusy)) { !$0 }
            info.send(confirmed)
            try await finished.fulfill()
            #expect(context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(room.setLowPriorityCallsCount == 0)
        }
        
        @Test("Favourite and priority failures keep confirmed tags and allow another attempt", arguments: [true, false])
        mutating func tagFailure(favourite: Bool) async throws {
            setupViewModel()
            room.flagAsFavouriteReturnValue = .failure(.eventNotFound)
            room.setLowPriorityReturnValue = .failure(.eventNotFound)
            #expect(!context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(context.alertInfo == nil)
            let failure = deferFulfillment(context.observe(\.alertInfo)) { $0 != nil }
            context.send(viewAction: favourite ? .toggleFavourite(isFavourite: true) : .setLowPriority(true))
            try await failure.fulfill()
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistErrorUpdateChat)
            #expect(!context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(!context.viewState.inboxBusy)
        }
        
        private mutating func setupViewModel(service: BeeperInboxServiceMock? = nil, summaries: [RoomSummary] = [], lowPriorityEnabled: Bool = true) {
            room.infoPublisher = info.asCurrentValuePublisher()
            settings.app.lowPriorityFilterEnabled = lowPriorityEnabled
            let client = ClientProxyMock(.init(beeperInbox: service))
            client.staticRoomSummaryProvider = RoomSummaryProviderMock(.init(state: .loaded(summaries)))
            viewModel = RoomDetailsScreenViewModel(roomProxy: room,
                                                   userSession: UserSessionMock(.init(clientProxy: client, userSettings: settings)),
                                                   analyticsService: AnalyticsServiceMock(.init()),
                                                   userIndicatorController: UserIndicatorControllerMock(),
                                                   notificationSettingsProxy: NotificationSettingsProxyMock(with: .init()),
                                                   attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
        }
    }
}
