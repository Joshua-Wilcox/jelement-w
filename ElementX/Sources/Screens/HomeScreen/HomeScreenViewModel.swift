//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AnalyticsEvents
import Combine
import MatrixRustSDK
import SwiftUI

typealias HomeScreenViewModelType = StateStoreViewModel<HomeScreenViewState, HomeScreenViewAction>

class HomeScreenViewModel: HomeScreenViewModelType, HomeScreenViewModelProtocol {
    private enum ExpectedTags: Equatable {
        case favourite(Bool)
        case lowPriority(Bool)
        
        func matches(_ room: RoomSummary) -> Bool {
            switch self {
            case .favourite(let value): room.isFavourite == value && (!value || !room.isLowPriority)
            case .lowPriority(let value): room.isLowPriority == value && (!value || !room.isFavourite)
            }
        }
    }
    
    private struct PendingTagChange {
        let expected: ExpectedTags
        let id = UUID()
    }
    
    var selectionTask: Task<Void, Never>?
    let selectionAlertID = UUID()
    let userSession: UserSessionProtocol
    private let availableSessionsPublisher: CurrentValuePublisher<[UserSessionDetails], Never>
    private let spaceFilterSubject: CurrentValueSubject<SpaceServiceFilter?, Never>
    private let analyticsService: AnalyticsServiceProtocol
    private let bugReportService: BugReportServiceProtocol
    private let userSettings: UserSettings
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private let roomSummaryProvider: RoomSummaryProviderProtocol?
    private var draftPreviews: [String: ComposerDraftPreview] = [:]
    private var indexedPins: [HomeScreenRoom] = []
    private var hadVisibleRooms = false
    
    private var applyingSelection = false
    private var usingIndex = false
    private var shouldUseIndex: Bool {
        if state.inFolder { return true }
        guard !state.bindings.isSearchFieldFocused, spaceFilterSubject.value == nil else { return false }
        if state.bindings.filtersState.isFilterActive(.unanswered) { return true }
        // Classic sync has the complete index. Rust categories do not include bridged DM overrides.
        guard state.supportsArchive else { return false }
        let filters = state.bindings.filtersState.activeFilters
        return filters.contains(.people) || filters.contains(.rooms) || filters.contains(.unreads)
    }
    
    private var visiblePins = Set<String>()
    private var visibleRows = Set<String>()
    private var pendingTags: [String: PendingTagChange] = [:]
    
    private var actionsSubject: PassthroughSubject<HomeScreenViewModelAction, Never> = .init()
    var actions: AnyPublisher<HomeScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    // swiftlint:disable:next function_body_length
    init(userSession: UserSessionProtocol,
         mainContentVisiblePublisher: CurrentValuePublisher<Bool, Never>? = nil,
         availableSessionsPublisher: CurrentValuePublisher<[UserSessionDetails], Never>,
         selectedRoomPublisher: CurrentValuePublisher<String?, Never>,
         analyticsService: AnalyticsServiceProtocol,
         bugReportService: BugReportServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol) {
        self.userSession = userSession
        self.availableSessionsPublisher = availableSessionsPublisher
        self.analyticsService = analyticsService
        self.bugReportService = bugReportService
        userSettings = userSession.userSettings
        self.userIndicatorController = userIndicatorController
        
        spaceFilterSubject = CurrentValueSubject<SpaceServiceFilter?, Never>(nil)
        
        roomSummaryProvider = userSession.clientProxy.roomSummaryProvider
        
        super.init(initialViewState: .init(userProfile: userSession.clientProxy.userProfilePublisher.value,
                                           bindings: .init(filtersState: .init(userSettings: userSession.userSettings))),
                   mediaProvider: userSession.mediaProvider)
        
        observeActivityPreferences()
        
        if userSettings.app.globalSearchEnabled {
            state.isRoomListSearchEnabled = false
        }
        
        userSession.clientProxy.userProfilePublisher
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.userProfile, on: self)
            .store(in: &cancellables)
        
