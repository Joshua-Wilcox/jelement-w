//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import class MatrixRustSDK.RoomList
import Testing

final class HomeScreenViewModelTests {
    var viewModel: HomeScreenViewModelProtocol!
    var context: HomeScreenViewModelType.Context! {
        viewModel.context
    }
    
    var clientProxy: ClientProxyMock!
    var roomSummaryProvider: RoomSummaryProviderProtocol!
    var notificationService: NotificationServiceMock!
    private let analyticsService = AnalyticsServiceMock(.init())
    private let userSettings = UserSettings.mock()
    
    var cancellables = Set<AnyCancellable>()
    
    @Test("Folder membership is confirmed by the archive publisher and never resurrects a pin")
    func archivePlacement() async throws {
        let chat = RoomSummary.mock(id: "pin", name: "A", isFavourite: true)
        let other = RoomSummary.mock(id: "other", name: "B")
        let provider = RoomSummaryProviderMock(.init(state: .loaded([chat, other])))
        let archive = BeeperInboxServiceMock(.init())
        setupViewModel(roomSummaryProvider: provider, staticRoomSummaryProvider: provider, archive: archive)
        #expect(context.viewState.sections.pinned.map(\.id) == ["pin"])
        let finished = deferFulfillment(context.$viewState.dropFirst()) { $0.pendingRoomActions.isEmpty }
        context.send(viewAction: .archive(roomID: "pin", restore: false))
        try await finished.fulfill()
        #expect(context.viewState.sections.pinned.map(\.id) == ["pin"])
        archive.snapshots.send(.init(archivedRoomIDs: ["pin"]))
        #expect(context.viewState.sections.pinned.isEmpty)
        #expect(context.viewState.rooms.map(\.id) == ["other"])
        context.send(viewAction: .showInbox(.folder(.archive)))
        #expect(context.viewState.rooms.map(\.id) == ["pin"])
        archive.snapshots.send(.init())
        #expect(context.viewState.showsFolderEmptyState)
        context.send(viewAction: .showInbox(.folder(.inbox)))
        #expect(context.viewState.sections.pinned.map(\.id) == ["pin"])
    }
    
