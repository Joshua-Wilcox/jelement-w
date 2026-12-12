//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

typealias RoomDetailsScreenViewModelType = StateStoreViewModelV2<RoomDetailsScreenViewState, RoomDetailsScreenViewAction>

class RoomDetailsScreenViewModel: RoomDetailsScreenViewModelType, RoomDetailsScreenViewModelProtocol {
    private enum TagChange {
        case favourite(Bool)
        case lowPriority(Bool)
        
        func matches(_ info: RoomInfoProxyProtocol) -> Bool {
            switch self {
            case .favourite(let value): info.isFavourite == value && (!value || !info.isLowPriority)
            case .lowPriority(let value): info.isLowPriority == value && (!value || !info.isFavourite)
            }
        }
    }
    
    typealias TagTimeoutScheduler = (@escaping @MainActor @Sendable () -> Void) -> Void
    
    private let scheduleTagTimeout: TagTimeoutScheduler
    private var summary: RoomSummary?
    private var receivedSummary = false
    private var bridgePhoto = BridgeContactPhoto()
    private var previewedAvatar: RoomAvatar?
    @CancellableTask private var loadAvatar: Task<Void, Never>?
    private var verificationTask: Task<Void, Never>?
    private var pendingTag: (id: UUID, change: TagChange)?
    private let roomProxy: JoinedRoomProxyProtocol
    private let userSession: UserSessionProtocol
    private let analyticsService: AnalyticsServiceProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    private let notificationSettingsProxy: NotificationSettingsProxyProtocol
    private let attributedStringBuilder: AttributedStringBuilderProtocol
    
    @CancellableTask private var loadPins: Task<Void, Never>?
    
    private var actionsSubject: PassthroughSubject<RoomDetailsScreenViewModelAction, Never> = .init()
    
    var actions: AnyPublisher<RoomDetailsScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(roomProxy: JoinedRoomProxyProtocol,
         userSession: UserSessionProtocol,
         analyticsService: AnalyticsServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol,
         notificationSettingsProxy: NotificationSettingsProxyProtocol,
         attributedStringBuilder: AttributedStringBuilderProtocol,
         scheduleTagTimeout: @escaping TagTimeoutScheduler = { action in
             DispatchQueue.main.asyncAfter(deadline: .now() + 8) { action() }
         }) {
        self.scheduleTagTimeout = scheduleTagTimeout
        self.roomProxy = roomProxy
        self.userSession = userSession
        self.analyticsService = analyticsService
        self.userIndicatorController = userIndicatorController
        self.notificationSettingsProxy = notificationSettingsProxy
        self.attributedStringBuilder = attributedStringBuilder
        
        let topic = attributedStringBuilder.fromPlain(roomProxy.infoPublisher.value.topic)
        
        let viewState = RoomDetailsScreenViewState(details: roomProxy.details,
                                                   isEncrypted: roomProxy.infoPublisher.value.isEncrypted,
                                                   isDirect: roomProxy.infoPublisher.value.isDirect,
                                                   topic: topic,
                                                   topicSummary: topic?.unattributedStringByReplacingNewlinesWithSpaces(),
                                                   joinedMembersCount: roomProxy.infoPublisher.value.joinedMembersCount,
                                                   notificationSettingsState: .loading,
                                                   isNativeCallingEnabled: userSession.userSettings.app.nativeCallEnabled,
                                                   bindings: .init())
        super.init(initialViewState: userSession.userHooks.roomDetailsScreenHook.update(viewState),
                   mediaProvider: userSession.mediaProvider)
        
        Task {
            state.reportRoomEnabled = await userSession.clientProxy.isReportRoomSupported
        }
        
        Task {
            if case let .success(packs) = await userSession.clientProxy.imagePackProvider(roomID: roomProxy.id)?.roomImagePacks() {
                state.hasImagePacks = !packs.isEmpty
            }
        }
        
        Task {
            if case let .success(permalinkURL) = await roomProxy.matrixToPermalink() {
                state.permalink = permalinkURL
            }
        }
        
        if !roomProxy.infoPublisher.value.isSpace { observeInbox() }
        updateRoomInfo(roomProxy.infoPublisher.value)
        
        setupRoomSubscription()
        Task { await roomProxy.updateMembers() }
        
        setupNotificationSettingsSubscription()
        fetchNotificationSettings()
    }
    