        userSession.sessionSecurityStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] securityState in
                guard let self else { return }
                
                switch securityState.recoveryState {
                case .disabled:
                    if !state.securityBannerMode.isDismissed {
                        state.securityBannerMode = .show(.setUpRecovery)
                    }
                case .incomplete:
                    state.securityBannerMode = .show(.recoveryOutOfSync)
                default:
                    state.securityBannerMode = .none
                }
            }
            .store(in: &cancellables)
        
        userSession.sessionSecurityStatePublisher
            .receive(on: DispatchQueue.main)
            .filter { state in
                state.verificationState != .unknown
                    && state.recoveryState != .settingUp
                    && state.recoveryState != .unknown
            }
            .sink { [weak self] state in
                guard let self else { return }
                
                self.analyticsService.updateUserProperties(AnalyticsEvent.newVerificationStateUserProperty(verificationState: state.verificationState, recoveryState: state.recoveryState))
                self.analyticsService.trackSessionSecurityState(state)
            }
            .store(in: &cancellables)
        
        userSession.clientProxy.spaceService.spaceFilterPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] filters in
                guard let self else { return }
                
                state.shouldShowSpaceFilters = !filters.isEmpty
                
                if let selectedSpaceFilter = spaceFilterSubject.value,
                   !filters.contains(selectedSpaceFilter) {
                    // Clear the spaces filter if the space has been left.
                    selectSpace(nil)
                }
            }
            .store(in: &cancellables)
        
        selectedRoomPublisher
            .weakAssign(to: \.state.selectedRoomID, on: self)
            .store(in: &cancellables)
        
        userSettings.account.seenInvitesPublisher
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                self?.updateRooms()
            }
            .store(in: &cancellables)
        
        setupInvitesSubscription()
        
        userSettings.app.hasSeenNewSoundBannerPublisher
            .sink { [weak self] hasSeenNewSoundBanner in
                self?.state.shouldShowNewSoundBanner = !hasSeenNewSoundBanner
            }
            .store(in: &cancellables)
        
        userSession.clientProxy.hideInviteAvatarsPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.hideInviteAvatars, on: self)
            .store(in: &cancellables)
        
        bugReportService.lastCrashEventIDSubject
            .compactMap { $0 }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.presentCrashedLastRunAlert()
            }
            .store(in: &cancellables)
        
        Task {
            state.reportRoomEnabled = await userSession.clientProxy.isReportRoomSupported
        }
        
        let isSearchFieldFocused = context.$viewState.map(\.bindings.isSearchFieldFocused)
        let searchQuery = context.$viewState.map(\.bindings.searchQuery)
        let activeFilters = context.$viewState.map(\.bindings.filtersState.activeFilters)
        isSearchFieldFocused
            .combineLatest(searchQuery, activeFilters, spaceFilterSubject)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] isSearchFieldFocused, _, _, _ in
                guard let self else { return }
                // isSearchFieldFocused` is sometimes turning to true after cancelling the search. So to be extra sure we are updating the values correctly we read them directly in the next run loop, and we add a small delay if the value has changed
                let delay = isSearchFieldFocused == self.context.viewState.bindings.isSearchFieldFocused ? 0.0 : 0.05
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self.updateFilter()
                }
            }
            .store(in: &cancellables)
        
        userSettings.app.inboxPreferencesPublisher
            .removeDuplicates()
            .sink { [weak self] preferences in
                self?.state.preferences = preferences
                self?.state.showsPinnedChats = preferences.showsPinnedChats
            }
            .store(in: &cancellables)
        observeFolders()
        if userSettings.account.inboxSelection != nil { restoreInbox() }
        observeNetworks()
        observeFilterSelection()
        if let service = userSession.clientProxy.inboxTyping, let mainContentVisiblePublisher {
            let typing = state.typing
            typing.connect(service)
            userSettings.account.sharePresencePublisher
                .combineLatest(mainContentVisiblePublisher)
                .map { $0 && $1 }
                .removeDuplicates()
                .sink { [weak typing] in typing?.isAllowed = $0 }
                .store(in: &cancellables)
        }
        setupRoomListSubscriptions()
        
        updateRooms()
        
        // Fall back to the skeletons if the cached rooms take too long to publish.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, state.roomListMode == .awaitingCachedRooms else { return }
            state.roomListMode = .skeletons
        }
    }
    
    // MARK: - Public
    
    override func process(viewAction: HomeScreenViewAction) {
        guard allowsDuringSelection(viewAction) else { return }
        switch viewAction {
        case .selection(let action):
            processSelection(action)
        case .selectRoom(let roomIdentifier):
            actionsSubject.send(.presentRoom(roomIdentifier: roomIdentifier))
        case .detachRoom(let roomIdentifier):
            actionsSubject.send(.detachRoom(roomIdentifier: roomIdentifier))
        case .showRoomDetails(let roomIdentifier):
            actionsSubject.send(.presentRoomDetails(roomIdentifier: roomIdentifier))
        case .leaveRoom(let roomIdentifier):
            startLeaveRoomProcess(roomID: roomIdentifier)
        case .confirmLeaveRoom(let roomIdentifier):
            Task { await leaveRoom(roomID: roomIdentifier) }
        case .reportRoom(let roomIdentifier):
            actionsSubject.send(.presentReportRoom(roomIdentifier: roomIdentifier))
        case .showSettings:
            actionsSubject.send(.presentSettingsScreen)
        case .setupRecovery, .confirmRecoveryKey:
            actionsSubject.send(.presentRecoveryKeyScreen)
        case .resetEncryption:
            actionsSubject.send(.presentEncryptionResetScreen)
        case .skipRecoveryKeyConfirmation:
            state.securityBannerMode = .dismissed
        case .dismissNewSoundBanner:
            userSettings.app.hasSeenNewSoundBanner = true
        case .screenAppeared:
            state.typing.isVisible = true
            userSession.inboxLabels.retryLoading()
            // Use a task otherwise the presentation isn't animated.
            Task { presentMultiAccountAnnouncementIfNeeded() }
        case .sceneActive(let active):
            state.typing.sceneActive = active
        case .screenDisappeared:
            state.typing.isVisible = false
        case .multiAccountAnnouncementAppeared:
            MXLog.info("The multi-account announcement has been seen.")
            userSettings.app.hasSeenMultiAccountAnnouncement = true
        case .dismissMultiAccountAnnouncement:
            state.bindings.isPresentingMultiAccountAnnouncement = false
        case .confirmDeleteLabel(let id):
            confirmDeleteLabel(id)
        case .reloadLabels:
            userSession.inboxLabels.retryLoading()
        case .showInbox(let destination):
            showInbox(destination)
        case .setNetwork(let network):
            setNetwork(network)
        case .label(let request):
            actionsSubject.send(.label(request))
        case .toggleLabel(let roomID, let labelID):
            toggleLabel(roomID, labelID: labelID)
        case .archive(let id, let restore):
            guard state.archive.archivedRoomIDs.contains(id) == restore else { return }
            changeArchive(restore ? .restore : .archive, roomID: id)
        case .addAccount:
            state.bindings.isPresentingMultiAccountAnnouncement = false
            actionsSubject.send(.addAccount)
        case .roomVisibilityChanged(let id, let pinned, let visible):
            visibilityChanged(id, pinned: pinned, visible: visible)
        case .movePin(let source, let destination):
            movePin(source, to: destination)
        case .startChat:
            actionsSubject.send(.presentStartChatScreen)
        case .spaceFilters:
            toggleSpaceFilters()
        case .markRoomAsUnread(let roomIdentifier):
            if state.archive.archivedRoomIDs.contains(roomIdentifier) {
                changeArchive(.markUnreadAndRestore, roomID: roomIdentifier)
                return
            }
            performRoomAction(roomIdentifier) { room in
                try await room.flagAsUnread(true).get()
                self.analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuUnreadToggle)
            }
        case .markRoomAsRead(let roomIdentifier):
            performRoomAction(roomIdentifier) { room in
                try await room.flagAsUnread(false).get()
                try Task.checkCancellation()
                try await room.markAsRead(receiptType: self.userSettings.account.sharePresence ? .read : .readPrivate).get()
                self.analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuUnreadToggle)
            }
        case .markRoomAsFavourite(let roomIdentifier, let isFavourite):
            performRoomAction(roomIdentifier, expectedTags: .favourite(isFavourite)) { room in
                try await room.flagAsFavourite(isFavourite).get()
                self.analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuFavouriteToggle)
            }
        case .setMuted(let roomID, let muted):
            setMuted(muted, roomID: roomID)
        case .setLowPriority(let roomID, let isLowPriority):
            performRoomAction(roomID, expectedTags: .lowPriority(isLowPriority)) { room in
                try await room.setLowPriority(isLowPriority).get()
            }
        case .acceptInvite(let roomIdentifier):
            Task {
                await acceptInvite(roomID: roomIdentifier)
            }
        case .declineInvite(let roomIdentifier):
            Task { await showDeclineInviteConfirmationAlert(roomID: roomIdentifier) }
        }
    }
    
    func showLabelConfirmation() {
        userIndicatorController.submitIndicator(UserIndicator(id: UUID().uuidString,
                                                              type: .toast,
                                                              title: UntranslatedL10n.screenRoomlistAddedToLabelIos,
                                                              icon: \.check))
    }
    
    // perphery: ignore - used in release mode
    func presentCrashedLastRunAlert() {
        guard userSettings.account.bugReportRageshakeConfiguration.publisher.value.isEnabled else { return }
        
        // Delay setting the alert otherwise it automatically gets dismissed. Same as the force logout one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            state.bindings.alertInfo = AlertInfo(id: UUID(),
                                                 title: L10n.crashDetectionDialogContent(InfoPlistReader.main.bundleDisplayName),
                                                 primaryButton: .init(title: L10n.actionNo, action: nil),
                                                 secondaryButton: .init(title: L10n.actionYes) { [weak self] in
                                                     self?.actionsSubject.send(.presentFeedbackScreen)
                                                 })
        }
    }
    
    // MARK: - Private
    
    private func toggleSpaceFilters() {
        if spaceFilterSubject.value != nil {
            selectSpace(nil)
        } else {
            state.bindings.spaceFiltersViewModel = ChatsSpaceFiltersScreenViewModel(spaceService: userSession.clientProxy.spaceService,
                                                                                    mediaProvider: userSession.mediaProvider)
            
            state.bindings.spaceFiltersViewModel?.actionsPublisher.sink { [weak self] action in
                guard let self else { return }
                
                switch action {
                case .confirm(let spaceServiceFilter):
                    selectSpace(spaceServiceFilter)
                    state.bindings.spaceFiltersViewModel = nil
                case .cancel:
                    state.bindings.spaceFiltersViewModel = nil
                }
            }
            .store(in: &cancellables)
        }
    }
    
    private func observeActivityPreferences() {
        state.lowPriorityEnabled = userSettings.app.lowPriorityFilterEnabled
        userSettings.app.lowPriorityFilterEnabledPublisher
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                state.lowPriorityEnabled = isEnabled
                if !isEnabled, state.bindings.filtersState.isFilterActive(.lowPriority) {
                    var next = state
                    next.bindings.filtersState.deactivateFilter(.lowPriority)
                    applySelection(next)
                } else if isEnabled, state.selectedSpaceFilter == nil,
                          userSettings.account.inboxSelection?.filters.contains(RoomListFilter.lowPriority.rawValue) == true {
                    restoreInbox()
                } else if usingIndex {
                    updateRooms()
                }
            }
            .store(in: &cancellables)
        
        userSettings.account.showAllRoomListActivityPublisher
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateRooms() }
            .store(in: &cancellables)
    }
    
    private func selectSpace(_ space: SpaceServiceFilter?) {
        cancelSelection()
        spaceFilterSubject.send(space)
        if let space {
            var next = state
            next.selectedSpaceFilter = space
            next.folder = .inbox
            next.selectedNetwork = nil
            next.bindings.filtersState.joinedOnly = false
            next.bindings.filtersState.clearFilters()
            applySelection(next)
        } else {
            restoreInbox()
        }
    }
    
    private func restoreInbox() {
        let selection = userSettings.account.inboxSelection ?? SavedInboxFilters()
        var next = state
        next.selectedSpaceFilter = nil
        next.folder = selection.folder
        if next.folder == .archive, !next.supportsArchive { next.folder = .inbox }
        if case .label(let id) = next.folder, !next.labelReadError, !next.labels.contains(where: { $0.id == id }) {
            showInbox(.folder(.inbox))
            return
        }
        
        next.selectedNetwork = userSession.inboxNetworks.publisher.value.first { $0.id == selection.networkID }
        var filters = next.bindings.filtersState
        filters.clearFilters()
        filters.joinedOnly = next.folder != .inbox || next.selectedNetwork != nil
        if userSettings.app.prominentInvitesFilterEnabled {
            filters.hasInvites = userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher.value.contains { $0.joinRequestType?.isInvite == true }
        }
        for key in selection.filters {
            if let filter = RoomListFilter(rawValue: key), filters.availableFilters.contains(filter),
               filter != .invites || selection.networkID == nil {
                filters.activateFilter(filter)
            }
        }
        next.bindings.filtersState = filters
        applySelection(next)
    }
    
    private func observeFilterSelection() {
        // Pill taps mutate the binding directly. Ignore changes from restoring or replacing the whole selection.
        context.$viewState
            .removeDuplicates { $0.bindings.filtersState.activeFilters == $1.bindings.filtersState.activeFilters }
            .dropFirst()
            .sink { [weak self] next in
                guard let self, !applyingSelection, next.selectedSpaceFilter == nil, !next.bindings.isSearchFieldFocused else { return }
                saveSelection(next)
            }
            .store(in: &cancellables)
    }
    
    private func saveSelection(_ next: HomeScreenViewState) {
        userSettings.account.inboxSelection = SavedInboxFilters(folder: next.folder,
                                                                networkID: next.selectedNetwork?.id,
                                                                filters: next.bindings.filtersState.activeFilters.map(\.rawValue))
    }
    
    private func applySelection(_ next: HomeScreenViewState) {
        applyingSelection = true
        state = next
        applyingSelection = false
        updateFilter()
    }
    
    private func observeNetworks() {
        userSession.inboxNetworks.publisher
            .sink { [weak self] networks in
                guard let self else { return }
                state.networks = networks
                // A partial catalog cannot disprove a saved ID. Recheck intent after every explicit choice.
                guard state.selectedSpaceFilter == nil,
                      let id = state.selectedNetwork?.id ?? userSettings.account.inboxSelection?.networkID,
                      let network = networks.first(where: { $0.id == id }),
                      network != state.selectedNetwork else { return }
                var next = state
                next.selectedNetwork = network
                next.bindings.filtersState.joinedOnly = true
                applySelection(next)
            }
            .store(in: &cancellables)
    }
    
    private func observeFolders() {
        let labels = userSession.inboxLabels
        state.labels = labels.labelsPublisher.value
        state.labelReadError = labels.hasLoadError
        refreshIndexReadiness()
        labels.labelsPublisher.dropFirst().sink { [weak self] labels in
            guard let self else { return }
            state.labels = labels
            state.labelReadError = userSession.inboxLabels.hasLoadError
            if state.labelReadError {
                if case .label = state.folder { updateRooms() }
                return
            }
            guard case .label(let id) = state.folder else { return }
            if labels.contains(where: { $0.id == id }) {
                updateRooms()
            } else {
                showInbox(.folder(.inbox))
            }
        }
        .store(in: &cancellables)
        
        let previews = userSession.composerDraftPreviews.snapshotsPublisher
        draftPreviews = previews.value
        previews.removeDuplicates().dropFirst().sink { [weak self] drafts in
            self?.draftPreviews = drafts
            self?.updateRooms()
        }
        .store(in: &cancellables)
        
        guard let service = userSession.clientProxy.beeperInbox else { return }
        state.supportsArchive = true
        state.archive = service.snapshotPublisher.value
        service.snapshotPublisher.removeDuplicates().dropFirst().sink { [weak self] snapshot in
            guard let self else { return }
            let changed = snapshot.archivedRoomIDs != state.archive.archivedRoomIDs
            state.archive = snapshot
            if changed { updateRooms() }
        }
        .store(in: &cancellables)
    }
    
    private func setNetwork(_ network: ChatNetwork?) {
        cancelSelection()
        guard state.selectedSpaceFilter == nil else { return }
        var next = state
        next.selectedNetwork = network
        next.bindings.filtersState.joinedOnly = next.folder != .inbox || network != nil
        next.bindings.filtersState.deactivateFilter(.invites)
        saveSelection(next)
        applySelection(next)
    }
    
    private func showInbox(_ destination: InboxDestination) {
        if case .folder(.label(let id)) = destination {
            guard !state.labelReadError, state.labels.contains(where: { $0.id == id }) else { return }
        }
        cancelSelection()
        var next = state
        next.bindings.isSearchFieldFocused = false
        next.bindings.searchQuery = ""
        next.bindings.filtersState.clearFilters()
        next.selectedSpaceFilter = nil
        next.selectedNetwork = nil
        switch destination {
        case .folder(let folder):
            next.folder = folder
        case .network(let network):
            next.folder = .inbox
            next.selectedNetwork = network
        case .filter(let filter):
            next.folder = .inbox
            next.bindings.filtersState.activateFilter(filter)
        }
        next.bindings.filtersState.joinedOnly = next.inFolder
        if spaceFilterSubject.value != nil { spaceFilterSubject.send(nil) }
        saveSelection(next)
        applySelection(next)
    }
    
    private func changeArchive(_ action: BeeperInboxAction, roomID: String) {
        guard let service = userSession.clientProxy.beeperInbox,
              !state.archive.busyRoomIDs.contains(roomID),
              !state.pendingTagRoomIDs.contains(roomID),
              state.pendingRoomActions.insert(roomID).inserted else { return }
        Task {
            defer { state.pendingRoomActions.remove(roomID) }
            switch await service.perform(action, roomID: roomID) {
            case .success:
                if case .markUnreadAndRestore = action {
                    analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuUnreadToggle)
                }
            case .failure(.cancelled):
                break
            case .failure(let error):
                let message = switch error {
                case .permissionDenied: UntranslatedL10n.screenRoomlistArchivePermissionIos
                case .rateLimited: UntranslatedL10n.screenRoomlistArchiveRateLimitIos
                case .unreadApplied: UntranslatedL10n.screenRoomlistArchivePartialIos
                case .incomplete, .busy: UntranslatedL10n.screenRoomlistArchiveIncompleteIos
                default: UntranslatedL10n.screenRoomlistArchiveErrorIos
                }
                displayError(message: message)
            }
        }
    }
    
    private func updateFilter() {
        let wasUsingIndex = usingIndex
        usingIndex = shouldUseIndex
        if usingIndex {
            updateRooms()
            return
        }
        if state.shouldHideRoomList {
            roomSummaryProvider?.setFilter(.excludeAll)
        } else if state.bindings.isSearchFieldFocused {
            roomSummaryProvider?.setFilter(.search(query: state.bindings.searchQuery))
        } else if let spaceFilter = spaceFilterSubject.value {
            roomSummaryProvider?.setFilter(.rooms(roomsIDs: spaceFilter.descendants,
                                                  filters: state.bindings.filtersState.activeFilters.set))
        } else {
            roomSummaryProvider?.setFilter(.all(filters: state.bindings.filtersState.activeFilters.set))
        }
        if wasUsingIndex { updateRooms() }
    }
    
    private func refreshIndexReadiness() {
        let index = userSession.clientProxy.staticRoomSummaryProvider
        let ready = index.statePublisher.value.isLoaded && (index.statePublisher.value.totalNumberOfRooms == 0 || !index.roomListPublisher.value.isEmpty)
        if state.indexReady != ready { state.indexReady = ready }
    }
    
    private func setupRoomListSubscriptions() {
        guard let roomSummaryProvider else {
            MXLog.error("Room summary provider unavailable")
            return
        }
        
        roomSummaryProvider.roomListPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !usingIndex else { return }
                updateRooms()
            }
            .store(in: &cancellables)
        
        roomSummaryProvider.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshRoomListMode() }
            .store(in: &cancellables)
        
        userSession.clientProxy.staticRoomSummaryProvider.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshIndexReadiness() }
            .store(in: &cancellables)
        
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] rooms in
                guard let self else { return }
                confirmTagChanges(using: rooms)
                refreshIndexReadiness()
                if usingIndex { updateRooms() }
                if state.rooms.isEmpty, state.roomListMode != .rooms { refreshRoomListMode() }
            }
            .store(in: &cancellables)
        
        let index = userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
        context.$viewState
            .map { ($0.usesPinGrid, $0.lowPriorityEnabled) }
            .removeDuplicates { $0 == $1 }
            .combineLatest(userSettings.account.showAllRoomListActivityPublisher.removeDuplicates())
            .map { options, showAllActivity in
                InboxPinProjection.publisher(index: index, enabled: options.0, hidesLowPriority: options.1, showAllActivity: showAllActivity)
            }
            .switchToLatest()
            .sink { [weak self] pins in
                guard let self else { return }
                indexedPins = pins
                updateSections()
            }
            .store(in: &cancellables)
        
        context.$viewState
            .map { ($0.shouldHideRoomList, $0.usesPinGrid) }
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .sink { [weak self] hidden, usesGrid in self?.updateViewport(hidden: hidden, usesGrid: usesGrid) }
            .store(in: &cancellables)
    }
    
    private func refreshRoomListMode() {
        guard let roomSummaryProvider else { return }
        let hasRooms = state.inFolder || !state.archive.archivedRoomIDs.isEmpty || !state.rooms.isEmpty || (state.usesPinGrid && !state.sections.pinned.isEmpty)
        let hasLowPriorityRooms = !hasRooms && state.lowPriorityEnabled &&
            userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher.value.contains(where: \.isLowPriority)
        updateRoomListMode(with: roomSummaryProvider.statePublisher.value, hasRooms: hasRooms || hasLowPriorityRooms)
    }
    
    private func setupInvitesSubscription() {
        // The main room list is filtered and paginated so the invites are looked up in the static one.
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .combineLatest(userSettings.app.prominentInvitesFilterEnabledPublisher, spaceFilterSubject)
            .map { rooms, isEnabled, spaceFilter -> Bool? in
                guard isEnabled else { return nil }
                return rooms.contains { $0.joinRequestType?.isInvite == true && (spaceFilter?.descendants.contains($0.id) ?? true) }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasInvites in
                guard let self else { return }
                state.bindings.filtersState.hasInvites = hasInvites
                guard hasInvites != false, state.selectedSpaceFilter == nil, !state.bindings.filtersState.isFiltering,
                      let saved = userSettings.account.inboxSelection, saved.folder == .inbox, saved.networkID == nil,
                      saved.filters.contains(RoomListFilter.invites.rawValue) else { return }
                restoreInbox()
            }
            .store(in: &cancellables)
    }
    
    private func updateRoomListMode(with roomSummaryProviderState: RoomSummaryProviderState, hasRooms: Bool) {
        let isFiltering = state.bindings.filtersState.isFiltering || state.selectedSpaceFilter != nil || state.bindings.isSearchFieldFocused
        
        let roomListMode: HomeScreenRoomListMode = if state.inFolder {
            .rooms
        } else if !roomSummaryProviderState.isLoaded {
            .skeletons // Still loading.
        } else if roomSummaryProviderState.totalNumberOfRooms == 0, !state.inFolder, state.archive.archivedRoomIDs.isEmpty {
            .empty // Loaded, there are no rooms at all.
        } else if hasRooms || isFiltering {
            .rooms // Loaded and the summaries have published (or filtered down to nothing).
        } else if state.roomListMode == .skeletons || state.roomListMode == .awaitingCachedRooms {
            state.roomListMode // Loaded but nothing published yet, flipping to .rooms would flash an empty list.
        } else {
            .rooms
        }
        
        guard roomListMode != state.roomListMode else {
            return
        }
        
        if roomListMode == .rooms, state.roomListMode == .skeletons || state.roomListMode == .awaitingCachedRooms {
            analyticsService.signpost.finishTransaction(.cachedRoomList)
        }
        
        state.roomListMode = roomListMode
        
        MXLog.info("Received room summary provider update, setting view room list mode to \"\(state.roomListMode)\"")
        // Delay user profile detail loading until after the initial room list loads
        if roomListMode == .rooms {
            Task {
                await self.userSession.clientProxy.loadUserProfileIfNeeded()
            }
        }
    }
    
    private func updateRooms() {
        guard let roomSummaryProvider else {
            MXLog.error("Room summary provider unavailable")
            return
        }
        
        let seenInvites = userSettings.account.seenInvites
        let showAllActivity = userSettings.account.showAllRoomListActivity
        
        let summaries: [RoomSummary]
        if usingIndex {
            let source = userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher.value
            summaries = state.folder.rooms(in: source,
                                           labels: state.labelReadError ? [] : state.labels,
                                           archive: state.archive,
                                           drafts: draftPreviews,
                                           networkID: state.selectedNetwork?.id,
                                           hidesLowPriority: state.lowPriorityEnabled,
                                           showAllActivity: showAllActivity,
                                           filters: state.bindings.filtersState.activeFilters.set)
        } else {
            summaries = roomSummaryProvider.roomListPublisher.value
        }
        let archived = state.archive.archivedRoomIDs
        let hideArchived = !state.inFolder && !state.bindings.isSearchFieldFocused
        let rooms = summaries.compactMap { summary -> HomeScreenRoom? in
            if hideArchived, summary.isJoined, summary.joinRequestType == nil, archived.contains(summary.id) { return nil }
            var room = HomeScreenRoom(summary: summary, showAllActivity: showAllActivity, seenInvites: seenInvites)
            if room.type == .room { room.draft = draftPreviews[summary.id] }
            return room
        }
        
        updateSections(rooms: rooms)
    }
    
    private func updateSections(rooms: [HomeScreenRoom]? = nil) {
        let usesGrid = state.usesPinGrid
        let saved = usesGrid ? userSettings.account.pinnedRoomOrder : []
        var next = state
        let extraPins = usesGrid ? indexedPins.compactMap { pin -> HomeScreenRoom? in
            guard !state.archive.archivedRoomIDs.contains(pin.id) else { return nil }
            var room = pin
            room.draft = draftPreviews[pin.id]
            return room
        } : []
        if let rooms {
            next.rooms = rooms
            next.sections = InboxRoomSections(rooms, additionalPins: extraPins, order: saved) {
                $0.type == .room && $0.isFavourite
            }
            next.reconcileSelection()
            state = next
        } else {
            next.sections.updatePins(extraPins, order: saved)
            next.reconcileSelection()
            if next.sections.pinned != state.sections.pinned { state = next }
        }
        if usesGrid, !next.sections.pinned.isEmpty {
            let order = InboxPinOrder(saved: saved, current: next.sections.pinned.map(\.id))
            if order.ids != saved { userSettings.account.pinnedRoomOrder = order.ids }
        }
        refreshRoomListMode()
        updateViewport()
    }
    
    private func setMuted(_ muted: Bool, roomID: String) {
        performRoomAction(roomID) { [self] room in
            let settings = userSession.clientProxy.notificationSettings
            let info = room.infoPublisher.value
            let encrypted = info.isEncrypted
            let direct = info.activeMembersCount == 2
            let current = try await settings.getNotificationSettings(roomId: roomID, isEncrypted: encrypted, isOneToOne: direct)
            try Task.checkCancellation()
            guard (current.mode == .mute) != muted else {
                notificationModeChanged(muted: muted, roomID: roomID)
                return
            }
            if muted, !current.isDefault {
                state.bindings.alertInfo = .init(id: UUID(),
                                                 title: UntranslatedL10n.screenRoomlistCustomNotificationsIos,
                                                 message: UntranslatedL10n.screenRoomlistCustomNotificationsDetailIos,
                                                 primaryButton: .init(title: L10n.commonSettings) { [weak self] in
                                                     self?.actionsSubject.send(.presentRoomDetails(roomIdentifier: roomID))
                                                 },
                                                 secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
                return
            }
            if muted {
                try await settings.setNotificationMode(roomId: roomID, mode: .mute)
            } else {
                try await settings.unmuteRoom(roomId: roomID, isEncrypted: encrypted, isOneToOne: direct)
            }
        }
    }
    
    private func notificationModeChanged(muted: Bool, roomID: String) {
        state.bindings.alertInfo = .init(id: UUID(),
                                         title: muted ? UntranslatedL10n.screenRoomlistAlreadyMutedIos : UntranslatedL10n.screenRoomlistAlreadyUnmutedIos,
                                         primaryButton: .init(title: muted ? L10n.commonUnmute : L10n.commonMute) { [weak self] in
                                             self?.setMuted(!muted, roomID: roomID)
                                         },
                                         secondaryButton: .init(title: L10n.actionDone, role: .cancel, action: nil))
    }
    
    private func performRoomAction(_ roomID: String,
                                   expectedTags: ExpectedTags? = nil,
                                   isTagRetry: Bool = false,
                                   action: @escaping (JoinedRoomProxyProtocol) async throws -> Void) {
        guard expectedTags == nil || pendingTags[roomID] == nil || (isTagRetry && pendingTags[roomID]?.expected == expectedTags), state.pendingRoomActions.insert(roomID).inserted else { return }
        Task {
            defer { state.pendingRoomActions.remove(roomID) }
            guard case let .joined(room) = await userSession.clientProxy.roomForIdentifier(roomID) else {
                displayError(message: UntranslatedL10n.screenRoomlistErrorUpdateChat)
                return
            }
            
            do {
                try Task.checkCancellation()
                try await action(room)
                if let expectedTags { trackTagConfirmation(roomID: roomID, expected: expectedTags) }
            } catch is CancellationError {
                return
            } catch RoomProxyError.sdkError(let error) where error is CancellationError {
                return
            } catch {
                MXLog.error("Failed updating inbox state for room \(roomID)")
                displayError(message: UntranslatedL10n.screenRoomlistErrorUpdateChat)
            }
        }
    }
    
    private func trackTagConfirmation(roomID: String, expected: ExpectedTags) {
        if let room = userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher.value.first(where: { $0.id == roomID }),
           expected.matches(room) { return }
        let pending = PendingTagChange(expected: expected)
        pendingTags[roomID] = pending
        state.pendingTagRoomIDs.insert(roomID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, pendingTags[roomID]?.id == pending.id else { return }
            state.bindings.alertInfo = .init(id: UUID(), title: L10n.errorUnknown,
                                             message: UntranslatedL10n.screenRoomlistWaitingForSyncIos,
                                             primaryButton: .init(title: L10n.actionRetry) { [weak self] in self?.retryTagChange(roomID: roomID) },
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
        }
    }
    
    private func confirmTagChanges(using rooms: [RoomSummary]) {
        guard !pendingTags.isEmpty else { return }
        let roomsByID = Dictionary(rooms.map { ($0.id, $0) }) { first, _ in first }
        let confirmed = pendingTags.compactMap { roomID, pending in
            roomsByID[roomID].map { pending.expected.matches($0) } == true ? roomID : nil
        }
        for roomID in confirmed { pendingTags.removeValue(forKey: roomID) }
        if !confirmed.isEmpty { state.pendingTagRoomIDs.subtract(confirmed) }
    }
    
    private func retryTagChange(roomID: String) {
        guard let pending = pendingTags[roomID] else { return }
        performRoomAction(roomID, expectedTags: pending.expected, isTagRetry: true) { room in
            switch pending.expected {
            case .favourite(let value): try await room.flagAsFavourite(value).get()
            case .lowPriority(let value): try await room.setLowPriority(value).get()
            }
        }
    }
    
    private static let leaveRoomLoadingID = "LeaveRoomLoading"
    
    private func startLeaveRoomProcess(roomID: String) {
        Task { [self] in
            defer {
                userIndicatorController.retractIndicatorWithId(Self.leaveRoomLoadingID)
            }
            userIndicatorController.submitIndicator(UserIndicator(id: Self.leaveRoomLoadingID, type: .modal, title: L10n.commonLoading, persistent: true))
            
            guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
                state.bindings.alertInfo = AlertInfo(id: UUID(), title: L10n.errorUnknown)
                return
            }
            
            guard roomProxy.infoPublisher.value.joinedMembersCount > 1 else {
                state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomID,
                                                                       isDM: roomProxy.infoPublisher.value.isDM,
                                                                       state: roomProxy.infoPublisher.value.isPrivate ?? true ? .empty : .public)
                return
            }
            
            if !roomProxy.infoPublisher.value.isDM {
                if case let .success(ownMember) = await roomProxy.getMember(userID: roomProxy.ownUserID),
                   ownMember.role.isOwner {
                    await roomProxy.updateMembers()
                    var isLastOwner = true
                    for member in roomProxy.membersPublisher.value where member.userID != roomProxy.ownUserID && member.membership == .join {
                        if member.role.isOwner {
                            isLastOwner = false
                            break
                        }
                    }
                    
                    if isLastOwner {
                        state.bindings.alertInfo = .init(id: UUID(),
                                                         title: L10n.leaveRoomAlertSelectNewOwnerTitle,
                                                         message: L10n.leaveRoomAlertSelectNewOwnerSubtitle,
                                                         primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                                         secondaryButton: .init(title: L10n.leaveRoomAlertSelectNewOwnerAction, role: .destructive) { [weak self] in
                                                             self?.actionsSubject.send(.transferOwnership(roomIdentifier: roomID))
                                                         })
                        return
                    }
                }
            }
            
            state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomID, isDM: roomProxy.infoPublisher.value.isDM, state: roomProxy.infoPublisher.value.isPrivate ?? true ? .private : .public)
        }
    }
    
    private func leaveRoom(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(Self.leaveRoomLoadingID)
        }
        userIndicatorController.submitIndicator(UserIndicator(id: Self.leaveRoomLoadingID, type: .modal, title: L10n.commonLeavingRoom, persistent: true))
        
        guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID),
              case .success = await roomProxy.leaveRoom() else {
            state.bindings.alertInfo = AlertInfo(id: UUID(), title: L10n.errorUnknown)
            return
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: UUID().uuidString,
                                                              type: .toast,
                                                              title: L10n.commonCurrentUserLeftRoom,
                                                              icon: \.check))
        actionsSubject.send(.roomLeft(roomIdentifier: roomID))
    }
    
    // MARK: Multi-account announcement
    
    private func presentMultiAccountAnnouncementIfNeeded() {
        // Never announce it to someone who already uses several accounts, even once they've removed some.
        if availableSessionsPublisher.value.count > 1, !userSettings.app.hasSeenMultiAccountAnnouncement {
            MXLog.info("Several accounts are signed in, marking the multi-account announcement as seen.")
            userSettings.app.hasSeenMultiAccountAnnouncement = true
        }
        
        // An unverified session gets the identity confirmation cover first, the room list appears again once it's dismissed.
        guard userSettings.app.multiAccountEnabled,
              !userSettings.app.hasSeenMultiAccountAnnouncement,
              userSession.sessionSecurityStatePublisher.value.verificationState == .verified,
              !state.bindings.isPresentingMultiAccountAnnouncement else {
            return
        }
        
        MXLog.info("Presenting the multi-account announcement.")
        state.bindings.isPresentingMultiAccountAnnouncement = true
    }
    
    // MARK: Invites
    
    private func acceptInvite(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(roomID)
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: roomID, type: .modal, title: L10n.commonLoading, persistent: true))
        
        guard case let .invited(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            displayError()
            return
        }
        
        switch await userSession.clientProxy.joinRoom(roomID, via: []) {
        case .success:
            await finishAcceptInvite(roomProxy: roomProxy)
        case .failure(let error):
            switch error {
            case .invalidInvite:
                displayError(title: L10n.dialogTitleError, message: L10n.errorInvalidInvite)
            default:
                displayError()
            }
        }
    }
    
    private func finishAcceptInvite(roomProxy: InvitedRoomProxyProtocol) async {
        if roomProxy.info.isSpace {
            let spaceService = userSession.clientProxy.spaceService
            
            switch await spaceService.spaceRoomList(spaceID: roomProxy.id) {
            case .success(let spaceRoomListProxy):
                actionsSubject.send(.presentSpace(spaceRoomListProxy))
            case .failure(let error):
                MXLog.error("Failed to get the space room list after accepting invite: \(error)")
                displayError()
                return
            }
        } else {
            actionsSubject.send(.presentRoom(roomIdentifier: roomProxy.id))
        }
        
        analyticsService.trackJoinedRoom(isDM: roomProxy.info.isDirect,
                                         isSpace: roomProxy.info.isSpace,
                                         activeMemberCount: UInt(roomProxy.info.activeMembersCount))
        userSettings.account.seenInvites.remove(roomProxy.id)
    }
    
    private func showDeclineInviteConfirmationAlert(roomID: String) async {
        guard let room = state.rooms.first(where: { $0.id == roomID }) else {
            displayError()
            return
        }
        
        let roomPlaceholder = room.isDirect ? (room.inviter?.displayName ?? room.name) : room.name
        let title = room.isDirect ? L10n.screenInvitesDeclineDirectChatTitle : L10n.screenInvitesDeclineChatTitle
        let message = room.isDirect ? L10n.screenInvitesDeclineDirectChatMessage(roomPlaceholder) : L10n.screenInvitesDeclineChatMessage(roomPlaceholder)
        
        if await userSession.clientProxy.isReportRoomSupported, let userID = room.inviter?.id {
            state.bindings.alertInfo = .init(id: UUID(),
                                             title: title,
                                             message: message,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionDeclineAndBlock, role: .destructive) { [weak self] in self?.declineAndBlockInvite(userID: userID, roomID: roomID) },
                                             verticalButtons: [.init(title: L10n.actionDecline) { [weak self] in Task { await self?.declineInvite(roomID: room.id) } }])
        } else {
            state.bindings.alertInfo = .init(id: UUID(),
                                             title: title,
                                             message: message,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionDecline, role: .destructive) { [weak self] in Task { await self?.declineInvite(roomID: room.id) } })
        }
    }
    
    private func declineAndBlockInvite(userID: String, roomID: String) {
        actionsSubject.send(.presentDeclineAndBlock(userID: userID, roomID: roomID))
    }
    
    private func declineInvite(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(roomID)
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: roomID, type: .modal, title: L10n.commonLoading, persistent: true))
        
        guard case let .invited(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            displayError()
            return
        }
        
        let result = await roomProxy.rejectInvitation()
        
        switch result {
        case .success:
            userSession.notificationService.removeDeliveredMessageNotifications(for: roomID) // Normally handled by the room flow, but that's never presented in this case.
            userSettings.account.seenInvites.remove(roomID)
        case .failure:
            displayError()
        }
    }
    
    private func displayError(title: String? = nil, message: String? = nil) {
        state.bindings.alertInfo = .init(id: UUID(),
                                         title: title ?? L10n.commonError,
                                         message: message ?? L10n.errorUnknown)
    }
}