    @Test("Mark unread from archive surfaces a partial restore instead of claiming full success")
    func unreadRestoreFailed() async throws {
        let chat = RoomSummary.mock(id: "a", name: "A")
        let provider = RoomSummaryProviderMock(.init(state: .loaded([chat])))
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["a"])) { action, id in
            guard case .markUnreadAndRestore = action, id == "a" else {
                Issue.record("Expected an unread and restore write")
                return .failure(.unavailable)
            }
            return .failure(.unreadApplied(restoreError: .unconfirmed))
        })
        setupViewModel(roomSummaryProvider: provider, staticRoomSummaryProvider: provider, archive: archive)
        context.send(viewAction: .showInbox(.folder(.archive)))
        let alert = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil }
        context.send(viewAction: .markRoomAsUnread(roomIdentifier: "a"))
        try await alert.fulfill()
        #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistArchivePartialIos)
        #expect(context.viewState.rooms.map(\.id) == ["a"])
    }
    
    @Test("Indexed results follow activity and Low Priority preferences without waiting for room sync")
    func networkPreferences() async throws {
        userSettings.app.lowPriorityFilterEnabled = true
        userSettings.account.showAllRoomListActivity = false
        var quiet = RoomSummary.mock(id: "q", name: "Quiet", isLowPriority: true)
        var recent = RoomSummary.mock(id: "r", name: "Recent", unreadMessagesCount: 2)
        quiet.network = ChatNetwork(id: "relay", name: "Relay")
        recent.network = quiet.network
        let provider = RoomSummaryProviderMock(.init(state: .loaded([recent, quiet])))
        setupViewModel(roomSummaryProvider: provider, staticRoomSummaryProvider: provider, archive: BeeperInboxServiceMock(.init()))
        context.send(viewAction: .setNetwork(quiet.network))
        #expect(context.viewState.rooms.map(\.id) == ["r"])
        userSettings.app.lowPriorityFilterEnabled = false
        #expect(context.viewState.rooms.map(\.id) == ["r", "q"])
        let filtered = deferFulfillment(context.$viewState) { $0.rooms.isEmpty }
        context.filtersState.activateFilter(.unreads)
        try await filtered.fulfill()
        let visible = deferFulfillment(context.$viewState) { $0.rooms.first?.badges.isDotShown == true }
        userSettings.account.showAllRoomListActivity = true
        try await visible.fulfill()
        #expect(context.viewState.rooms.map(\.id) == ["r"])
    }
    
    @Test("Inbox filters include bridged direct chats and manual unread marks, then restore the unfiltered list")
    func bridgeFilters() async throws {
        var bridged = RoomSummary.mock(id: "dm", name: "A")
        bridged.isDM = true
        bridged.isMarkedUnread = true
        bridged.network = ChatNetwork(id: "relay", name: "Relay")
        let group = RoomSummary.mock(id: "room", name: "B")
        let page = RoomSummaryProviderMock(.init(state: .loaded([group, bridged])))
        let index = RoomSummaryProviderMock(.init(state: .loaded([group, bridged])))
        setupViewModel(roomSummaryProvider: page, staticRoomSummaryProvider: index, archive: BeeperInboxServiceMock(.init()))
        context.send(viewAction: .showInbox(.filter(.people)))
        #expect(context.viewState.rooms.map(\.id) == ["dm"])
        context.send(viewAction: .showInbox(.filter(.unreads)))
        #expect(context.viewState.rooms.map(\.id) == ["dm"])
        context.send(viewAction: .setNetwork(bridged.network))
        context.send(viewAction: .showInbox(.folder(.inbox)))
        #expect(context.viewState.selectedNetwork == nil)
        #expect(context.viewState.rooms.map(\.id) == ["room", "dm"])
        let filtered = deferFulfillment(context.$viewState) { $0.rooms.map(\.id) == ["room"] }
        context.filtersState.activateFilter(.rooms)
        try await filtered.fulfill()
        let restored = deferFulfillment(context.$viewState) { $0.rooms.count == 2 }
        context.filtersState.clearFilters()
        try await restored.fulfill()
    }
    
    @Test("Explicit folders use the full index, update on membership changes and retain saved replies")
    func localFolders() throws {
        let label = InboxLabel(name: "Friends", roomIDs: ["a", "low", "missing", "left"])
        let labels = InboxLabelStore.inMemory()
        try labels.save(label)
        let a = RoomSummary.mock(id: "a", name: "A")
        let b = RoomSummary.mock(id: "low", name: "B", isLowPriority: true)
        let left = RoomSummary.mock(id: "left", name: "C", isJoined: false)
        let drafts = ComposerDraftPreviewStore(initialPreviews: ["low": .init(plainText: "A saved reply", kind: .reply)])
        let page = RoomSummaryProviderMock(.init(state: .loaded([a])))
        let index = RoomSummaryProviderMock(.init(state: .loaded([b, a, left])))
        setupViewModel(roomSummaryProvider: page, staticRoomSummaryProvider: index, labels: labels, drafts: drafts)
        #expect(!context.viewState.supportsArchive)
        context.send(viewAction: .showInbox(.folder(.label(label.id))))
        #expect(context.viewState.rooms.map(\.id) == ["low", "a"])
        context.send(viewAction: .toggleLabel(roomID: "a", labelID: label.id))
        #expect(context.viewState.rooms.map(\.id) == ["low"])
        context.send(viewAction: .showInbox(.filter(.unreads)))
        #expect(context.filtersState.isFiltering)
        try labels.delete(#require(labels.labelsPublisher.value.first))
        #expect(context.viewState.inboxSelection == SavedInboxFilters())
        #expect(userSettings.account.inboxSelection?.folder == .inbox)
        context.send(viewAction: .showInbox(.folder(.drafts)))
        #expect(context.viewState.rooms.map(\.id) == ["low"])
        let text = try #require(context.viewState.rooms.first?.displayedLastMessage)
        #expect(String(text.characters).contains("A saved reply"))
        drafts.invalidate()
        #expect(context.viewState.showsFolderEmptyState)
    }
    
    @Test("Archive distinguishes a delayed full index, catch-up and incomplete history from an empty folder")
    func archiveReadiness() async throws {
        let index = RoomSummaryProviderMock(.init(state: .loading))
        let rooms = CurrentValueSubject<[RoomSummary], Never>([])
        let loaded = CurrentValueSubject<RoomSummaryProviderState, Never>(.notLoaded)
        index.roomListPublisher = rooms.asCurrentValuePublisher()
        index.statePublisher = loaded.asCurrentValuePublisher()
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["cached"])))
        setupViewModel(staticRoomSummaryProvider: index, archive: archive)
        context.send(viewAction: .showInbox(.folder(.archive)))
        #expect(context.viewState.folderNotice == .loading)
        loaded.send(.loaded(totalNumberOfRooms: 10))
        #expect(context.viewState.folderNotice == .loading)
        let ready = deferFulfillment(context.$viewState) { $0.indexReady }
        rooms.send([.mock(id: "another", name: "A")])
        try await ready.fulfill()
        #expect(context.viewState.folderNotice == .incomplete)
        archive.snapshots.send(.init(isCatchingUp: true))
        #expect(context.viewState.folderNotice == .loading)
        archive.snapshots.send(.init(incompleteRoomIDs: ["a"]))
        #expect(context.viewState.folderNotice == .incomplete)
        archive.snapshots.send(.init())
        #expect(context.viewState.folderNotice == .empty)
    }
    
    @Test("Home can retry unavailable labels without showing stale chats")
    func retryLabels() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = InboxLabelStore(file: url)
        let label = InboxLabel(name: "Meetings", roomIDs: ["a"])
        try store.save(label)
        let saved = try Data(contentsOf: url)
        let index = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "a", name: "A")])))
        setupViewModel(staticRoomSummaryProvider: index, labels: store)
        context.send(viewAction: .showInbox(.folder(.label(label.id))))
        try Data("invalid".utf8).write(to: url)
        let filtered = deferFulfillment(context.$viewState) { $0.rooms.isEmpty && $0.bindings.filtersState.isFilterActive(.unanswered) }
        context.filtersState.activateFilter(.unanswered)
        try await filtered.fulfill()
        store.reload()
        #expect(context.viewState.labelReadError)
        #expect(context.viewState.rooms.isEmpty)
        #expect(context.viewState.folderNotice == .labelsUnavailable)
        #expect(context.viewState.showsFolderEmptyState)
        try saved.write(to: url)
        context.send(viewAction: .reloadLabels)
        #expect(!context.viewState.labelReadError)
        #expect(!context.viewState.showsFolderEmptyState)
        let restored = deferFulfillment(context.$viewState) { !$0.rooms.isEmpty }
        context.filtersState.clearFilters()
        try await restored.fulfill()
        #expect(context.viewState.rooms.map(\.id) == ["a"])
    }
    
    @Test("Selecting a room asks to present it")
    func selectRoom() async {
        setupViewModel()
        
        let mockRoomID = "mock_room_id"
        var correctResult = false
        var selectedRoomID = ""
        
        viewModel.actions
            .sink { action in
                switch action {
                case .presentRoom(let roomID):
                    correctResult = true
                    selectedRoomID = roomID
                default:
                    break
                }
            }
            .store(in: &cancellables)
        
        context.send(viewAction: .selectRoom(roomIdentifier: mockRoomID))
        await Task.yield()
        #expect(correctResult)
        #expect(mockRoomID == selectedRoomID)
    }
    
    @Test("Tapping the user's avatar asks to present the settings screen")
    func tapUserAvatar() async {
        setupViewModel()
        
        var correctResult = false
        
        viewModel.actions
            .sink { action in
                switch action {
                case .presentSettingsScreen:
                    correctResult = true
                default:
                    break
                }
            }
            .store(in: &cancellables)
        
        context.send(viewAction: .showSettings)
        await Task.yield()
        #expect(correctResult)
    }
    
    @Test("An unavailable room shows an inbox error and releases the action")
    func missingRoomForAction() async throws {
        setupViewModel()
        clientProxy.roomForIdentifierClosure = { _ in nil }
        #expect(context.alertInfo == nil)
        let failed = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil && $0.pendingRoomActions.isEmpty }
        context.send(viewAction: .setLowPriority(roomID: "1", isLowPriority: true))
        try await failed.fulfill()
        #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistErrorUpdateChat)
    }
    
    @Test("Failed inbox writes show an error and leave the row as last published by the SDK",
          arguments: [HomeScreenViewAction.markRoomAsUnread(roomIdentifier: "1"), .markRoomAsRead(roomIdentifier: "1"),
                      .markRoomAsFavourite(roomIdentifier: "1", isFavourite: true), .setLowPriority(roomID: "1", isLowPriority: true)])
    func failedRoomAction(_ action: HomeScreenViewAction) async throws {
        setupViewModel()
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        room.flagAsUnreadReturnValue = .failure(.eventNotFound)
        room.flagAsFavouriteReturnValue = .failure(.eventNotFound)
        room.setLowPriorityReturnValue = .failure(.eventNotFound)
        let before = try #require(context.viewState.rooms.first { $0.id == "1" })
        #expect(context.alertInfo == nil)
        let failed = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil && $0.pendingRoomActions.isEmpty }
        context.send(viewAction: action)
        context.send(viewAction: .markRoomAsFavourite(roomIdentifier: "1", isFavourite: true))
        try await failed.fulfill()
        #expect(room.flagAsUnreadCallsCount + room.flagAsFavouriteCallsCount + room.setLowPriorityCallsCount == 1)
        #expect(room.markAsReadReceiptTypeCallsCount == 0)
        #expect(!analyticsService.trackInteractionIndexNameCalled)
        #expect(context.viewState.rooms.first { $0.id == "1" } == before)
    }
    
    @Test("Marking read clears manual unread and surfaces failure of the chosen receipt", arguments: [true, false])
    func receiptFailure(_ sharePresence: Bool) async throws {
        setupViewModel()
        userSettings.account.sharePresence = sharePresence
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        room.markAsReadReceiptTypeReturnValue = .failure(.eventNotFound)
        #expect(context.alertInfo == nil)
        let failed = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil }
        context.send(viewAction: .markRoomAsRead(roomIdentifier: "1"))
        try await failed.fulfill()
        #expect(!analyticsService.trackInteractionIndexNameCalled)
        #expect(room.flagAsUnreadReceivedInvocations == [false])
        #expect(room.markAsReadReceiptTypeReceivedInvocations == [sharePresence ? .read : .readPrivate])
    }
    
    @Test("Inbox mute and unmute respect the current notification mode", arguments: [
        (RoomNotificationModeProxy.allMessages, true, 1, 0),
        (.mute, true, 0, 0),
        (.mute, false, 0, 1),
        (.allMessages, false, 0, 0)
    ])
    func toggleNotifications(mode: RoomNotificationModeProxy, muted: Bool, writes: Int, restores: Int) async throws {
        setupViewModel()
        let settings = NotificationSettingsProxyMock(with: .init(roomMode: mode))
        clientProxy.notificationSettings = settings
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        let done = deferFulfillment(context.$viewState.dropFirst()) { !$0.pendingRoomActions.contains("1") && settings.getNotificationSettingsRoomIdIsEncryptedIsOneToOneCalled }
        context.send(viewAction: .setMuted(roomID: "1", muted: muted))
        try await done.fulfill()
        #expect(settings.setNotificationModeRoomIdModeCallsCount == writes)
        #expect(settings.unmuteRoomRoomIdIsEncryptedIsOneToOneCallsCount == restores)
        if writes + restores == 0 {
            let prompt = try #require(context.alertInfo)
            #expect(prompt.primaryButton.title == (muted ? L10n.commonUnmute : L10n.commonMute))
            let finished = deferFulfillment(context.$viewState.dropFirst()) { !$0.pendingRoomActions.contains("1") && settings.getNotificationSettingsRoomIdIsEncryptedIsOneToOneCallsCount == 2 }
            prompt.primaryButton.action?()
            try await finished.fulfill()
            #expect(settings.setNotificationModeRoomIdModeCallsCount == (muted ? 0 : 1))
            #expect(settings.unmuteRoomRoomIdIsEncryptedIsOneToOneCallsCount == (muted ? 1 : 0))
        } else {
            #expect(context.alertInfo == nil)
        }
    }
    
    @Test("Quick mute cannot replace a custom notifications policy")
    func customNotificationPolicy() async throws {
        setupViewModel()
        let settings = NotificationSettingsProxyMock(with: .init(roomMode: .mentionsAndKeywordsOnly))
        clientProxy.notificationSettings = settings
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        let blocked = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil }
        context.send(viewAction: .setMuted(roomID: "1", muted: true))
        try await blocked.fulfill()
        #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistCustomNotificationsDetailIos)
        #expect(!settings.setNotificationModeRoomIdModeCalled)
        #expect(!settings.unmuteRoomRoomIdIsEncryptedIsOneToOneCalled)
    }
    
    @Test("A cancelled SDK write releases the row without presenting an error")
    func cancelledRoomAction() async throws {
        setupViewModel()
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        room.setLowPriorityReturnValue = .failure(.sdkError(CancellationError()))
        #expect(context.viewState.pendingRoomActions.isEmpty)
        context.send(viewAction: .setLowPriority(roomID: "1", isLowPriority: true))
        #expect(context.viewState.pendingRoomActions.contains("1"))
        try await deferFulfillment(context.$viewState) { $0.pendingRoomActions.isEmpty }.fulfill()
        #expect(context.alertInfo == nil)
    }
    
    @Test("An opposite tag action waits for the full index to confirm the first write", arguments: [true, false])
    func delayedTagEcho(favouriteFirst: Bool) async throws {
        let summaries = CurrentValueSubject<[RoomSummary], Never>([.mock(id: "1", name: "One")])
        let index = RoomSummaryProviderMock(.init(state: .loaded(summaries.value)))
        index.roomListPublisher = summaries.asCurrentValuePublisher()
        let inbox = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "other", name: "Other")])))
        setupViewModel(roomSummaryProvider: inbox, staticRoomSummaryProvider: index)
        #expect(context.viewState.sections.pinned.isEmpty)
        let room = JoinedRoomProxyMock(.init(id: "1"))
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        #expect(context.viewState.pendingTagRoomIDs.isEmpty)
        
        context.send(viewAction: favouriteFirst ? .markRoomAsFavourite(roomIdentifier: "1", isFavourite: true) : .setLowPriority(roomID: "1", isLowPriority: true))
        try await deferFulfillment(context.$viewState) { $0.pendingRoomActions.isEmpty && $0.pendingTagRoomIDs.contains("1") }.fulfill()
        let opposite: HomeScreenViewAction = favouriteFirst ? .setLowPriority(roomID: "1", isLowPriority: true) : .markRoomAsFavourite(roomIdentifier: "1", isFavourite: true)
        context.send(viewAction: opposite)
        #expect(room.flagAsFavouriteCallsCount + room.setLowPriorityCallsCount == 1)
        
        summaries.send([.mock(id: "1", name: "One", isLowPriority: !favouriteFirst, isFavourite: favouriteFirst)])
        try await deferFulfillment(context.$viewState) {
            $0.pendingTagRoomIDs.isEmpty && $0.sections.pinned.map(\.id) == (favouriteFirst ? ["1"] : [])
        }.fulfill()
        context.send(viewAction: opposite)
        try await deferFulfillment(context.$viewState) { $0.pendingRoomActions.isEmpty && $0.pendingTagRoomIDs.contains("1") }.fulfill()
        #expect(room.flagAsFavouriteCallsCount == 1)
        #expect(room.setLowPriorityCallsCount == 1)
        
        summaries.send([.mock(id: "1", name: "One", isLowPriority: favouriteFirst, isFavourite: !favouriteFirst)])
        try await deferFulfillment(context.$viewState) {
            $0.pendingTagRoomIDs.isEmpty && $0.sections.pinned.map(\.id) == (!favouriteFirst ? ["1"] : [])
        }.fulfill()
    }
    
    @Test("Leaving a room shows a confirmation alert for that room")
    func leaveRoomAlert() async throws {
        setupViewModel()
        
        let mockRoomID = "1"
        
        clientProxy.roomForIdentifierClosure = { _ in .joined(JoinedRoomProxyMock(.init(id: mockRoomID, name: "Some room"))) }
        
        let deferred = deferFulfillment(context.$viewState) { value in
            value.bindings.leaveRoomAlertItem != nil
        }
        
        context.send(viewAction: .leaveRoom(roomIdentifier: mockRoomID))
        
        try await deferred.fulfill()
        
        #expect(context.leaveRoomAlertItem?.roomID == mockRoomID)
    }
    
    @Test("Failing to leave a room shows an error alert")
    func leaveRoomError() async throws {
        setupViewModel()
        
        let mockRoomID = "1"
        let room = JoinedRoomProxyMock(.init(id: mockRoomID, name: "Some room"))
        room.leaveRoomClosure = { .failure(.sdkError(ClientProxyMockError.generic)) }
        
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        
        let deferred = deferFulfillment(context.$viewState) { value in
            value.bindings.alertInfo != nil
        }
        
        context.send(viewAction: .confirmLeaveRoom(roomIdentifier: mockRoomID))
        
        try await deferred.fulfill()
        
        #expect(context.alertInfo != nil)
    }
    
    @Test("Leaving a room reports it as left without showing an alert")
    func leaveRoomSuccess() async throws {
        setupViewModel()
        
        let mockRoomID = "1"
        
        let room = JoinedRoomProxyMock(.init(id: mockRoomID, name: "Some room"))
        room.leaveRoomClosure = { .success(()) }
        
        clientProxy.roomForIdentifierClosure = { _ in .joined(room) }
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            if case .roomLeft(let roomIdentifier) = action {
                return roomIdentifier == mockRoomID
            }
            return false
        }
        
        context.send(viewAction: .confirmLeaveRoom(roomIdentifier: mockRoomID))
        try await deferred.fulfill()
        #expect(context.alertInfo == nil)
    }
    
    @Test("Showing a room's details asks to present them")
    func showRoomDetails() async {
        setupViewModel()
        
        let mockRoomID = "1"
        var correctResult = false
        viewModel.actions
            .sink { action in
                switch action {
                case .presentRoomDetails(let roomIdentifier):
                    correctResult = roomIdentifier == mockRoomID
                default:
                    break
                }
            }
            .store(in: &cancellables)
        context.send(viewAction: .showRoomDetails(roomIdentifier: mockRoomID))
        await Task.yield()
        #expect(context.alertInfo == nil)
        #expect(correctResult)
    }
    
    @Test("The people filter only lists direct chats")
    func filters() async throws {
        setupViewModel()
        
        context.filtersState.activateFilter(.people)
        try await Task.sleep(for: .milliseconds(100))
        #expect(roomSummaryProvider.roomListPublisher.value.count == 2)
        #expect(roomSummaryProvider.roomListPublisher.value.first?.name == "Foundation and Earth")
    }
    
    @Test("Searching only lists the rooms whose names match the query")
    func search() async throws {
        setupViewModel()
        
        context.isSearchFieldFocused = true
        context.searchQuery = "lude to Found"
        try await Task.sleep(for: .milliseconds(100))
        #expect(roomSummaryProvider.roomListPublisher.value.first?.name == "Prelude to Foundation")
        #expect(roomSummaryProvider.roomListPublisher.value.count == 1)
    }
    
    @Test("Filters without any match show the empty state, unless searching")
    func filtersEmptyState() async throws {
        setupViewModel()
        
        context.filtersState.activateFilter(.people)
        context.filtersState.activateFilter(.favourites)
        try await Task.sleep(for: .milliseconds(100))
        #expect(context.viewState.shouldShowEmptyFilterState)
        context.isSearchFieldFocused = true
        #expect(!context.viewState.shouldShowEmptyFilterState)
    }
    
    @Test("The set up recovery banner shows while recovery is disabled and hides once it's enabled")
    func setUpRecoveryBannerState() async throws {
        // Given a view model without a visible security banner.
        let securityStateStateSubject = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: .verified, recoveryState: .unknown))
        setupViewModel(securityStatePublisher: securityStateStateSubject.asCurrentValuePublisher())
        #expect(context.viewState.securityBannerMode == .none)
        
        // When the recovery state comes through as disabled.
        var deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .show(.setUpRecovery) }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .disabled))
        
        // Then the banner should be shown to set up recovery.
        try await deferred.fulfill()
        
        // When the recovery is enabled.
        deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .none }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .enabled))
        
        // Then the banner should no longer be shown.
        try await deferred.fulfill()
    }
    
    @Test("A dismissed set up recovery banner stays hidden when recovery is reported as disabled again")
    func dismissSetUpRecoveryBannerState() async throws {
        // Given a view model with the setup recovery banner shown.
        let securityStateStateSubject = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: .verified, recoveryState: .unknown))
        setupViewModel(securityStatePublisher: securityStateStateSubject.asCurrentValuePublisher())
        var deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .show(.setUpRecovery) }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
        
        // When the banner is dismissed.
        deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .dismissed }
        context.send(viewAction: .skipRecoveryKeyConfirmation)
        
        // Then the banner should no longer be shown.
        try await deferred.fulfill()
        
        // And when the recovery state comes through a second time the banner should still not be shown.
        let failure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.securityBannerMode != .dismissed }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await failure.fulfill()
    }
    
    @Test("The out of sync recovery banner shows while recovery is incomplete and hides once it's enabled")
    func outOfSyncRecoveryBannerState() async throws {
        // Given a view model without a visible security banner.
        let securityStateStateSubject = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: .verified, recoveryState: .unknown))
        setupViewModel(securityStatePublisher: securityStateStateSubject.asCurrentValuePublisher())
        #expect(context.viewState.securityBannerMode == .none)
        
        // When the recovery state comes through as incomplete.
        var deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .show(.recoveryOutOfSync) }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .incomplete))
        
        // Then the banner should be shown for out of sync recovery.
        try await deferred.fulfill()
        
        // When the recovery is enabled.
        deferred = deferFulfillment(context.$viewState) { $0.securityBannerMode == .none }
        securityStateStateSubject.send(.init(verificationState: .verified, recoveryState: .enabled))
        
        // Then the banner should no longer be shown.
        try await deferred.fulfill()
    }
    
    @Test("The set up recovery banner starts creating the recovery key")
    func setUpRecovery() async throws {
        setupViewModel()
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .presentRecoveryKeyScreen }
        context.send(viewAction: .setupRecovery)
        try await deferred.fulfill()
    }
    
    @Test("The out of sync banner asks for the recovery key")
    func confirmRecoveryKey() async throws {
        setupViewModel()
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .presentRecoveryKeyScreen }
        context.send(viewAction: .confirmRecoveryKey)
        try await deferred.fulfill()
    }
    
    @Test("Invites show an unread dot until they've been seen")
    func inviteUnreadBadge() async throws {
        setupViewModel(invites: .rooms)
        var invites = context.viewState.rooms.invites
        #expect(invites.count == 2)
        
        for invite in invites {
            #expect(invite.badges.isDotShown)
        }
        
        let deferred = deferFulfillment(context.$viewState) { state in
            state.rooms.contains { room in
                room.roomID == invites[0].roomID && room.badges.isDotShown == false
            }
        }
        userSettings.account.seenInvites = Set(invites.compactMap(\.roomID))
        try await deferred.fulfill()
        invites = context.viewState.rooms.invites
        
        for invite in invites {
            #expect(!invite.badges.isDotShown)
        }
    }
    
    @Test("Accepting an invite presents the room and forgets that it was seen")
    func acceptInvite() async throws {
        setupViewModel(invites: .rooms)
        
        let invitedRoomIDs = context.viewState.rooms.invites.compactMap(\.roomID)
        userSettings.account.seenInvites = Set(invitedRoomIDs)
        #expect(invitedRoomIDs.count == 2)
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .presentRoom(roomIdentifier: invitedRoomIDs[0]) }
        context.send(viewAction: .acceptInvite(roomIdentifier: invitedRoomIDs[0]))
        try await deferred.fulfill()
        
        #expect(userSettings.account.seenInvites == [invitedRoomIDs[1]])
        #expect(!notificationService.removeDeliveredMessageNotificationsForCalled, "The notification will be dismissed when opening the room.")
    }
    
    @Test("Accepting a space invite presents the space and forgets that it was seen")
    func acceptSpaceInvite() async throws {
        setupViewModel(invites: .spaces)
        
        let invitedRoomIDs = context.viewState.rooms.invites.compactMap(\.roomID)
        userSettings.account.seenInvites = Set(invitedRoomIDs)
        #expect(invitedRoomIDs.count == 2)
        
        let deferred = deferFulfillment(viewModel.actions) {
            $0 == .presentSpace(SpaceRoomListProxyMock(.init(spaceServiceRoom: SpaceServiceRoom.mock(id: invitedRoomIDs[0], isSpace: true))))
        }
        context.send(viewAction: .acceptInvite(roomIdentifier: invitedRoomIDs[0]))
        try await deferred.fulfill()
        
        #expect(userSettings.account.seenInvites == [invitedRoomIDs[1]])
        #expect(!notificationService.removeDeliveredMessageNotificationsForCalled, "The notification will be dismissed when opening the room.")
    }
    
    @Test("Declining an invite rejects it, forgets that it was seen and removes its notifications")
    func declineInvite() async throws {
        setupViewModel(invites: .rooms)
        let invitedRoomIDs = context.viewState.rooms.invites.compactMap(\.roomID)
        userSettings.account.seenInvites = Set(invitedRoomIDs)
        #expect(invitedRoomIDs.count == 2)
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil }
        context.send(viewAction: .declineInvite(roomIdentifier: invitedRoomIDs[0]))
        try await deferred.fulfill()
        
        var rejectCalled = false
        clientProxy.roomForIdentifierClosure = { _ in
            let roomProxy = InvitedRoomProxyMock(.init())
            roomProxy.rejectInvitationClosure = {
                rejectCalled = true
                return .success(())
            }
            
            return .invited(roomProxy)
        }
        context.viewState.bindings.alertInfo?.verticalButtons?[0].action?()
        
        // Wait for the async action to complete
        try await Task.sleep(for: .milliseconds(100))
        #expect(rejectCalled)
        
        #expect(userSettings.account.seenInvites == [invitedRoomIDs[1]])
        #expect(notificationService.removeDeliveredMessageNotificationsForCalled)
        #expect(notificationService.removeDeliveredMessageNotificationsForReceivedInvocations == [invitedRoomIDs[0]])
    }
    
    @Test("Declining and blocking an invite asks to present the decline and block screen")
    func declineAndBlockInvite() async throws {
        setupViewModel(invites: .rooms)
        let invitedRoomIDs = context.viewState.rooms.invites.compactMap(\.roomID)
        userSettings.account.seenInvites = Set(invitedRoomIDs)
        #expect(invitedRoomIDs.count == 2)
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.alertInfo != nil }
        context.send(viewAction: .declineInvite(roomIdentifier: invitedRoomIDs[0]))
        try await deferred.fulfill()
        
        let deferredAction = deferFulfillment(viewModel.actions) { $0 == .presentDeclineAndBlock(userID: RoomMemberProxyMock.mockCharlie.userID, roomID: invitedRoomIDs[0]) }
        context.viewState.bindings.alertInfo?.secondaryButton?.action?()
        try await deferredAction.fulfill()
    }
    
    @Test("The new sound banner shows until it's dismissed")
    func newSoundBanner() {
        userSettings.app.hasSeenNewSoundBanner = false
        
        setupViewModel()
        #expect(context.viewState.shouldShowBanner)
        #expect(context.viewState.shouldShowNewSoundBanner)
        
        context.send(viewAction: .dismissNewSoundBanner)
        #expect(!context.viewState.shouldShowBanner)
        #expect(!context.viewState.shouldShowNewSoundBanner)
        #expect(userSettings.app.hasSeenNewSoundBanner)
    }
    
    @Test("The multi-account announcement is presented when the screen appears and marked as seen once shown")
    func multiAccountAnnouncement() async throws {
        userSettings.app.multiAccountEnabled = true
        setupViewModel()
        
        // Arming it after the view model exists (Developer options) doesn't present it on its own.
        userSettings.app.hasSeenMultiAccountAnnouncement = false
        let deferredFailure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        try await deferredFailure.fulfill()
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
        #expect(!userSettings.app.hasSeenMultiAccountAnnouncement)
        
        context.send(viewAction: .multiAccountAnnouncementAppeared)
        #expect(userSettings.app.hasSeenMultiAccountAnnouncement)
        #expect(context.viewState.bindings.isPresentingMultiAccountAnnouncement)
        
        // A swipe down dismisses it without any of the announcement's actions.
        context.isPresentingMultiAccountAnnouncement = false
        let deferredReappearance = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferredReappearance.fulfill()
    }
    
    @Test("The multi-account announcement's close button dismisses it")
    func multiAccountAnnouncementDismiss() async throws {
        userSettings.app.multiAccountEnabled = true
        userSettings.app.hasSeenMultiAccountAnnouncement = false
        setupViewModel()
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
        
        context.send(viewAction: .dismissMultiAccountAnnouncement)
        #expect(!context.viewState.bindings.isPresentingMultiAccountAnnouncement)
    }
    
    @Test("The multi-account announcement's add account button dismisses it and starts the add account flow")
    func multiAccountAnnouncementAddAccount() async throws {
        userSettings.app.multiAccountEnabled = true
        userSettings.app.hasSeenMultiAccountAnnouncement = false
        setupViewModel()
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
        
        let deferredAction = deferFulfillment(viewModel.actions) { $0 == .addAccount }
        context.send(viewAction: .addAccount)
        try await deferredAction.fulfill()
        #expect(!context.viewState.bindings.isPresentingMultiAccountAnnouncement)
    }
    
    @Test("The multi-account announcement stays hidden without the flag, once seen, or until the session is verified", arguments: MultiAccountAnnouncementHiddenCase.allCases)
    func multiAccountAnnouncementHidden(_ hiddenCase: MultiAccountAnnouncementHiddenCase) async throws {
        userSettings.app.multiAccountEnabled = hiddenCase != .flagOff
        userSettings.app.hasSeenMultiAccountAnnouncement = hiddenCase == .alreadySeen
        let verificationState: SessionVerificationState = switch hiddenCase {
        case .unverified: .unverified
        case .unknownVerificationState: .unknown
        case .flagOff, .alreadySeen: .verified
        }
        let securityStateSubject = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: verificationState, recoveryState: .enabled))
        setupViewModel(securityStatePublisher: securityStateSubject.asCurrentValuePublisher())
        
        let deferred = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
        #expect(userSettings.app.hasSeenMultiAccountAnnouncement == (hiddenCase == .alreadySeen))
    }
    
    @Test("The multi-account announcement is presented on the next appearance once the session is verified")
    func multiAccountAnnouncementAfterVerification() async throws {
        userSettings.app.multiAccountEnabled = true
        userSettings.app.hasSeenMultiAccountAnnouncement = false
        let securityStateSubject = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: .unverified, recoveryState: .enabled))
        setupViewModel(securityStatePublisher: securityStateSubject.asCurrentValuePublisher())
        
        let deferredFailure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferredFailure.fulfill()
        
        // Becoming verified doesn't present it on its own…
        securityStateSubject.send(.init(verificationState: .verified, recoveryState: .enabled))
        let deferredVerifiedFailure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        try await deferredVerifiedFailure.fulfill()
        
        // …the room list appearing again does, e.g. once the identity confirmation cover is dismissed.
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
    }
    
    @Test("The multi-account announcement is marked as seen without being presented when there are several accounts")
    func multiAccountAnnouncementWithSeveralAccounts() async throws {
        userSettings.app.multiAccountEnabled = true
        userSettings.app.hasSeenMultiAccountAnnouncement = false
        setupViewModel(otherAccountUserIDs: ["@other:client.com"])
        
        let deferred = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.bindings.isPresentingMultiAccountAnnouncement }
        context.send(viewAction: .screenAppeared)
        try await deferred.fulfill()
        
        #expect(userSettings.app.hasSeenMultiAccountAnnouncement)
    }
    
    // MARK: - Helpers
    
    enum InviteType { case rooms, spaces }
    
    enum MultiAccountAnnouncementHiddenCase: CaseIterable { case flagOff, alreadySeen, unverified, unknownVerificationState }
    
    @Test("The room list mode is set synchronously when the rooms are already loaded")
    func roomListModeWarmLaunch() {
        setupViewModel()
        
        // No awaiting, the mode must not need the subscription's async delivery.
        #expect(context.viewState.roomListMode == .rooms)
    }
    
    @Test("The room list shows skeletons until the rooms have been published")
    func roomListModeSkeletons() async throws {
        let (roomListSubject, stateSubject) = setupViewModelWithManualProvider()
        
        #expect(context.viewState.roomListMode == .skeletons)
        
        // The provider reports loaded before the first summaries have been published.
        let failure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.roomListMode != .skeletons }
        stateSubject.send(.loaded(totalNumberOfRooms: 8))
        try await failure.fulfill()
        
        let deferred = deferFulfillment(context.$viewState) { $0.roomListMode == .rooms }
        roomListSubject.send(.mockRooms)
        try await deferred.fulfill()
    }
    
    @Test("An empty filtered room list doesn't keep showing skeletons")
    func roomListModeEmptyFilter() async throws {
        let (roomListSubject, stateSubject) = setupViewModelWithManualProvider()
        #expect(context.viewState.roomListMode == .skeletons)
        
        // A filter is active before anything has published and the filtered list is loaded but empty.
        context.filtersState.activateFilter(.people)
        let deferred = deferFulfillment(context.$viewState) { $0.roomListMode == .rooms }
        roomListSubject.send([])
        stateSubject.send(.loaded(totalNumberOfRooms: 8))
        try await deferred.fulfill()
    }
    
    @Test("A loaded room list goes straight to the cached rooms once they're published")
    func roomListModeCachedRooms() async throws {
        let (roomListSubject, _) = setupViewModelWithManualProvider(state: .loaded(totalNumberOfRooms: 8))
        #expect(context.viewState.roomListMode == .awaitingCachedRooms)
        
        let deferred = deferFulfillment(context.$viewState) { $0.roomListMode == .rooms }
        roomListSubject.send(.mockRooms)
        try await deferred.fulfill()
    }
    
    @Test("Full-index pins appear once and a local move survives the current page")
    func pagedPins() async throws {
        let first = RoomSummary.mock(id: "one", name: "One", isFavourite: true)
        let second = RoomSummary.mock(id: "two", name: "Two", isFavourite: true)
        let inbox = RoomSummaryProviderMock(.init(state: .loaded([first, .mock(id: "three", name: "Three")])))
        let index = RoomSummaryProviderMock(.init(state: .loaded([first, second, .mock(id: "left", name: "Left", isJoined: false, isFavourite: true)])))
        setupViewModel(roomSummaryProvider: inbox, staticRoomSummaryProvider: index)
        try await deferFulfillment(context.$viewState) { $0.sections.pinned.count == 2 }.fulfill()
        #expect(context.viewState.sections.pinned.map(\.id) == ["one", "two"])
        #expect(context.viewState.sections.unpinned.map(\.id) == ["three"])
        context.send(viewAction: .movePin("two", to: "one"))
        #expect(context.viewState.sections.pinned.map(\.id) == ["two", "one"])
        #expect(userSettings.account.pinnedRoomOrder == ["two", "one"])
    }
    
    @Test("Only the current, visible and opted-in Home window presents typing")
    func visibleTyping() async throws {
        let service = InboxTypingServiceMock(typing: ["one", "another"])
        let inbox = ViewportProvider()
        userSettings.account.sharePresence = true
        let unlocked = CurrentValueSubject<Bool, Never>(true)
        setupViewModel(roomSummaryProvider: inbox, typing: service, uncovered: unlocked)
        let viewport = context.viewState.typing
        context.send(viewAction: .roomVisibilityChanged(id: "one", pinned: false, visible: true))
        #expect(service.viewports.isEmpty)
        context.send(viewAction: .screenAppeared)
        #expect(service.viewports.isEmpty)
        context.send(viewAction: .sceneActive(true))
        #expect(Array(service.viewports.values) == [["one"]])
        context.send(viewAction: .sceneActive(false))
        #expect(viewport.typingIDs.isEmpty)
        #expect(service.viewports.isEmpty)
        unlocked.send(false)
        context.send(viewAction: .sceneActive(true))
        #expect(viewport.typingIDs.isEmpty)
        #expect(service.viewports.isEmpty)
        unlocked.send(true)
        #expect(Array(service.viewports.values) == [["one"]])
        #expect(viewport.typingIDs == ["one"])
        userSettings.account.sharePresence = false
        #expect(viewport.typingIDs.isEmpty)
        #expect(service.viewports.isEmpty)
        service.typing.send(["one"])
        #expect(viewport.typingIDs.isEmpty)
        userSettings.account.sharePresence = true
        #expect(viewport.typingIDs == ["one"])
        context.isSearchFieldFocused = true
        #expect(viewport.typingIDs.isEmpty)
        #expect(service.viewports.isEmpty)
        try await deferFulfillment(context.$viewState) { $0.rooms.isEmpty }.fulfill()
        context.isSearchFieldFocused = false
        try await deferFulfillment(context.$viewState) { !$0.rooms.isEmpty }.fulfill()
        #expect(viewport.typingIDs == ["one"])
        context.send(viewAction: .screenDisappeared)
        #expect(viewport.typingIDs.isEmpty)
        #expect(service.viewports.isEmpty)
        #expect(inbox.ids == ["one"])
    }
    
    @Test("An invite can keep the same viewport position without retaining a typing listener")
    func typingMembership() async throws {
        let service = InboxTypingServiceMock()
        let invite = try #require([RoomSummary].mockInvites.first)
        let joined = RoomSummary.mock(id: invite.id, name: "Joined")
        let page = CurrentValueSubject<[RoomSummary], Never>([joined])
        let provider = RoomSummaryProviderMock(.init(state: .loaded([joined])))
        provider.roomListPublisher = page.asCurrentValuePublisher()
        userSettings.account.sharePresence = true
        setupViewModel(roomSummaryProvider: provider, typing: service, uncovered: .init(true))
        context.send(viewAction: .screenAppeared)
        context.send(viewAction: .sceneActive(true))
        context.send(viewAction: .roomVisibilityChanged(id: invite.id, pinned: false, visible: true))
        service.typing.send([invite.id])
        #expect(context.viewState.typing.typingIDs == [invite.id])
        page.send([invite])
        try await deferFulfillment(context.$viewState) { $0.rooms.first?.isSelectable == false }.fulfill()
        #expect(service.viewports.isEmpty)
        #expect(context.viewState.typing.typingIDs.isEmpty)
        service.typing.send([])
        page.send([joined])
        try await deferFulfillment(context.$viewState) { $0.rooms.first?.isSelectable == true }.fulfill()
        #expect(Array(service.viewports.values) == [[invite.id]])
        #expect(context.viewState.typing.typingIDs.isEmpty)
    }
    
    @Test("Typing dots never replace draft text, pending sends or failed message feedback")
    func typingPrecedence() {
        let service = InboxTypingServiceMock(typing: ["one"])
        let viewport = InboxTypingViewport()
        viewport.connect(service)
        viewport.isAllowed = true
        viewport.sceneActive = true
        viewport.isVisible = true
        viewport.updateVisibleIDs(["one"])
        let summary = RoomSummary.mock(id: "one", name: "Chat")
        var room = HomeScreenRoom(summary: summary)
        #expect(viewport.showsIndicator(for: room))
        room.draft = .init(plainText: "Draft", kind: .message)
        #expect(!viewport.showsIndicator(for: room))
        for pending in [RoomSummary.LastMessageState.sending, .failed] {
            let message = RoomSummary.mock(id: "one", name: "Chat", lastMessageState: pending)
            #expect(!viewport.showsIndicator(for: HomeScreenRoom(summary: message)))
        }
    }
    
    @Test("Focusing an empty search clears exact subscriptions and returning restores visible rows")
    func emptySearchViewport() async throws {
        let inbox = ViewportProvider()
        setupViewModel(roomSummaryProvider: inbox)
        #expect(inbox.ids.isEmpty)
        context.send(viewAction: .roomVisibilityChanged(id: "one", pinned: false, visible: true))
        #expect(inbox.ids == ["one"])
        #expect(inbox.range == 0..<1)
        context.isSearchFieldFocused = true
        #expect(inbox.ids.isEmpty)
        #expect(inbox.range == nil)
        try await deferFulfillment(context.$viewState) { $0.rooms.isEmpty }.fulfill()
        context.isSearchFieldFocused = false
        try await deferFulfillment(context.$viewState) { !$0.rooms.isEmpty }.fulfill()
        #expect(inbox.ids == ["one"])
        #expect(inbox.range == 0..<1)
    }
    
    @Test("An invite takes precedence over a stale full-index pin in either publication order", arguments: [true, false])
    func retainedPinOnInvite(indexFirst: Bool) async throws {
        var invite = try #require([RoomSummary].mockInvites.first)
        invite.isFavourite = true
        let pin = RoomSummary.mock(id: invite.id, name: "Joined", isFavourite: true)
        let page = CurrentValueSubject<[RoomSummary], Never>([pin])
        let summaries = CurrentValueSubject<[RoomSummary], Never>([pin])
        let inbox = RoomSummaryProviderMock(.init(state: .loaded([pin])))
        inbox.roomListPublisher = page.asCurrentValuePublisher()
        let index = RoomSummaryProviderMock(.init(state: .loaded([pin])))
        index.roomListPublisher = summaries.asCurrentValuePublisher()
        setupViewModel(roomSummaryProvider: inbox, staticRoomSummaryProvider: index)
        #expect(context.viewState.sections.pinned.map(\.id) == [pin.id])
        let marker = RoomSummary.mock(id: "marker", name: "Marker", isFavourite: true)
        if indexFirst {
            summaries.send([invite, marker])
            try await deferFulfillment(context.$viewState) { $0.sections.pinned.map(\.id) == [pin.id, marker.id] }.fulfill()
        }
        page.send([invite])
        try await deferFulfillment(context.$viewState) { !$0.sections.unpinned.invites.isEmpty }.fulfill()
        #expect(!context.viewState.sections.pinned.contains { $0.id == invite.id })
        if !indexFirst {
            summaries.send([invite, marker])
            try await deferFulfillment(context.$viewState) { $0.sections.pinned.map(\.id) == [marker.id] }.fulfill()
        }
        #expect(context.viewState.sections.unpinned.map(\.id) == [invite.id])
        #expect(context.viewState.sections.pinned.map(\.id) == [marker.id])
    }
    
    @Test("Returning from a filter reads the latest index after a remote pin change")
    func changedPinsWhileFiltered() async throws {
        let pin = RoomSummary.mock(id: "old", name: "Old", isFavourite: true)
        let summaries = CurrentValueSubject<[RoomSummary], Never>([pin])
        let index = RoomSummaryProviderMock(.init(state: .loaded([pin])))
        index.roomListPublisher = summaries.asCurrentValuePublisher()
        let inbox = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "regular", name: "Regular")])))
        setupViewModel(roomSummaryProvider: inbox, staticRoomSummaryProvider: index)
        try await deferFulfillment(context.$viewState) { $0.sections.pinned.map(\.id) == ["old"] }.fulfill()
        context.filtersState.activateFilter(.people)
        try await deferFulfillment(context.$viewState) { !$0.usesPinGrid && $0.sections.pinned.isEmpty }.fulfill()
        summaries.send([.mock(id: "new", name: "New", isFavourite: true)])
        context.filtersState.deactivateFilter(.people)
        try await deferFulfillment(context.$viewState) { $0.usesPinGrid && $0.sections.pinned.map(\.id) == ["new"] }.fulfill()
    }
    
    @Test("Search, active filters and the inbox preference switch to the normal list")
    func gridVisibility() {
        setupViewModel()
        #expect(context.viewState.usesPinGrid)
        context.isSearchFieldFocused = true
        #expect(!context.viewState.usesPinGrid)
        context.isSearchFieldFocused = false
        context.filtersState.activateFilter(.favourites)
        #expect(!context.viewState.usesPinGrid)
        context.filtersState.deactivateFilter(.favourites)
        #expect(context.viewState.usesPinGrid)
        userSettings.app.inboxPreferences.showsPinnedChats = false
        #expect(!context.viewState.usesPinGrid)
    }
    
    @Test("An inbox containing only low priority chats exposes its filters on launch")
    func lowPriorityOnlyInbox() async throws {
        let inbox = RoomSummaryProviderMock(.init(state: .loaded([])))
        inbox.statePublisher = .init(.loaded(totalNumberOfRooms: 1))
        let index = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "quiet", name: "Weekend reading", isLowPriority: true)])))
        setupViewModel(roomSummaryProvider: inbox, staticRoomSummaryProvider: index)
        #expect(context.viewState.rooms.isEmpty)
        try await deferFulfillment(context.$viewState) { $0.shouldShowFilters }.fulfill()
        #expect(context.filtersState.availableFilters.contains(.lowPriority))
    }
    
    @Test("Skeletons are shown when the cached rooms are slow to publish")
    func roomListModeSlowCachedRooms() async throws {
        _ = setupViewModelWithManualProvider(state: .loaded(totalNumberOfRooms: 8))
        #expect(context.viewState.roomListMode == .awaitingCachedRooms)
        
        let deferred = deferFulfillment(context.$viewState) { $0.roomListMode == .skeletons }
        try await deferred.fulfill()
    }
    
    @Test("The room list doesn't return to skeletons when every room is filtered out")
    func roomListModeFilteredOut() async throws {
        let (roomListSubject, stateSubject) = setupViewModelWithManualProvider()
        
        stateSubject.send(.loaded(totalNumberOfRooms: 8))
        let deferred = deferFulfillment(context.$viewState) { $0.roomListMode == .rooms }
        roomListSubject.send(.mockRooms)
        try await deferred.fulfill()
        
        // A filter or a search without matches empties the list, the mode must not regress.
        let failure = deferFailure(context.$viewState, timeout: .milliseconds(300)) { $0.roomListMode != .rooms }
        roomListSubject.send([])
        stateSubject.send(.loaded(totalNumberOfRooms: 9))
        try await failure.fulfill()
    }
}