    // MARK: - Public
    
    func stop() {
        loadPins = nil
        state.openingPins = false
        dismissAvatar()
    }
    
    override func process(viewAction: RoomDetailsScreenViewAction) {
        switch viewAction {
        case .processTapPeople:
            actionsSubject.send(.requestMemberDetailsPresentation)
        case .processTapInvite:
            if let dmRecipient = state.dmRecipientInfo {
                actionsSubject.send(.requestInviteToNewRoomPresentation(selectedInvitee: .init(member: dmRecipient.member)))
            } else {
                actionsSubject.send(.requestInvitePeoplePresentation)
            }
        case .processTapLeave:
            processTapToLeave()
        case .confirmLeave:
            Task { await leaveRoom() }
        case .processTapIgnore:
            guard let id = state.dmRecipientInfo?.member.id else { return }
            state.bindings.ignoreUserRoomAlertItem = .init(action: .ignore, userID: id)
        case .processTapUnignore:
            guard let id = state.dmRecipientInfo?.member.id else { return }
            state.bindings.ignoreUserRoomAlertItem = .init(action: .unignore, userID: id)
        case .processTapEdit, .processTapAddTopic:
            actionsSubject.send(.requestEditDetailsPresentation)
        case .ignoreConfirmed:
            if let id = state.dmRecipientInfo?.member.id { Task { await ignore(id) } }
        case .unignoreConfirmed:
            if let id = state.dmRecipientInfo?.member.id { Task { await unignore(id) } }
        case .processTapNotifications:
            if state.notificationSettingsState.isError {
                fetchNotificationSettings()
            } else {
                actionsSubject.send(.requestNotificationSettingsPresentation)
            }
        case .processToggleMuteNotifications:
            Task { await toggleMuteNotifications() }
        case .displayAvatar(let url):
            displayFullScreenAvatar(url)
        case .processTapPolls:
            actionsSubject.send(.requestPollsHistoryPresentation)
        case .processTapImagePacks:
            actionsSubject.send(.requestImagePacksPresentation)
        case .toggleFavourite(let isFavourite):
            changeTag(.favourite(isFavourite))
        case .setLowPriority(let value):
            guard state.lowPriorityEnabled else { return }
            changeTag(.lowPriority(value))
        case .retryTag:
            guard state.tagSync.canRetry, let pendingTag else { return }
            changeTag(pendingTag.change, retryID: pendingTag.id)
        case .archive(let restore):
            changeArchive(restore: restore)
        case .processTapRolesAndPermissions:
            actionsSubject.send(.requestRolesAndPermissionsPresentation)
        case .processTapCall(let isVoiceCall):
            userSession.elementCallService.requestCall(roomProxy: roomProxy, isVoiceCall: isVoiceCall)
        case .processTapPinnedEvents:
            openPinnedMessages()
        case .setLabel(let id, let included):
            setLabel(id, included: included)
        case .retryLabels:
            userSession.inboxLabels.retryLoading()
        case .createLabel:
            guard !state.labelsUnavailable, roomProxy.infoPublisher.value.membership == .joined else { return }
            actionsSubject.send(.createLabel)
        case .searchChat:
            openSearch()
        case .processTapMediaEvents:
            actionsSubject.send(.displayMediaEventsTimeline)
        case .processTapRequestsToJoin:
            actionsSubject.send(.displayKnockingRequests)
        case .processTapSecurityAndPrivacy:
            actionsSubject.send(.displaySecurityAndPrivacy)
        case .processTapRecipientProfile:
            guard let userID = state.dmRecipientInfo?.member.id else {
                return
            }
            actionsSubject.send(.requestRecipientDetailsPresentation(userID: userID))
        case .processTapReport:
            actionsSubject.send(.displayReportRoom)
        }
    }
    
    // MARK: - Private
    
    private func processTapToLeave() {
        guard !roomProxy.infoPublisher.value.isSpace else {
            Task { await processLeaveSpace() }
            return
        }
        
        guard state.joinedMembersCount > 1 else {
            state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomProxy.id,
                                                                   isDM: roomProxy.infoPublisher.value.isDM,
                                                                   state: roomProxy.infoPublisher.value.isPrivate ?? true ? .empty : .public)
            return
        }
        