// MARK: - Inbox layout and labels

private extension HomeScreenViewModel {
    func confirmDeleteLabel(_ id: UUID) {
        guard state.folder == .label(id), !state.labelReadError, let label = state.labels.first(where: { $0.id == id }) else { return }
        state.bindings.alertInfo = .deleteLabel(label.displayName(in: state.labels)) { [weak self] in
            guard let self, self.state.folder == .label(id) else { return }
            do {
                try self.userSession.inboxLabels.delete(label)
            } catch {
                self.userSession.inboxLabels.reload()
                Task { self.state.bindings.alertInfo = .labelChangeFailed }
            }
        }
    }
    
    func toggleLabel(_ roomID: String, labelID: UUID) {
        do {
            try userSession.inboxLabels.toggle(roomID: roomID, labelID: labelID)
        } catch {
            displayError(message: UntranslatedL10n.screenLabelErrorSaveIos)
        }
    }
    
    func movePin(_ source: String, to destination: String) {
        let pins = state.sections.pinned.map(\.id)
        guard state.usesPinGrid, pins.contains(source), pins.contains(destination),
              state.pendingRoomActions.union(state.pendingTagRoomIDs).isDisjoint(with: [source, destination]) else { return }
        var order = InboxPinOrder(saved: userSettings.account.pinnedRoomOrder, current: pins)
        order.move(source, to: destination)
        userSettings.account.pinnedRoomOrder = order.ids
        updateSections()
    }
    
    func visibilityChanged(_ id: String, pinned: Bool, visible: Bool) {
        if pinned {
            if visible { visiblePins.insert(id) } else { visiblePins.remove(id) }
        } else if visible { visibleRows.insert(id) } else { visibleRows.remove(id) }
        updateViewport()
    }
    
    func updateViewport(hidden: Bool? = nil, usesGrid: Bool? = nil) {
        guard let roomSummaryProvider else { return }
        let isHidden = hidden ?? state.shouldHideRoomList
        let (range, ids) = state.sections.viewport(rows: isHidden ? [] : visibleRows, pins: isHidden ? [] : visiblePins, usesGrid: usesGrid ?? state.usesPinGrid)
        state.typing.updateVisibleIDs(state.sections.eligibleForTyping(ids, rooms: state.rooms))
        if let provider = roomSummaryProvider as? SparseRoomSummaryProvider {
            guard hadVisibleRooms || !ids.isEmpty else { return }
            hadVisibleRooms = !ids.isEmpty
            provider.updateVisibleRange(usingIndex ? nil : range, visibleRoomIDs: ids.sorted())
        } else if let range {
            roomSummaryProvider.updateVisibleRange(range)
        }
    }
}