// MARK: - Inbox selection

extension HomeScreenViewModelTests {
    @Test("Relaunch restores compatible Archive filters in order and returning from a room keeps them")
    func archiveRelaunch() {
        var direct = RoomSummary.mock(id: "a", name: "A", activeMembersCount: 2)
        direct.isDirect = true
        direct.canReplyToPeer = true
        direct.latestMessageDirection = .incoming(senderID: "peer")
        let index = RoomSummaryProviderMock(.init(state: .loaded([direct, .mock(id: "b", name: "B")])))
        let archive = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["a", "b"])))
        setupViewModel(staticRoomSummaryProvider: index, archive: archive)
        #expect(context.viewState.folder == .inbox)
        context.send(viewAction: .showInbox(.folder(.archive)))
        context.filtersState.activateFilter(.unanswered)
        context.filtersState.activateFilter(.people)
        
        setupViewModel(staticRoomSummaryProvider: index, archive: archive)
        #expect(context.viewState.folder == .archive)
        #expect(context.filtersState.activeFilters == [.unanswered, .people])
        #expect(context.viewState.rooms.map(\.id) == ["a"])
        context.send(viewAction: .selectRoom(roomIdentifier: "a"))
        context.send(viewAction: .screenAppeared)
        #expect(context.viewState.folder == .archive)
        #expect(context.filtersState.activeFilters == [.unanswered, .people])
    }
    
    @Test("Weekend, Origin and Unread intersect in either order and restore together", arguments: [false, true])
    func menuIntersection(reversed: Bool) async throws {
        let label = InboxLabel(name: "Weekend", roomIDs: ["match", "read", "other"])
        let labels = InboxLabelStore.inMemory()
        try labels.save(label)
        let origin = ChatNetwork(id: "origin", name: "Origin")
        let rooms = ["match", "read", "other", "outside"].map { id in
            var room = RoomSummary.mock(id: id, name: id)
            room.network = id == "other" ? nil : origin
            room.isMarkedUnread = id != "read"
            return room
        }
        let index = RoomSummaryProviderMock(.init(state: .loaded(rooms)))
        setupViewModel(staticRoomSummaryProvider: index, labels: labels)
        #expect(context.viewState.inboxSelection == SavedInboxFilters())
        var destinations: [InboxDestination] = [.folder(.label(label.id)), .network(origin), .filter(.unreads)]
        if reversed { destinations.reverse() }
        for destination in destinations {
            context.send(viewAction: .showInbox(destination))
        }
        let expected = SavedInboxFilters(folder: .label(label.id), networkID: origin.id, filters: ["unreads"])
        #expect(context.viewState.inboxSelection == expected)
        #expect(context.viewState.rooms.map(\.id) == ["match"])
        let menu = InboxMenuScreenViewState(selection: context.viewState.inboxSelection)
        #expect(menu.isSelected(.folder(.label(label.id))))
        #expect(menu.isSelected(.network(origin)))
        #expect(menu.isSelected(.filter(.unreads)))
        #expect(!menu.isSelected(.folder(.inbox)))
        #expect(!menu.isSelected(.filter(.favourites)))
        #expect(userSettings.account.inboxSelection == expected)
        
        setupViewModel(staticRoomSummaryProvider: index, labels: labels, observeNetworks: true)
        let restored = deferFulfillment(context.$viewState) { $0.inboxSelection == expected }
        try await restored.fulfill()
        #expect(context.viewState.rooms.map(\.id) == ["match"])
        context.filtersState.clearFilters()
        context.send(viewAction: .setNetwork(nil))
        #expect(context.viewState.inboxSelection == SavedInboxFilters(folder: .label(label.id)))
        #expect(context.viewState.rooms.map(\.id) == ["match", "read", "other"])
        context.send(viewAction: .showInbox(.folder(.inbox)))
        #expect(userSettings.account.inboxSelection == SavedInboxFilters())
    }
    
    @Test("Menu toggles remove only the active choice and use protocol IDs")
    func menuToggles() {
        setupViewModel()
        #expect(context.viewState.inboxSelection == SavedInboxFilters())
        context.send(viewAction: .showInbox(.folder(.drafts)))
        context.send(viewAction: .showInbox(.network(.init(id: "one", name: "Origin"))))
        context.filtersState.activateFilter(.unreads)
        context.send(viewAction: .showInbox(.filter(.people)))
        #expect(context.filtersState.activeFilters == [.unreads, .people])
        context.send(viewAction: .showInbox(.filter(.unreads)))
        #expect(context.filtersState.activeFilters == [.people])
        #expect(context.viewState.selectedNetwork?.id == "one")
        context.send(viewAction: .showInbox(.network(.init(id: "one", name: "Renamed"))))
        #expect(context.viewState.inboxSelection == SavedInboxFilters(folder: .drafts, filters: ["people"]))
        context.send(viewAction: .showInbox(.folder(.inbox)))
        #expect(context.viewState.inboxSelection == SavedInboxFilters())
    }
    
    @Test("Menu replaces conflicting categories, skips disabled Low Priority and isolates Invites")
    func menuConflicts() {
        userSettings.app.lowPriorityFilterEnabled = false
        setupViewModel(invites: .rooms)
        #expect(!context.filtersState.isFiltering)
        context.send(viewAction: .showInbox(.filter(.favourites)))
        context.send(viewAction: .showInbox(.filter(.lowPriority)))
        #expect(context.filtersState.activeFilters == [.favourites])
        userSettings.app.lowPriorityFilterEnabled = true
        context.send(viewAction: .showInbox(.filter(.lowPriority)))
        context.filtersState.activateFilter(.unanswered)
        context.filtersState.activateFilter(.people)
        #expect(context.filtersState.activeFilters == [.lowPriority, .unanswered, .people])
        context.send(viewAction: .showInbox(.filter(.rooms)))
        #expect(context.filtersState.activeFilters == [.lowPriority, .rooms])
        context.send(viewAction: .showInbox(.folder(.drafts)))
        context.send(viewAction: .showInbox(.network(.init(id: "one", name: "Origin"))))
        #expect(context.filtersState.joinedOnly)
        context.send(viewAction: .showInbox(.filter(.invites)))
        #expect(context.viewState.inboxSelection == SavedInboxFilters(filters: ["invites"]))
        #expect(!context.filtersState.joinedOnly)
        context.send(viewAction: .showInbox(.folder(.drafts)))
        #expect(context.viewState.inboxSelection == SavedInboxFilters(folder: .drafts))
    }
    
    @Test("A Menu choice leaves a Matrix Space without adopting Space pills or another window's saved folder")
    func spaceMenu() throws {
        let space = SpaceServiceFilter(room: .mock(id: "space", isSpace: true), level: 0, descendants: ["a"])
        setupViewModel(spaceFilters: [space])
        let first = try #require(viewModel)
        first.context.filtersState.activateFilter(.unreads)
        first.context.send(viewAction: .spaceFilters)
        let picker = try #require(first.context.spaceFiltersViewModel)
        picker.context.send(viewAction: .confirm(space))
        first.context.filtersState.activateFilter(.people)
        #expect(first.context.viewState.inboxSelection == nil)
        setupViewModel()
        context.send(viewAction: .showInbox(.folder(.drafts)))
        #expect(context.viewState.folder == .drafts)
        first.context.send(viewAction: .showInbox(.filter(.favourites)))
        #expect(first.context.viewState.inboxSelection == SavedInboxFilters(filters: ["favourites"]))
        #expect(context.viewState.inboxSelection == SavedInboxFilters(folder: .drafts, filters: ["unreads"]))
    }
    
    @Test("A window restores its own pending network after another window changes the account preference")
    func windowRestoration() async throws {
        var room = RoomSummary.mock(id: "chat", name: "Chat")
        room.network = ChatNetwork(id: "origin", name: "Origin")
        let rooms = CurrentValueSubject<[RoomSummary], Never>([])
        let index = RoomSummaryProviderMock(.init())
        index.roomListPublisher = rooms.asCurrentValuePublisher()
        userSettings.account.inboxSelection = .init(networkID: "origin")
        setupViewModel(staticRoomSummaryProvider: index, observeNetworks: true)
        let first = try #require(viewModel)
        #expect(first.context.viewState.selectedNetwork == nil)
        setupViewModel()
        context.send(viewAction: .showInbox(.folder(.drafts)))
        let arrived = deferFulfillment(first.context.$viewState) { !$0.networks.isEmpty }
        rooms.send([room])
        try await arrived.fulfill()
        #expect(first.context.viewState.selectedNetwork == room.network)
        #expect(context.viewState.inboxSelection == SavedInboxFilters(folder: .drafts))
        #expect(userSettings.account.inboxSelection == SavedInboxFilters(folder: .drafts))
    }
    
    @Test("Unknown, disabled and incompatible choices are ignored without rewriting saved intent")
    func unavailableChoices() {
        userSettings.app.lowPriorityFilterEnabled = false
        userSettings.app.mentionsFilterEnabled = false
        let saved = SavedInboxFilters(folder: .archive, filters: ["future", "unanswered", "rooms", "lowPriority", "mentions", "unreads", "invites"])
        userSettings.account.inboxSelection = saved
        setupViewModel()
        #expect(!context.viewState.supportsArchive)
        #expect(context.viewState.folder == .inbox)
        #expect(context.filtersState.activeFilters == [.unanswered, .unreads])
        #expect(userSettings.account.inboxSelection == saved)
    }
    
    @Test("Unreadable labels retain the selected ID until a successful read confirms deletion")
    func labelRelaunch() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let label = InboxLabel(name: "Meetings", roomIDs: ["a"])
        let store = InboxLabelStore(file: url)
        try store.save(label)
        let index = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "a", name: "A")])))
        setupViewModel(staticRoomSummaryProvider: index, labels: store)
        #expect(context.viewState.folder == .inbox)
        context.send(viewAction: .showInbox(.folder(.label(label.id))))
        let data = try Data(contentsOf: url)
        try Data("corrupt".utf8).write(to: url)
        let unreadable = InboxLabelStore(file: url)
        setupViewModel(staticRoomSummaryProvider: index, labels: unreadable)
        #expect(context.viewState.folderNotice == .labelsUnavailable)
        #expect(context.viewState.rooms.isEmpty)
        #expect(userSettings.account.inboxSelection?.folder == .label(label.id))
        try data.write(to: url)
        context.send(viewAction: .reloadLabels)
        #expect(context.viewState.rooms.map(\.id) == ["a"])
        try PropertyListEncoder().encode([InboxLabel]()).write(to: url)
        setupViewModel(staticRoomSummaryProvider: index, labels: InboxLabelStore(file: url))
        #expect(context.viewState.folder == .inbox)
        #expect(userSettings.account.inboxSelection?.folder == .inbox)
    }
    
    @Test("A delayed network matches by ID through a partial index and can be cleared")
    func delayedNetwork() async throws {
        var first = RoomSummary.mock(id: "a", name: "A")
        first.network = ChatNetwork(id: "one", name: "Relay")
        var second = RoomSummary.mock(id: "b", name: "B", isFavourite: true)
        second.network = ChatNetwork(id: "two", name: "Relay")
        let rooms = CurrentValueSubject<[RoomSummary], Never>([])
        let index = RoomSummaryProviderMock(.init())
        index.roomListPublisher = rooms.asCurrentValuePublisher()
        setupViewModel(staticRoomSummaryProvider: index)
        #expect(context.viewState.selectedNetwork == nil)
        context.send(viewAction: .setNetwork(second.network))
        context.filtersState.activateFilter(.favourites)
        setupViewModel(staticRoomSummaryProvider: index, observeNetworks: true)
        #expect(context.viewState.selectedNetwork == nil)
        let partial = deferFulfillment(context.$viewState) { $0.networks.count == 1 }
        rooms.send([first])
        try await partial.fulfill()
        #expect(context.viewState.selectedNetwork == nil)
        #expect(userSettings.account.inboxSelection?.networkID == "two")
        let restored = deferFulfillment(context.$viewState) { $0.selectedNetwork?.id == "two" }
        rooms.send([first, second])
        try await restored.fulfill()
        #expect(context.filtersState.activeFilters == [.favourites])
        #expect(context.viewState.rooms.map(\.id) == ["b"])
        #expect(context.filtersState.joinedOnly)
        context.filtersState.clearFilters()
        context.send(viewAction: .setNetwork(nil))
        #expect(userSettings.account.inboxSelection == SavedInboxFilters())
        setupViewModel(staticRoomSummaryProvider: index)
        #expect(context.viewState.selectedNetwork == nil)
        #expect(!context.filtersState.isFiltering)
    }
    
    @Test("A new Inbox choice cancels a delayed network even when the visible selection is already empty")
    func pendingNetworkReset() async throws {
        var room = RoomSummary.mock(id: "a", name: "A")
        room.network = ChatNetwork(id: "one", name: "Relay")
        let index = RoomSummaryProviderMock(.init(state: .loaded([room])))
        userSettings.account.inboxSelection = .init(networkID: "one")
        setupViewModel(staticRoomSummaryProvider: index, observeNetworks: true)
        #expect(context.viewState.selectedNetwork == nil)
        let arrived = deferFulfillment(context.$viewState) { !$0.networks.isEmpty }
        context.send(viewAction: .showInbox(.folder(.inbox)))
        try await arrived.fulfill()
        #expect(context.viewState.selectedNetwork == nil)
        #expect(userSettings.account.inboxSelection == SavedInboxFilters())
    }
    
    @Test("Showing Invites without a prominent prompt restores a saved filter unless Inbox was chosen")
    func optionalInvites() async throws {
        userSettings.app.prominentInvitesFilterEnabled = true
        userSettings.account.inboxSelection = .init(filters: ["invites"])
        let index = RoomSummaryProviderMock(.init(state: .loaded([])))
        setupViewModel(staticRoomSummaryProvider: index)
        #expect(!context.filtersState.isFiltering)
        let gained = deferFulfillment(context.$viewState) { $0.bindings.filtersState.isFilterActive(.invites) }
        userSettings.app.prominentInvitesFilterEnabled = false
        try await gained.fulfill()
        context.send(viewAction: .showInbox(.folder(.inbox)))
        let disabled = deferFulfillment(context.$viewState) { $0.bindings.filtersState.hasInvites == false }
        userSettings.app.prominentInvitesFilterEnabled = true
        try await disabled.fulfill()
        let enabled = deferFulfillment(context.$viewState) { $0.bindings.filtersState.hasInvites == nil }
        userSettings.app.prominentInvitesFilterEnabled = false
        try await enabled.fulfill()
        #expect(!context.filtersState.isFiltering)
    }
    
    @Test("Restoring Low Priority waits until the initial label snapshot is installed")
    func restoreLabelAndPriority() throws {
        let label = InboxLabel(name: "Evenings", roomIDs: ["a"])
        let store = InboxLabelStore.inMemory()
        try store.save(label)
        userSettings.app.lowPriorityFilterEnabled = true
        userSettings.account.inboxSelection = .init(folder: .label(label.id), filters: ["lowPriority"])
        setupViewModel(labels: store)
        #expect(context.filtersState.isFilterActive(.lowPriority))
        #expect(context.viewState.folder == .label(label.id))
        #expect(userSettings.account.inboxSelection?.folder == .label(label.id))
    }
    
    @Test("Low Priority restoration is consistent across capability changes and launch")
    func restoreLowPriority() {
        userSettings.app.lowPriorityFilterEnabled = true
        setupViewModel()
        context.filtersState.activateFilter(.lowPriority)
        userSettings.app.lowPriorityFilterEnabled = false
        #expect(!context.filtersState.isFiltering)
        #expect(userSettings.account.inboxSelection?.filters == ["lowPriority"])
        let menu = InboxMenuScreenViewState(selection: context.viewState.inboxSelection)
        #expect(!menu.isSelected(.filter(.lowPriority)))
        #expect(menu.isSelected(.folder(.inbox)))
        userSettings.app.lowPriorityFilterEnabled = true
        #expect(context.filtersState.isFilterActive(.lowPriority))
        userSettings.app.lowPriorityFilterEnabled = false
        context.send(viewAction: .showInbox(.folder(.inbox)))
        userSettings.app.lowPriorityFilterEnabled = true
        #expect(!context.filtersState.isFiltering)
        setupViewModel()
        #expect(!context.filtersState.isFiltering)
    }
    
    @Test("Prominent Invites waits for the index and stays cleared after a new choice")
    func delayedInvites() async throws {
        userSettings.app.prominentInvitesFilterEnabled = true
        userSettings.account.inboxSelection = .init(filters: ["invites"])
        let rooms = CurrentValueSubject<[RoomSummary], Never>([])
        let index = RoomSummaryProviderMock(.init())
        index.roomListPublisher = rooms.asCurrentValuePublisher()
        setupViewModel(staticRoomSummaryProvider: index)
        #expect(!context.filtersState.isFiltering)
        let restored = deferFulfillment(context.$viewState) { $0.bindings.filtersState.isFilterActive(.invites) }
        rooms.send(.mockInvites)
        try await restored.fulfill()
        context.filtersState.clearFilters()
        #expect(userSettings.account.inboxSelection == SavedInboxFilters())
        let empty = deferFulfillment(context.$viewState) { $0.bindings.filtersState.hasInvites == false }
        rooms.send([])
        try await empty.fulfill()
        let available = deferFulfillment(context.$viewState) { $0.bindings.filtersState.hasInvites == true }
        rooms.send(.mockInvites)
        try await available.fulfill()
        #expect(!context.filtersState.isFiltering)
    }
    
    @Test("Search and Matrix Space pills stay separate from the saved Inbox")
    func temporarySelection() throws {
        let space = SpaceServiceFilter(room: .mock(id: "space", isSpace: true), level: 0, descendants: ["a"])
        setupViewModel(spaceFilters: [space])
        #expect(!context.filtersState.isFiltering)
        context.filtersState.activateFilter(.unanswered)
        context.isSearchFieldFocused = true
        context.searchQuery = "temporary"
        #expect(userSettings.account.inboxSelection == SavedInboxFilters(filters: ["unanswered"]))
        context.isSearchFieldFocused = false
        context.searchQuery = ""
        context.send(viewAction: .spaceFilters)
        let picker = try #require(context.spaceFiltersViewModel)
        picker.context.send(viewAction: .confirm(space))
        #expect(context.viewState.selectedSpaceFilter == space)
        #expect(!context.filtersState.isFiltering)
        context.filtersState.activateFilter(.rooms)
        #expect(userSettings.account.inboxSelection == SavedInboxFilters(filters: ["unanswered"]))
        context.send(viewAction: .spaceFilters)
        #expect(context.viewState.selectedSpaceFilter == nil)
        #expect(context.filtersState.activeFilters == [.unanswered])
        setupViewModel()
        #expect(context.searchQuery.isEmpty)
        #expect(context.viewState.selectedSpaceFilter == nil)
        #expect(context.filtersState.activeFilters == [.unanswered])
    }
    
    @Test("Drafts selection is local to the account even with a shared backing store")
    func accountSelection() {
        setupViewModel()
        #expect(context.viewState.folder == .inbox)
        context.send(viewAction: .showInbox(.folder(.drafts)))
        let other = userSettings.app.userSettings(for: "@other:example.org")
        #expect(other.account.inboxSelection == nil)
        let original = userSettings.app.userSettings(for: "@me:matrix.org")
        #expect(original.account.inboxSelection?.folder == .drafts)
        setupViewModel()
        #expect(context.viewState.folder == .drafts)
    }
}