        if !roomProxy.infoPublisher.value.isDM, state.accountOwner?.role.isOwner == true {
            var isLastOwner = true
            for member in roomProxy.membersPublisher.value where member.userID != roomProxy.ownUserID && member.membership == .join {
                if member.role.isOwner {
                    isLastOwner = false
                    break
                }
            }
            
            if isLastOwner {
                state.bindings.alertInfo = .init(id: .lastOwner,
                                                 title: L10n.leaveRoomAlertSelectNewOwnerTitle,
                                                 message: L10n.leaveRoomAlertSelectNewOwnerSubtitle,
                                                 primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                                 secondaryButton: .init(title: L10n.leaveRoomAlertSelectNewOwnerAction, role: .destructive) { [weak self] in
                                                     self?.actionsSubject.send(.transferOwnership)
                                                 })
                return
            }
        }
        
        state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomProxy.id,
                                                               isDM: roomProxy.infoPublisher.value.isDM,
                                                               state: roomProxy.infoPublisher.value.isPrivate ?? true ? .private : .public)
    }
    
    private func processLeaveSpace() async {
        switch await userSession.clientProxy.spaceService.leaveSpace(spaceID: roomProxy.id) {
        case .success(let leaveHandle):
            let leaveSpaceViewModel = LeaveSpaceViewModel(spaceName: state.details.name ?? state.details.id,
                                                          canEditRolesAndPermissions: state.canEditRolesOrPermissions,
                                                          leaveHandle: leaveHandle,
                                                          userIndicatorController: userIndicatorController,
                                                          mediaProvider: userSession.mediaProvider)
            leaveSpaceViewModel.actions.sink { [weak self] action in
                guard let self else { return }
                switch action {
                case .didCancel:
                    state.bindings.leaveSpaceViewModel = nil
                case .presentRolesAndPermissions:
                    state.bindings.leaveSpaceViewModel = nil
                    actionsSubject.send(.requestRolesAndPermissionsPresentation)
                case .didLeaveSpace:
                    state.bindings.leaveSpaceViewModel = nil
                    actionsSubject.send(.leftRoom)
                case .presentTransferOwnership:
                    state.bindings.leaveSpaceViewModel = nil
                    actionsSubject.send(.transferOwnership)
                }
            }
            .store(in: &cancellables)
            
            state.bindings.leaveSpaceViewModel = leaveSpaceViewModel
        case .failure:
            userIndicatorController.submitIndicator(.init(title: L10n.errorUnknown))
        }
    }
    
    private func setupRoomSubscription() {
        roomProxy.infoPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] roomInfo in
                self?.updateRoomInfo(roomInfo)
            }
            .store(in: &cancellables)
        
        roomProxy.knockRequestsStatePublisher
            .map { requestsState in
                guard case let .loaded(requests) = requestsState else {
                    return 0
                }
                return requests.count
            }
            .removeDuplicates()
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .weakAssign(to: \.state.knockRequestsCount, on: self)
            .store(in: &cancellables)
        
        resolveRecipient(refreshMembers: true)
        roomProxy.membersPublisher.combineLatest(roomProxy.identityStatusChangesPublisher)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.resolveRecipient(refreshMembers: true)
            }
            .store(in: &cancellables)
    }
    
    private func updateRoomInfo(_ roomInfo: RoomInfoProxyProtocol) {
        let encryptionChanged = state.isEncrypted != roomInfo.isEncrypted
        state.isEncrypted = roomInfo.isEncrypted
        resolveRecipient(refreshMembers: encryptionChanged)
        state.isDirect = roomInfo.isDirect
        state.bindings.isFavourite = roomInfo.isFavourite
        state.isLowPriority = roomInfo.isLowPriority
        if pendingTag?.change.matches(roomInfo) == true {
            pendingTag = nil
            state.tagSync = .idle
        }
        
        state.pinnedEventCount = roomInfo.pinnedEventIDs.count
        state.joinedMembersCount = roomInfo.joinedMembersCount
        
        state.details = roomProxy.details
        state.details.historySharingState = roomInfo.historySharingState
        
        let topic = attributedStringBuilder.fromPlain(roomInfo.topic)
        state.topic = topic
        state.topicSummary = topic?.unattributedStringByReplacingNewlinesWithSpaces()
        
        switch roomInfo.joinRule {
        case .knock, .knockRestricted:
            state.isKnockableRoom = true
        default:
            state.isKnockableRoom = false
        }
        
        if let powerLevels = roomInfo.powerLevels {
            state.canEditRoomName = powerLevels.canOwnUser(sendStateEvent: .roomName)
            state.canEditRoomTopic = powerLevels.canOwnUser(sendStateEvent: .roomTopic)
            state.canEditRoomAvatar = powerLevels.canOwnUser(sendStateEvent: .roomAvatar)
            state.canInviteUsers = powerLevels.canOwnUserInvite()
            state.canKickUsers = powerLevels.canOwnUserKick()
            state.canBanUsers = powerLevels.canOwnUserBan()
            state.canJoinCall = powerLevels.canOwnUserJoinCall()
            state.canEditRolesOrPermissions = powerLevels.canOwnUserEditRolesAndPermissions()
            state.canEditSecurityAndPrivacy = powerLevels.canOwnUserEditSecurityAndPrivacy(isSpace: roomInfo.isSpace,
                                                                                           joinRule: roomInfo.joinRule)
        }
    }
    
    private func resolveRecipient(refreshMembers: Bool = false) {
        let members = roomProxy.membersPublisher.value
        let ownID = roomProxy.ownUserID
        if refreshMembers {
            state.accountOwner = members.first { $0.userID == ownID }.map { RoomMemberDetails(withProxy: $0) }
        }
        
        let room = roomProxy.infoPublisher.value
        let isCurrent = summary?.contactIdentity?.matches(room, members: members, ownID: ownID) != false
        if isCurrent, let summary, summary.isDM == true, summary.contactIdentity != nil {
            state.contactName = summary.name
            state.contactAvatar = bridgePhoto.resolve(summary.avatar, identity: summary.contactIdentity, cleared: summary.bridgeAvatarWasCleared, members: members)
        } else {
            bridgePhoto = BridgeContactPhoto()
            state.contactName = nil
            state.contactAvatar = nil
        }
        if let previewedAvatar, previewedAvatar != (state.contactAvatar ?? room.avatar) { dismissAvatar() }
        let peer = isCurrent ? recipient(in: members, ownID: ownID) : nil
        var contact = summary?.contact(ownUserID: ownID)
        if case .heroes(let users) = state.contactAvatar, let current = users.first, current.id == contact?.id {
            contact = contact?.withAvatarURL(current.avatarURL)
        }
        state.editableContact = contact?.id == peer?.userID ? contact : nil
        let showMembers = peer == nil || summary?.bridgedContact != nil || !room.isDM || room.activeMembersCount > 2
        let changed = peer?.userID != state.dmRecipientInfo?.member.id
        guard changed || refreshMembers || showMembers != state.showsPeople else { return }
        state.showsPeople = showMembers
        if changed { state.bindings.ignoreUserRoomAlertItem = nil }
        state.dmRecipientInfo = peer.map { DMRecipientInfo(member: RoomMemberDetails(withProxy: $0)) }
        verificationTask?.cancel()
        state.hasMemberIdentityVerificationStateViolations = false
        guard state.isEncrypted else { return }
        verificationTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await self?.updateMemberIdentityVerificationStates()
        }
    }
    
    private func recipient(in members: [RoomMemberProxyProtocol], ownID: String) -> RoomMemberProxyProtocol? {
        // A temporary gap in the index must never promote the bridge bot to the recipient.
        guard let summary else {
            guard !receivedSummary, roomProxy.infoPublisher.value.isDM else { return nil }
            return singlePeer(in: members, ownID: ownID)
        }
        guard summary.isJoined, !summary.isTombstoned, summary.joinRequestType == nil,
              summary.isDM ?? roomProxy.infoPublisher.value.isDM else { return nil }
        if let id = summary.bridgedContact?.id {
            guard id != ownID else { return nil }
            return members.first { $0.userID == id && $0.membership == .join && !$0.isServiceMember }
        }
        guard summary.network == nil, let peer = singlePeer(in: members, ownID: ownID) else { return nil }
        let services = Set(members.filter { $0.isActive && $0.isServiceMember }.map(\.userID))
        guard summary.heroes.allSatisfy({ $0.id == ownID || $0.id == peer.userID || services.contains($0.id) }) else { return nil }
        return peer
    }
    
    private func singlePeer(in members: [RoomMemberProxyProtocol], ownID: String) -> RoomMemberProxyProtocol? {
        let peers = members.filter { $0.userID != ownID && ($0.membership == .join || $0.membership == .invite) }
        let people = peers.filter { !$0.isServiceMember }
        guard roomProxy.infoPublisher.value.activeMembersCount <= peers.count + 1, people.count == 1 else { return nil }
        return people.first
    }
    
    private func updateMemberIdentityVerificationStates() async {
        if let id = state.dmRecipientInfo?.member.id,
           case let .success(identity) = await userSession.clientProxy.userIdentity(for: id, fallBackToServer: true),
           !Task.isCancelled, var recipient = state.dmRecipientInfo, recipient.member.id == id {
            recipient.verificationState = identity?.verificationState
            state.dmRecipientInfo = recipient
        }
        
        guard state.showsPeople else { return }
        for member in roomProxy.membersPublisher.value {
            guard !Task.isCancelled else { return }
            if case let .success(identity) = await userSession.clientProxy.userIdentity(for: member.userID, fallBackToServer: false),
               !Task.isCancelled, identity?.verificationState == .verificationViolation {
                state.hasMemberIdentityVerificationStateViolations = true
                return
            }
        }
    }
    
    private func setupNotificationSettingsSubscription() {
        notificationSettingsProxy.callbacks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] callback in
                guard let self else { return }
                
                switch callback {
                case .settingsDidChange:
                    self.fetchNotificationSettings()
                }
            }
            .store(in: &cancellables)
    }
    
    private func fetchNotificationSettings() {
        Task {
            await fetchRoomNotificationSettings()
        }
    }
    
    private func fetchRoomNotificationSettings() async {
        do {
            let notificationMode = try await notificationSettingsProxy.getNotificationSettings(roomId: roomProxy.id,
                                                                                               isEncrypted: roomProxy.infoPublisher.value.isEncrypted,
                                                                                               isOneToOne: roomProxy.infoPublisher.value.activeMembersCount == 2)
            state.notificationSettingsState = .loaded(settings: notificationMode)
        } catch {
            state.notificationSettingsState = .error
            state.bindings.alertInfo = AlertInfo(id: .alert,
                                                 title: L10n.commonError,
                                                 message: L10n.screenRoomDetailsErrorLoadingNotificationSettings)
        }
    }
    
    private func toggleMuteNotifications() async {
        guard !state.isProcessingMuteToggleAction, case .loaded(let notificationMode) = state.notificationSettingsState else { return }
        state.isProcessingMuteToggleAction = true
        switch notificationMode.mode {
        case .mute:
            do {
                try await notificationSettingsProxy.unmuteRoom(roomId: roomProxy.id,
                                                               isEncrypted: roomProxy.infoPublisher.value.isEncrypted,
                                                               isOneToOne: roomProxy.infoPublisher.value.activeMembersCount == 2)
            } catch {
                state.bindings.alertInfo = AlertInfo(id: .alert,
                                                     title: L10n.commonError,
                                                     message: L10n.screenRoomDetailsErrorUnmuting)
            }
        default:
            do {
                try await notificationSettingsProxy.setNotificationMode(roomId: roomProxy.id, mode: .mute)
            } catch {
                state.bindings.alertInfo = AlertInfo(id: .alert,
                                                     title: L10n.commonError,
                                                     message: L10n.screenRoomDetailsErrorMuting)
            }
        }
        state.isProcessingMuteToggleAction = false
    }
    
    private func observeInbox() {
        let store = userSession.inboxLabels
        store.retryLoading()
        store.labelsPublisher
            .sink { [weak self] labels in
                self?.state.labelsUnavailable = store.hasLoadError
                self?.state.labels = store.hasLoadError ? [] : labels
            }
            .store(in: &cancellables)
        
        let id = roomProxy.id
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .map { rooms in rooms.first { $0.id == id } }
            .sink { [weak self] summary in
                guard let self else { return }
                if summary != nil { receivedSummary = true }
                self.summary = summary
                resolveRecipient()
                state.network = summary?.network
            }
            .store(in: &cancellables)
        
        state.lowPriorityEnabled = userSession.userSettings.app.lowPriorityFilterEnabled
        userSession.userSettings.app.lowPriorityFilterEnabledPublisher
            .removeDuplicates()
            .weakAssign(to: \.state.lowPriorityEnabled, on: self)
            .store(in: &cancellables)
        
        userSession.clientProxy.beeperInbox?.snapshotPublisher
            .sink { [weak self] snapshot in
                self?.state.isArchived = snapshot.archivedRoomIDs.contains(id)
                self?.state.archiveBusy = snapshot.busyRoomIDs.contains(id)
            }
            .store(in: &cancellables)
    }
    
    private func setLabel(_ id: UUID, included: Bool) {
        let store = userSession.inboxLabels
        guard !store.hasLoadError, roomProxy.infoPublisher.value.membership == .joined,
              let label = store.labelsPublisher.value.first(where: { $0.id == id }) else {
            showInboxError(UntranslatedL10n.screenLabelErrorSaveIos)
            return
        }
        guard label.roomIDs.contains(roomProxy.id) != included else { return }
        do {
            try store.toggle(roomID: roomProxy.id, labelID: id)
        } catch {
            showInboxError(UntranslatedL10n.screenLabelErrorSaveIos)
        }
    }
    
    private func changeArchive(restore: Bool) {
        guard !state.archiveBusy, !state.writingArchive, state.isArchived == restore, let service = userSession.clientProxy.beeperInbox else { return }
        state.writingArchive = true
        Task {
            defer { state.writingArchive = false }
            guard case .failure(let error) = await service.perform(restore ? .restore : .archive, roomID: roomProxy.id) else { return }
            let message: String
            switch error {
            case .cancelled: return
            case .permissionDenied: message = UntranslatedL10n.screenRoomlistArchivePermissionIos
            case .rateLimited: message = UntranslatedL10n.screenRoomlistArchiveRateLimitIos
            case .incomplete, .busy: message = UntranslatedL10n.screenRoomlistArchiveIncompleteIos
            default: message = UntranslatedL10n.screenRoomlistArchiveErrorIos
            }
            showInboxError(message)
        }
    }
    
    private func changeTag(_ change: TagChange, retryID: UUID? = nil) {
        guard !state.writingTag, pendingTag?.id == retryID,
              !change.matches(roomProxy.infoPublisher.value) else { return }
        state.writingTag = true
        Task {
            defer { state.writingTag = false }
            do {
                try Task.checkCancellation()
                switch change {
                case .favourite(let value):
                    try await roomProxy.flagAsFavourite(value).get()
                    analyticsService.trackInteraction(name: .MobileRoomFavouriteToggle)
                case .lowPriority(let value):
                    try await roomProxy.setLowPriority(value).get()
                }
                guard pendingTag?.id == retryID, !change.matches(roomProxy.infoPublisher.value) else { return }
                awaitTagEcho(change)
            } catch is CancellationError {
                return
            } catch RoomProxyError.sdkError(let error) where error is CancellationError {
                return
            } catch {
                if let retryID {
                    if pendingTag?.id == retryID { state.tagSync = .retryFailed }
                } else {
                    showInboxError(UntranslatedL10n.screenRoomlistErrorUpdateChat)
                }
            }
        }
    }
    
    private func awaitTagEcho(_ change: TagChange) {
        let id = UUID()
        pendingTag = (id, change)
        state.tagSync = .waiting
        scheduleTagTimeout { [weak self] in
            guard let self, pendingTag?.id == id else { return }
            state.tagSync = .overdue
        }
    }
    
    private func showInboxError(_ message: String) {
        if state.bindings.alertInfo == nil {
            state.bindings.alertInfo = .init(id: .alert, title: L10n.commonError, message: message)
        } else {
            userIndicatorController.submitIndicator(.init(title: message))
        }
    }
    
    private static let leaveRoomLoadingID = "LeaveRoomLoading"
    
    private func leaveRoom() async {
        userIndicatorController.submitIndicator(UserIndicator(id: Self.leaveRoomLoadingID, type: .modal, title: L10n.commonLeavingRoom, persistent: true))
        let result = await roomProxy.leaveRoom()
        userIndicatorController.retractIndicatorWithId(Self.leaveRoomLoadingID)
        switch result {
        case .failure:
            state.bindings.alertInfo = AlertInfo(id: .unknown)
        case .success:
            actionsSubject.send(.leftRoom)
        }
    }
    
    private func ignore(_ dmUserID: String) async {
        guard state.dmRecipientInfo?.member.id == dmUserID else { return }
        state.isProcessingIgnoreRequest = true
        let result = await userSession.clientProxy.ignoreUser(dmUserID)
        state.isProcessingIgnoreRequest = false
        guard state.dmRecipientInfo?.member.id == dmUserID else { return }
        switch result {
        case .success:
            // Mutating the optional in place when built for Release crashes 🤷‍♂️
            var dmRecipientInfo = state.dmRecipientInfo
            dmRecipientInfo?.member.isIgnored = true
            state.dmRecipientInfo = dmRecipientInfo
        case .failure:
            state.bindings.alertInfo = .init(id: .unknown)
        }
    }
    
    private func unignore(_ dmUserID: String) async {
        guard state.dmRecipientInfo?.member.id == dmUserID else { return }
        state.isProcessingIgnoreRequest = true
        let result = await userSession.clientProxy.unignoreUser(dmUserID)
        state.isProcessingIgnoreRequest = false
        guard state.dmRecipientInfo?.member.id == dmUserID else { return }
        switch result {
        case .success:
            // Mutating the optional in place when built for Release crashes 🤷‍♂️
            var dmRecipientInfo = state.dmRecipientInfo
            dmRecipientInfo?.member.isIgnored = false
            state.dmRecipientInfo = dmRecipientInfo
        case .failure:
            state.bindings.alertInfo = .init(id: .unknown)
        }
    }
    
    private func displayFullScreenAvatar(_ url: URL) {
        let avatar = state.contactAvatar ?? roomProxy.infoPublisher.value.avatar
        switch avatar {
        case .heroes(let users):
            guard users.contains(where: { $0.avatarURL == url && $0.localAvatar == nil }) else { return }
        case .room(_, _, let current), .space(_, _, let current):
            guard current == url else { return }
        case .tombstoned:
            return
        }
        
        previewedAvatar = avatar
        let title = state.contactName ?? roomProxy.infoPublisher.value.displayName
        let loadingIndicatorIdentifier = "roomAvatarLoadingIndicator-\(UUID())"
        userIndicatorController.submitIndicator(UserIndicator(id: loadingIndicatorIdentifier, type: .modal, title: L10n.commonLoading, persistent: true))
        loadAvatar = Task { [weak self, userIndicatorController, mediaProvider = userSession.mediaProvider] in
            defer { userIndicatorController.retractIndicatorWithId(loadingIndicatorIdentifier) }
            guard !Task.isCancelled else { return }
            let item = await MediaPreviewItem.load(from: url, title: title, using: mediaProvider)
            guard !Task.isCancelled, let self, previewedAvatar == avatar else { return }
            state.bindings.mediaPreviewItem = item
        }
    }
    
    private func dismissAvatar() {
        loadAvatar = nil
        previewedAvatar = nil
        state.bindings.mediaPreviewItem?.dismissImmediately()
        state.bindings.mediaPreviewItem = nil
    }
    
    private func openSearch() {
        let info = roomProxy.infoPublisher.value
        guard info.membership == .joined, !info.isSpace else {
            showInboxError(UntranslatedL10n.screenRoomSearchErrorIos)
            return
        }
        actionsSubject.send(.displayRoomSearch)
    }
    
    private func openPinnedMessages() {
        guard !state.openingPins, roomProxy.infoPublisher.value.membership == .joined else { return }
        state.openingPins = true
        loadPins = Task { [weak self, roomProxy] in
            let result = await roomProxy.pinnedEventsTimeline()
            guard let self, !Task.isCancelled else { return }
            state.openingPins = false
            guard roomProxy.infoPublisher.value.membership == .joined else { return }
            switch result {
            case .success:
                analyticsService.trackInteraction(name: .PinnedMessageRoomInfoButton)
                actionsSubject.send(.displayPinnedEventsTimeline)
            case .failure:
                showInboxError(UntranslatedL10n.screenRoomDetailsErrorPinsIos)
            }
        }
    }
}

private extension AttributedString {
    /// Returns a new string without attributes and in which newlines are replaced with spaces
    func unattributedStringByReplacingNewlinesWithSpaces() -> AttributedString {
        AttributedString(characters.map { $0.isNewline ? " " : $0 })
    }
}
