//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

typealias RoomMemberDetailsScreenViewModelType = StateStoreViewModel<RoomMemberDetailsScreenViewState, RoomMemberDetailsScreenViewAction>

class RoomMemberDetailsScreenViewModel: RoomMemberDetailsScreenViewModelType, RoomMemberDetailsScreenViewModelProtocol {
    private let roomProxy: JoinedRoomProxyProtocol
    private let userSession: UserSessionProtocol
    private let analytics: AnalyticsServiceProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private var actionsSubject: PassthroughSubject<RoomMemberDetailsScreenViewModelAction, Never> = .init()
    
    private var roomMemberProxy: RoomMemberProxyProtocol?
    private var avatarTask: Task<Void, Never>?
    private var bridgePhoto: BridgeContactPhoto?
    private var isStopped = false
    
    var actions: AnyPublisher<RoomMemberDetailsScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(userID: String,
         roomProxy: JoinedRoomProxyProtocol,
         userSession: UserSessionProtocol,
         analytics: AnalyticsServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol) {
        self.roomProxy = roomProxy
        self.userSession = userSession
        self.userIndicatorController = userIndicatorController
        self.analytics = analytics
        
        let initialViewState = RoomMemberDetailsScreenViewState(userID: userID, bindings: .init())
        
        super.init(initialViewState: userSession.userHooks.roomMemberDetailsScreenHook.update(initialViewState),
                   mediaProvider: userSession.mediaProvider)
        
        showMemberLoadingIndicator()
        
        Task {
            await loadMember()
            if !isStopped { hideMemberLoadingIndicator() }
        }
        
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .map { [roomID = roomProxy.id] rooms in rooms.first { $0.id == roomID }?.bridgePhoto }
            .removeDuplicates()
            .sink { [weak self] photo in
                guard let self else { return }
                bridgePhoto = photo?.userID == userID ? photo : nil
                if let roomMemberProxy { updateMember(roomMemberProxy) }
            }
            .store(in: &cancellables)
        
        roomProxy.membersPublisher
            .dropFirst()
            .compactMap { members in members.first { $0.userID == userID } }
            .sink { [weak self] member in self?.updateMember(member) }
            .store(in: &cancellables)
        
        roomProxy.identityStatusChangesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] changes in
                if changes.map(\.userId).contains(userID) {
                    Task { await self?.loadMember() }
                }
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Public
    
    func stop() {
        isStopped = true
        cancellables.removeAll()
        dismissAvatar()
        hideMemberLoadingIndicator()
    }
    
    override func process(viewAction: RoomMemberDetailsScreenViewAction) {
        switch viewAction {
        case .showUnignoreAlert:
            state.bindings.ignoreUserAlert = .init(action: .unignore)
        case .showIgnoreAlert:
            state.bindings.ignoreUserAlert = .init(action: .ignore)
        case .ignoreConfirmed:
            Task { await ignoreUser() }
        case .unignoreConfirmed:
            Task { await unignoreUser() }
        case .displayAvatar(let url):
            avatarTask?.cancel()
            avatarTask = Task { await displayFullScreenAvatar(url) }
        case .openDirectChat:
            openDirectChat()
        case .createDirectChat:
            Task { await createDirectChat() }
        case .startCall(let roomID, let isVoiceCall):
            Task { await startCall(roomID: roomID, isVoiceCall: isVoiceCall) }
        case .verifyUser:
            actionsSubject.send(.verifyUser(userID: state.userID))
        case .withdrawVerification:
            Task { await userSession.clientProxy.withdrawUserIdentityVerification(state.userID) }
        }
    }
    
    // MARK: - Private
    
    private func loadMember() async {
        guard !isStopped else { return }
        let previousMember = roomMemberProxy
        let result = await roomProxy.getMember(userID: state.userID)
        guard !isStopped else { return }
        
        // A newer room snapshot can arrive while the SDK is looking up the member.
        let member = roomMemberProxy === previousMember ? try? result.get() : roomMemberProxy
        if let member, member.userID == state.userID {
            updateMember(member)
            if case let .success(roomID) = userSession.clientProxy.directRoomForUserID(member.userID) {
                state.dmRoomID = roomID
            }
        } else {
            // A permalink can point to someone outside the room.
            actionsSubject.send(.openUserProfile)
        }
        
        let identityResult = await userSession.clientProxy.userIdentity(for: state.userID, fallBackToServer: true)
        guard !isStopped else { return }
        if case let .success(.some(identity)) = identityResult {
            state.verificationState = identity.verificationState
        } else {
            MXLog.error("Failed to find the member's identity.")
        }
    }
    
    private func updateMember(_ member: RoomMemberProxyProtocol) {
        if roomMemberProxy == nil {
            state.isOwnMemberDetails = member.userID == roomProxy.ownUserID
        }
        roomMemberProxy = member
        var details = RoomMemberDetails(withProxy: member)
        if let bridgePhoto, let photos = userSession.clientProxy.bridgeContactPhotos, member.membership == .join, !member.isServiceMember,
           bridgePhoto.roster?.matches(roomProxy.infoPublisher.value, members: roomProxy.membersPublisher.value) != false {
            details.avatarURL = photos.resolve(bridgePhoto, member: member)
        }
        guard details != state.memberDetails else { return }
        if details.avatarURL != state.memberDetails?.avatarURL || details.isBanned {
            dismissAvatar()
        }
        state.memberDetails = details
    }
    
    private func ignoreUser() async {
        guard let roomMemberProxy else {
            fatalError()
        }
        
        state.isProcessingIgnoreRequest = true
        let result = await userSession.clientProxy.ignoreUser(roomMemberProxy.userID)
        state.isProcessingIgnoreRequest = false
        switch result {
        case .success:
            var details = state.memberDetails
            details?.isIgnored = true
            state.memberDetails = details
            
            updateMembers()
        case .failure:
            state.bindings.alertInfo = .init(id: .unknown)
        }
    }
    