extension HomeScreenViewModelTests {
    private func setupViewModelWithManualProvider(state: RoomSummaryProviderState = .notLoaded) -> (CurrentValueSubject<[RoomSummary], Never>, CurrentValueSubject<RoomSummaryProviderState, Never>) {
        let roomListSubject = CurrentValueSubject<[RoomSummary], Never>([])
        let stateSubject = CurrentValueSubject<RoomSummaryProviderState, Never>(state)
        
        let provider = RoomSummaryProviderMock()
        provider.roomListPublisher = roomListSubject.asCurrentValuePublisher()
        provider.statePublisher = stateSubject.asCurrentValuePublisher()
        
        setupViewModel(roomSummaryProvider: provider)
        
        return (roomListSubject, stateSubject)
    }
    
    private func setupViewModel(otherAccountUserIDs: [String] = [],
                                securityStatePublisher: CurrentValuePublisher<SessionSecurityState, Never>? = nil,
                                invites: InviteType? = nil,
                                roomSummaryProvider: RoomSummaryProviderProtocol? = nil,
                                staticRoomSummaryProvider: RoomSummaryProviderMock? = nil,
                                archive: BeeperInboxServiceMock? = nil,
                                typing: InboxTypingServiceMock? = nil,
                                uncovered: CurrentValueSubject<Bool, Never>? = nil,
                                labels: InboxLabelStore = .inMemory(),
                                drafts: ComposerDraftPreviewStore = .init(),
                                observeNetworks: Bool = false,
                                spaceFilters: [SpaceServiceFilter] = []) {
        cancellables.removeAll()
        
        var rooms: [RoomSummary] = .mockRooms
        
        switch invites {
        case .rooms:
            rooms += .mockInvites
        case .spaces:
            rooms += .mockSpaceInvites
        case nil:
            break
        }
        
        self.roomSummaryProvider = roomSummaryProvider ?? RoomSummaryProviderMock(.init(state: .loaded(rooms)))
        
        clientProxy = ClientProxyMock(.init(userID: "@mock:client.com",
                                            roomSummaryProvider: self.roomSummaryProvider))
        
        if let staticRoomSummaryProvider { clientProxy.staticRoomSummaryProvider = staticRoomSummaryProvider }
        clientProxy.beeperInbox = archive
        clientProxy.inboxTyping = typing
        if !spaceFilters.isEmpty { clientProxy.spaceService = SpaceServiceProxyMock(.init(spaceFilters: spaceFilters)) }
        
        clientProxy.joinRoomViaReturnValue = .success(())
        clientProxy.joinRoomAliasReturnValue = .success(())
        
        switch invites {
        case .rooms:
            clientProxy.roomForIdentifierClosure = { roomID in .invited(InvitedRoomProxyMock(.init(id: roomID))) }
        case .spaces:
            clientProxy.roomForIdentifierClosure = { spaceID in .invited(InvitedRoomProxyMock(.init(id: spaceID, isSpace: true))) }
            
            let spaceServiceProxy = SpaceServiceProxyMock(.init())
            spaceServiceProxy.spaceRoomListSpaceIDClosure = { spaceID in
                .success(SpaceRoomListProxyMock(.init(spaceServiceRoom: SpaceServiceRoom.mock(id: spaceID, isSpace: true))))
            }
            clientProxy.spaceService = spaceServiceProxy
        case nil:
            break
        }
        
        notificationService = NotificationServiceMock(.init())
        let userSession = UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings, inboxLabels: labels,
                                                composerDraftPreviews: drafts, notificationService: notificationService))
        if observeNetworks { userSession.inboxNetworks = InboxNetworkCatalog(provider: clientProxy.staticRoomSummaryProvider) }
        if let securityStatePublisher {
            userSession.sessionSecurityStatePublisher = securityStatePublisher
        }
        
        let sessionDetails = [UserSessionDetails(userSession: userSession)] + otherAccountUserIDs.map {
            UserSessionDetails(userProfile: .init(userID: $0), unreadCount: 0, mediaProvider: MediaProviderMock(.init()))
        }
        
        viewModel = HomeScreenViewModel(userSession: userSession,
                                        mainContentVisiblePublisher: uncovered?.asCurrentValuePublisher(),
                                        availableSessionsPublisher: .init(sessionDetails),
                                        selectedRoomPublisher: CurrentValueSubject<String?, Never>(nil).asCurrentValuePublisher(),
                                        analyticsService: analyticsService,
                                        bugReportService: BugReportServiceMock(.init()),
                                        userIndicatorController: UserIndicatorControllerMock())
    }
}

private extension [HomeScreenRoom] {
    var invites: [HomeScreenRoom] {
        filter { room in
            if case .invite = room.type {
                true
            } else {
                false
            }
        }
    }
}

extension HomeScreenViewModelAction: @MainActor @retroactive Equatable {
    public static func == (lhs: HomeScreenViewModelAction, rhs: HomeScreenViewModelAction) -> Bool {
        switch (lhs, rhs) {
        case (.presentRoom(let lhsID), .presentRoom(let rhsID)):
            lhsID == rhsID
        case (.presentRoomDetails(let lhsID), .presentRoomDetails(let rhsID)):
            lhsID == rhsID
        case (.presentReportRoom(let lhsID), .presentReportRoom(let rhsID)):
            lhsID == rhsID
        case (.presentDeclineAndBlock(let lhsUserID, let lhsRoomID), .presentDeclineAndBlock(let rhsUserID, let rhsRoomID)):
            lhsUserID == rhsUserID && lhsRoomID == rhsRoomID
        case (.presentSpace(let lhsSpaceRoomListProxy), .presentSpace(let rhsSpaceRoomListProxy)):
            lhsSpaceRoomListProxy.id == rhsSpaceRoomListProxy.id
        case (.roomLeft(let lhsID), .roomLeft(let rhsID)):
            lhsID == rhsID
        case (.transferOwnership(let lhsID), .transferOwnership(let rhsID)):
            lhsID == rhsID
        case (.presentRecoveryKeyScreen, .presentRecoveryKeyScreen):
            true
        case (.presentEncryptionResetScreen, .presentEncryptionResetScreen):
            true
        case (.presentSettingsScreen, .presentSettingsScreen):
            true
        case (.presentFeedbackScreen, .presentFeedbackScreen):
            true
        case (.presentStartChatScreen, .presentStartChatScreen):
            true
        case (.addAccount, .addAccount):
            true
        default:
            false
        }
    }
}