    private func unignoreUser() async {
        guard let roomMemberProxy else {
            fatalError()
        }
        
        state.isProcessingIgnoreRequest = true
        let result = await userSession.clientProxy.unignoreUser(roomMemberProxy.userID)
        state.isProcessingIgnoreRequest = false
        switch result {
        case .success:
            var details = state.memberDetails
            details?.isIgnored = false
            state.memberDetails = details
            
            updateMembers()
        case .failure:
            state.bindings.alertInfo = .init(id: .unknown)
        }
    }
    
    private func updateMembers() {
        Task {
            await self.roomProxy.updateMembers()
        }
    }
    
    private func displayFullScreenAvatar(_ url: URL) async {
        guard !Task.isCancelled, !isStopped, let member = state.memberDetails, !member.isBanned, member.avatarURL == url else { return }
        
        let indicator = UserIndicator(type: .modal, title: L10n.commonLoading, persistent: true)
        userIndicatorController.submitIndicator(indicator)
        defer { userIndicatorController.retractIndicatorWithId(indicator.id) }
        
        let item = await MediaPreviewItem.load(from: url, title: member.name, using: userSession.mediaProvider)
        guard !Task.isCancelled else { return }
        state.bindings.mediaPreviewItem = item
    }
    
    private func dismissAvatar() {
        avatarTask?.cancel()
        avatarTask = nil
        guard let item = state.bindings.mediaPreviewItem else { return }
        item.dismissImmediately()
        state.bindings.mediaPreviewItem = nil
    }
    
    private func openDirectChat() {
        guard let roomMemberProxy else { fatalError() }
        
        let loadingIndicatorIdentifier = "openDirectChatLoadingIndicator"
        userIndicatorController.submitIndicator(UserIndicator(id: loadingIndicatorIdentifier,
                                                              type: .modal(progress: .indeterminate, interactiveDismissDisabled: true, allowsInteraction: false),
                                                              title: L10n.commonLoading,
                                                              persistent: true),
                                                delay: .milliseconds(200))
        defer { userIndicatorController.retractIndicatorWithId(loadingIndicatorIdentifier) }
        
        switch userSession.clientProxy.directRoomForUserID(roomMemberProxy.userID) {
        case .success(let roomID):
            if let roomID {
                actionsSubject.send(.openDirectChat(roomID: roomID))
            } else if roomProxy.details.historySharingState != RoomHistorySharingState.hidden {
                Task {
                    let identity = await self.userSession.clientProxy.userIdentity(for: roomMemberProxy.userID, fallBackToServer: false)
                    let user: UserProfile = .init(userID: roomMemberProxy.userID, displayName: roomMemberProxy.displayName, avatarURL: roomMemberProxy.avatarURL)
                    let isUnknown = if case .success(let identity) = identity {
                        identity == nil
                    } else {
                        true
                    }
                    self.state.bindings.inviteConfirmationUser = .init(user: user, isUnknown: isUnknown)
                }
            } else {
                state.bindings.inviteConfirmationUser = .init(user: .init(userID: roomMemberProxy.userID, displayName: roomMemberProxy.displayName, avatarURL: roomMemberProxy.avatarURL), isUnknown: false)
            }
        case .failure:
            state.bindings.alertInfo = .init(id: .failedOpeningDirectChat)
        }
    }
    
    private func createDirectChat() async {
        guard let roomMemberProxy else { fatalError() }
        
        let loadingIndicatorIdentifier = "createDirectChatLoadingIndicator"
        userIndicatorController.submitIndicator(UserIndicator(id: loadingIndicatorIdentifier,
                                                              type: .modal(progress: .indeterminate, interactiveDismissDisabled: true, allowsInteraction: false),
                                                              title: L10n.commonLoading,
                                                              persistent: true),
                                                delay: .milliseconds(200))
        defer { userIndicatorController.retractIndicatorWithId(loadingIndicatorIdentifier) }
        
        let parameters = userSession.userHooks.roomMemberDetailsScreenHook.update(.directRoom(userID: roomMemberProxy.userID))
        switch await userSession.clientProxy.createRoom(parameters) {
        case .success(let roomID):
            analytics.trackCreatedRoom(isDM: true)
            actionsSubject.send(.openDirectChat(roomID: roomID))
        case .failure:
            state.bindings.alertInfo = .init(id: .failedOpeningDirectChat)
        }
    }
    
    private func startCall(roomID: String, isVoiceCall: Bool) async {
        guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            showErrorIndicator()
            return
        }
        userSession.elementCallService.requestCall(roomProxy: roomProxy, isVoiceCall: isVoiceCall)
    }
    
    // MARK: User Indicators
    
    private var loadingIndicatorIdentifier: String {
        "\(Self.self)-Loading"
    }
    
    private var statusIndicatorIdentifier: String {
        "\(Self.self)-Status"
    }
    
    private func showMemberLoadingIndicator() {
        userIndicatorController.submitIndicator(UserIndicator(id: loadingIndicatorIdentifier,
                                                              type: .modal(progress: .indeterminate, interactiveDismissDisabled: false, allowsInteraction: true),
                                                              title: L10n.commonLoading,
                                                              persistent: true),
                                                delay: .milliseconds(100))
    }
    
    private func hideMemberLoadingIndicator() {
        userIndicatorController.retractIndicatorWithId(loadingIndicatorIdentifier)
    }
    
    private func showErrorIndicator() {
        userIndicatorController.submitIndicator(UserIndicator(id: statusIndicatorIdentifier,
                                                              type: .toast,
                                                              title: L10n.errorUnknown,
                                                              icon: \.close))
    }
}