private final class ViewportProvider: RoomSummaryProviderProtocol, SparseRoomSummaryProvider {
    private let provider = RoomSummaryProviderMock(.init(state: .loaded([.mock(id: "one", name: "One")])))
    var statePublisher: CurrentValuePublisher<RoomSummaryProviderState, Never> { provider.statePublisher }
    var roomListPublisher: CurrentValuePublisher<[RoomSummary], Never> { provider.roomListPublisher }
    private(set) var ids: [String] = []
    private(set) var range: Range<Int>?
    
    func updateVisibleRange(_ range: Range<Int>?, visibleRoomIDs: [String]) {
        self.range = range
        ids = visibleRoomIDs
    }
    
    func updateVisibleRange(_ range: Range<Int>) { Issue.record("Expected exact subscriptions") }
    func setFilter(_ filter: RoomSummaryProviderFilter) { provider.setFilter(filter) }
    func setRoomList(_ roomList: RoomList) { Issue.record("Unexpected room list replacement") }
}

struct InboxPinProjectionTests {
    @Test("Unrelated updates to a 5000-room index emit only the initial pins and the changed tile")
    func largeIndex() async throws {
        var rooms = (0..<5000).map { RoomSummary.mock(id: String($0), name: "Room", isFavourite: $0 == 4999) }
        let index = CurrentValueSubject<[RoomSummary], Never>(rooms)
        let pins = InboxPinProjection.publisher(index: index.asCurrentValuePublisher(), enabled: true, hidesLowPriority: true, showAllActivity: true)
        let emissions = CurrentValueSubject<[[HomeScreenRoom]], Never>([])
        let subscription = pins.sink { emissions.value.append($0) }
        defer { subscription.cancel() }
        try await deferFulfillment(emissions) { $0.count == 1 }.fulfill()
        #expect(emissions.value.first?.map(\.id) == ["4999"])
        for position in 0..<10 {
            rooms[position].name = "Updated"
            index.send(rooms)
        }
        rooms[4999].name = "Changed pin"
        index.send(rooms)
        try await deferFulfillment(emissions) { $0.last?.first?.name == "Changed pin" }.fulfill()
        #expect(emissions.value.count == 2)
    }
}
