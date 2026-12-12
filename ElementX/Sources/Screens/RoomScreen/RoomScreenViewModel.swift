//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial
// Please see LICENSE files in the repository root for full details.
//

import Combine
import MatrixRustSDK
import OrderedCollections
import SwiftUI

typealias RoomScreenViewModelType = StateStoreViewModel<RoomScreenViewState, RoomScreenViewAction>

class RoomScreenViewModel: RoomScreenViewModelType, RoomScreenViewModelProtocol {
    private let clientProxy: ClientProxyProtocol
    private let roomProxy: JoinedRoomProxyProtocol
    private let userSettings: UserSettings
    private let elementCallService: ElementCallServiceProtocol
    private let analyticsService: AnalyticsServiceProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private var initialSelectedPinnedEventID: String?
    private let pinnedEventStringBuilder: RoomEventStringBuilder
    
    private var headerSummary: HeaderSummary?
    private var bridgePhoto = BridgeContactPhoto()
    private var verificationTarget: VerificationTarget?
    private var verificationTask: AnyCancellable?
    private var identityPinningViolations = [String: RoomMemberProxyProtocol]()
    private var identityVerificationViolations = [String: RoomMemberProxyProtocol]()
    
    private let actionsSubject: PassthroughSubject<RoomScreenViewModelAction, Never> = .init()
    var actions: AnyPublisher<RoomScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    private var pinnedEventsTimelineItemProvider: TimelineItemProviderProtocol? {
        didSet {
            guard let pinnedEventsTimelineItemProvider else {
                return
            }
            
            buildPinnedEventContents(timelineItems: pinnedEventsTimelineItemProvider.itemProxies)
            pinnedEventsTimelineItemProvider.updatePublisher
                // When pinning or unpinning an item, the timeline might return empty for a short while, so we need to debounce it to prevent weird UI behaviours like the banner disappearing
                .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
                .sink { [weak self] updatedItems, _ in
                    guard let self else { return }
                    buildPinnedEventContents(timelineItems: updatedItems)
                }
                .store(in: &cancellables)
        }
    }
    
    init(userSession: UserSessionProtocol,
         roomProxy: JoinedRoomProxyProtocol,
         initialSelectedPinnedEventID: String?,
         analyticsService: AnalyticsServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol) {
        clientProxy = userSession.clientProxy
        self.roomProxy = roomProxy
        userSettings = userSession.userSettings
        elementCallService = userSession.elementCallService
        self.analyticsService = analyticsService
        self.userIndicatorController = userIndicatorController
        
        self.initialSelectedPinnedEventID = initialSelectedPinnedEventID
        pinnedEventStringBuilder = .pinnedEventStringBuilder(userID: roomProxy.ownUserID)
        
        let viewState = RoomScreenViewState(roomTitle: roomProxy.infoPublisher.value.displayNameOrID,
                                            roomAvatar: roomProxy.infoPublisher.value.avatar,
                                            isNativeCallingEnabled: userSettings.app.nativeCallEnabled,
                                            hasOngoingCall: roomProxy.infoPublisher.value.hasRoomCall,
                                            isDM: roomProxy.infoPublisher.value.isDM,
                                            hasSuccessor: roomProxy.infoPublisher.value.successor != nil,
                                            roomHistorySharingState: roomProxy.infoPublisher.value.historySharingState)
        super.init(initialViewState: userSession.userHooks.roomScreenHook.update(viewState),
                   mediaProvider: userSession.mediaProvider)
        
        setupSubscriptions(ongoingCallRoomIDPublisher: elementCallService.ongoingCallRoomIDPublisher)
    }
    
    override func process(viewAction: RoomScreenViewAction) {
        switch viewAction {
        case .tappedPinnedEventsBanner:
            handleTappedPinnedEventsBanner()
        case .viewAllPins:
            analyticsService.trackInteraction(name: .PinnedMessageBannerViewAllButton)
            actionsSubject.send(.displayPinnedEventsTimeline)
        case .displayRoomDetails:
            actionsSubject.send(.displayRoomDetails)
        case .displayCall(let isVoiceCall):
            elementCallService.requestCall(roomProxy: roomProxy, isVoiceCall: isVoiceCall)
            actionsSubject.send(.removeComposerFocus)
            analyticsService.trackInteraction(name: .MobileRoomCallButton)
        case .footerViewAction(let action):
            switch action {
            case .resolvePinViolation(let userID):
                Task { await resolveIdentityPinningViolation(userID) }
            case .resolveVerificationViolation(let userID):
                Task { await resolveIdentityVerificationViolation(userID) }
            }
        case .acceptKnock(let eventID):
            Task { await acceptKnock(eventID: eventID) }
        case .dismissKnockRequests:
            Task { await markAllKnocksAsSeen() }
        case .viewKnockRequests:
            actionsSubject.send(.displayKnockRequests)
        case .displaySuccessorRoom:
            guard let successorID = roomProxy.infoPublisher.value.successor?.roomId else { return }
            let serverNames = roomProxy.knownServerNames(maxCount: 50) // Limit to the same number used by ClientProxy.resolveRoomAlias(_:)
            actionsSubject.send(.displayRoom(roomID: successorID, via: Array(serverNames)))
        case .displayThreadList:
            actionsSubject.send(.displayThreadList)
        case .tappedStopLiveLocation:
            actionsSubject.send(.stopLiveLocationSharing)
        case .tappedOpenLiveLocation:
            actionsSubject.send(.displayLiveLocation)
        }
    }
    
    func stop() {
        Task {
            // When navigating away from the room, we need to mark the room as both read
            // and fully read for Synapse to clear this room from the app's badge count.
            _ = await roomProxy.markAsRead(receiptType: userSettings.account.sharePresence ? .read : .readPrivate)
            _ = await roomProxy.markAsRead(receiptType: .fullyRead)
        }
        state.bindings.mediaPreviewViewModel?.dismissImmediately()
        state.bindings.mediaPreviewViewModel = nil
    }
    
    func timelineHasScrolled(direction: ScrollDirection) {
        state.lastScrollDirection = direction
    }
    
    func setSelectedPinnedEventID(_ eventID: String) {
        state.pinnedEventsBannerState.setSelectedPinnedEventID(eventID)
    }
    
    func displayMediaPreview(_ mediaPreviewViewModel: TimelineMediaPreviewViewModel) {
        mediaPreviewViewModel.actions.sink { [weak self] action in
            guard let self else { return }
            switch action {
            case .dismiss:
                state.bindings.mediaPreviewViewModel = nil
            case .displayMessageForwarding(let forwardingPayload):
                state.bindings.mediaPreviewViewModel = nil
                // We need a small delay because we need to wait for the media preview to be fully dismissed.
                DispatchQueue.main.asyncAfter(deadline: .now() + TimelineMediaPreviewViewModel.displayMessageForwardingDelay) {
                    self.actionsSubject.send(.displayMessageForwarding(forwardingPayload))
                }
            case .viewInRoomTimeline:
                fatalError("\(action) should not be visible on a room preview.")
            }
        }
        .store(in: &cancellables)
        
        state.bindings.mediaPreviewViewModel = mediaPreviewViewModel
    }
    
    // MARK: - Private
    
    private func setupSubscriptions(ongoingCallRoomIDPublisher: CurrentValuePublisher<String?, Never>) {
        userSettings.app.threadsEnabledPublisher
            .weakAssign(to: \.state.roomThreadListEnabled, on: self)
            .store(in: &cancellables)
        
        userSettings.account.liveLocationSharingSessionsByRoomIDPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sessionsByRoomID in
                guard let self else { return }
                state.isSharingLiveLocation = sessionsByRoomID.keys.contains(roomProxy.id)
            }
            .store(in: &cancellables)
        
        setupHeaderSubscriptions()
        
        let identityStatusChangesPublisher = roomProxy.identityStatusChangesPublisher.receive(on: DispatchQueue.main)
        
        Task { [weak self] in
            for await changes in identityStatusChangesPublisher.values {
                guard !Task.isCancelled else {
                    return
                }
                
                await self?.processIdentityStatusChanges(changes)
            }
        }
        .store(in: &cancellables)
        
        clientProxy.homeserverReachabilityPublisher
            .filter { $0 == .reachable }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.setupPinnedEventsTimelineItemProviderIfNeeded()
            }
            .store(in: &cancellables)
        
        ongoingCallRoomIDPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ongoingCallRoomID in
                guard let self else { return }
                state.isParticipatingInOngoingCall = ongoingCallRoomID == roomProxy.id
            }
            .store(in: &cancellables)
        
        roomProxy.knockRequestsStatePublisher
            // We only care about unseen requests
            .map { knockRequestsState in
                guard case let .loaded(requests) = knockRequestsState else {
                    return []
                }
                
                return requests
                    .filter { !$0.isSeen }
                    .map(KnockRequestInfo.init)
            }
            // If the requests have the same event ids we can discard the output
            .removeDuplicates { Set($0.map(\.eventID)) == Set($1.map(\.eventID)) }
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .weakAssign(to: \.state.unseenKnockRequests, on: self)
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.roomProxy.timeline.retryDecryption(sessionIDs: nil)
            }
            .store(in: &cancellables)
    }
    
    private func setupHeaderSubscriptions() {
        clientProxy.staticRoomSummaryProvider.roomListPublisher
            .map { [roomID = roomProxy.id, ownID = roomProxy.ownUserID] summaries in
                summaries.first { $0.id == roomID }.map { HeaderSummary($0, ownID: ownID) }
            }
            .removeDuplicates()
            .sink { [weak self] summary in
                guard let self, summary != nil || headerSummary != nil else { return }
                // Once indexed, a missing summary must not turn the remaining bridge bot into a Matrix peer.
                headerSummary = summary ?? HeaderSummary()
                updateRoomHeader(roomProxy.infoPublisher.value)
            }
            .store(in: &cancellables)
        
        roomProxy.infoPublisher
            .sink { [weak self] roomInfo in
                self?.updateRoomInfo(roomInfo)
            }
            .store(in: &cancellables)
        
        roomProxy.membersPublisher
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                updateRoomHeader(roomProxy.infoPublisher.value)
            }
            .store(in: &cancellables)
        
        roomProxy.identityStatusChangesPublisher
            .dropFirst()
            .sink { [weak self] changes in
                guard let self, let target = verificationTarget, changes.contains(where: { $0.userId == target.userID }) else { return }
                updateVerificationBadge(refresh: true)
            }
            .store(in: &cancellables)
    }
    
    private func processIdentityStatusChanges(_ changes: [IdentityStatusChange]) async {
        for change in changes {
            switch change.changedTo {
            case .pinViolation:
                guard case let .success(member) = await roomProxy.getMember(userID: change.userId) else {
                    MXLog.error("Failed retrieving room member for identity status change: \(change)")
                    continue
                }
                
                identityPinningViolations[change.userId] = member
            case .verificationViolation:
                guard case let .success(member) = await roomProxy.getMember(userID: change.userId) else {
                    MXLog.error("Failed retrieving room member for identity status change: \(change)")
                    continue
                }
                
                identityVerificationViolations[change.userId] = member
            default:
                identityVerificationViolations[change.userId] = nil
                identityPinningViolations[change.userId] = nil
            }
        }
        
        if let member = identityVerificationViolations.values.first {
            state.footerDetails = .verificationViolation(member: member,
                                                         learnMoreURL: userSettings.app.identityPinningViolationDetailsURL)
        } else if let member = identityPinningViolations.values.first {
            state.footerDetails = .pinViolation(member: member,
                                                learnMoreURL: userSettings.app.identityPinningViolationDetailsURL)
        } else {
            state.footerDetails = nil
        }
    }
    
    private struct VerificationTarget: Equatable {
        let userID: String
        let fallBackToServer: Bool
    }
    
    private func updateVerificationBadge(refresh: Bool = false) {
        let target = verificationRecipient()
        guard refresh || verificationTarget != target || state.dmRecipientDetails.verification == nil else { return }
        verificationTask = nil
        verificationTarget = target
        state.dmRecipientDetails.verification = .notVerified
        guard let target else { return }
        
        verificationTask = Task { [weak self, clientProxy] in
            guard !Task.isCancelled else { return }
            let result = await clientProxy.userIdentity(for: target.userID, fallBackToServer: target.fallBackToServer)
            guard !Task.isCancelled, let self, verificationTarget == target,
                  case let .success(identity) = result else { return }
            guard let identity else {
                if target.fallBackToServer { MXLog.error("User identity should be known at this point") }
                return
            }
            state.dmRecipientDetails.verification = identity.verificationState
        }.asCancellable()
    }
    
    private func verificationRecipient() -> VerificationTarget? {
        let room = roomProxy.infoPublisher.value
        let members = roomProxy.membersPublisher.value
        guard room.membership == .joined, room.successor == nil, !room.isSpace, headerSummary?.identity?.matches(room, members: members, ownID: roomProxy.ownUserID) != false else { return nil }
        let ownID = roomProxy.ownUserID
        let peers = members.lazy.filter { $0.userID != ownID && ($0.membership == .join || $0.membership == .invite) }
        switch headerSummary?.recipient ?? .matrix([]) {
        case .unresolved:
            return nil
        case .bridged(let id):
            guard room.activeMembersCount <= 3, peers.count <= 2,
                  peers.contains(where: { $0.userID == id && $0.membership == .join && !$0.isServiceMember }) else { return nil }
            // A presentation override alone must never enable a server lookup.
            return VerificationTarget(userID: id, fallBackToServer: room.isDM)
        case .matrix(let heroIDs):
            guard room.isDM else { return nil }
            let services = Set(peers.filter(\.isServiceMember).map(\.userID))
            let people = peers.filter { !services.contains($0.userID) }
            guard room.activeMembersCount <= 2 + services.count, people.count == 1, let peer = people.first, peer.membership == .join,
                  heroIDs.allSatisfy({ services.contains($0) || $0 == peer.userID }),
                  room.heroes.allSatisfy({ $0.userId == ownID || services.contains($0.userId) || $0.userId == peer.userID }) else { return nil }
            return VerificationTarget(userID: peer.userID, fallBackToServer: true)
        }
    }
    
    private func resolveIdentityPinningViolation(_ userID: String) async {
        defer {
            hideLoadingIndicator()
        }
        
        showLoadingIndicator()
        
        if case .failure = await clientProxy.pinUserIdentity(userID) {
            state.bindings.alertInfo = .init(id: .unknown, title: L10n.commonError)
        }
    }
    
    private func resolveIdentityVerificationViolation(_ userID: String) async {
        defer {
            hideLoadingIndicator()
        }
        
        showLoadingIndicator()
        
        if case .failure = await clientProxy.withdrawUserIdentityVerification(userID) {
            state.bindings.alertInfo = .init(id: .unknown, title: L10n.commonError)
        }
    }
    
    private func buildPinnedEventContents(timelineItems: [TimelineItemProxy]) {
        var pinnedEventContents = OrderedDictionary<String, AttributedString>()
        
        for item in timelineItems {
            // Only remote events are pinned
            if case let .event(event) = item,
               let eventID = event.id.eventID {
                pinnedEventContents.updateValue(pinnedEventStringBuilder.buildAttributedString(for: event) ?? AttributedString(L10n.commonUnsupportedEvent),
                                                forKey: eventID)
            }
        }
        
        state.pinnedEventsBannerState.setPinnedEventContents(pinnedEventContents)
        
        // If it's the first time we are setting the pinned events, we should select the initial event if available.
        if let initialSelectedPinnedEventID {
            state.pinnedEventsBannerState.setSelectedPinnedEventID(initialSelectedPinnedEventID)
            self.initialSelectedPinnedEventID = nil
        }
    }
    
    private struct HeaderContact: Equatable {
        let name: String
        let avatar: RoomAvatar
        let avatarWasCleared: Bool
        let statusEmoji: Character?
    }
    
    private struct HeaderSummary: Equatable {
        enum Recipient: Equatable {
            case unresolved
            case bridged(String)
            case matrix([String])
        }
        
        var contact: HeaderContact?
        var identity: RoomSummary.ContactIdentity?
        var recipient: Recipient = .unresolved
        
        init() { }
        
        init(_ summary: RoomSummary, ownID: String) {
            guard summary.isJoined, summary.joinRequestType == nil, !summary.isSpace, !summary.isTombstoned, summary.isDM != false else { return }
            identity = summary.contactIdentity
            if identity != nil {
                contact = HeaderContact(name: summary.name, avatar: summary.avatar, avatarWasCleared: summary.bridgeAvatarWasCleared,
                                        statusEmoji: summary.statusEmoji)
            }
            if let peer = summary.bridgedContact {
                recipient = .bridged(peer.id)
            } else if summary.network == nil {
                recipient = .matrix(summary.heroes.map(\.id).filter { $0 != ownID })
            }
        }
    }
    
    private func updateRoomHeader(_ roomInfo: RoomInfoProxyProtocol) {
        updateVerificationBadge()
        if let contact = headerSummary?.contact, headerSummary?.identity?.matches(roomInfo, members: roomProxy.membersPublisher.value, ownID: roomProxy.ownUserID) != false {
            state.roomTitle = contact.name
            state.roomAvatar = bridgePhoto.resolve(contact.avatar, identity: headerSummary?.identity, cleared: contact.avatarWasCleared,
                                                   members: roomProxy.membersPublisher.value)
            state.dmRecipientDetails.statusEmoji = contact.statusEmoji
        } else {
            bridgePhoto = BridgeContactPhoto()
            state.roomTitle = roomInfo.displayNameOrID
            state.roomAvatar = roomInfo.avatar
            state.dmRecipientDetails.statusEmoji = roomInfo.statusEmoji
        }
    }
    
    private func updateRoomInfo(_ roomInfo: RoomInfoProxyProtocol) {
        updateRoomHeader(roomInfo)
        state.hasOngoingCall = roomInfo.hasRoomCall
        state.activeRoomCallIntent = roomInfo.activeRoomCallIntent
        state.hasSuccessor = roomInfo.successor != nil
        state.isDM = roomInfo.isDM
        
        let pinnedEventIDs = roomInfo.pinnedEventIDs
        // Only update the loading state of the banner
        if state.pinnedEventsBannerState.isLoading {
            state.pinnedEventsBannerState = .loading(numbersOfEvents: pinnedEventIDs.count)
        }
        
        switch (roomInfo.isDM, roomInfo.joinRule) {
        case (false, .knock), (false, .knockRestricted):
            state.isKnockableRoom = true
        default:
            state.isKnockableRoom = false
        }
        
        if let powerLevels = roomInfo.powerLevels {
            state.canSendMessage = powerLevels.canOwnUserSendMessage(isEncrypted: roomInfo.isEncrypted)
            state.canJoinCall = powerLevels.canOwnUserJoinCall()
            state.canAcceptKnocks = powerLevels.canOwnUserInvite()
            state.canDeclineKnocks = powerLevels.canOwnUserKick()
            state.canBan = powerLevels.canOwnUserBan()
        }
        
        state.roomHistorySharingState = roomInfo.historySharingState
    }
    
    private func setupPinnedEventsTimelineItemProviderIfNeeded() {
        guard pinnedEventsTimelineItemProvider == nil else {
            return
        }
        
        Task {
            guard case let .success(pinnedEventsTimeline) = await roomProxy.pinnedEventsTimeline() else {
                return
            }
            
            if pinnedEventsTimelineItemProvider == nil {
                pinnedEventsTimelineItemProvider = pinnedEventsTimeline.timelineItemProvider
            }
        }
    }
    
    private func acceptKnock(eventID: String) async {
        guard case let .loaded(requests) = roomProxy.knockRequestsStatePublisher.value,
              let request = requests.first(where: { $0.eventID == eventID }) else {
            return
        }
        
        state.handledEventIDs.insert(eventID)
        switch await request.accept() {
        case .success:
            break
        case .failure:
            userIndicatorController.submitIndicator(.init(id: Self.errorIndicatorIdentifier, type: .toast, title: L10n.errorUnknown))
            state.handledEventIDs.remove(eventID)
        }
    }
    
    private func markAllKnocksAsSeen() async {
        guard case let .loaded(requests) = roomProxy.knockRequestsStatePublisher.value else {
            return
        }
        state.handledEventIDs.formUnion(Set(requests.map(\.eventID)))
        
        let failedIDs = await withTaskGroup(of: (String, Result<Void, KnockRequestProxyError>).self) { group in
            for request in requests {
                group.addTask {
                    await (request.eventID, request.markAsSeen())
                }
            }
            
            var failedIDs = [String]()
            for await result in group where result.1.isFailure {
                failedIDs.append(result.0)
            }
            return failedIDs
        }
        state.handledEventIDs.subtract(failedIDs)
    }
    
    private func handleTappedPinnedEventsBanner() {
        analyticsService.trackInteraction(name: .PinnedMessageBannerClick)
        if let eventID = state.pinnedEventsBannerState.selectedPinnedEventID {
            Task {
                switch await roomProxy.loadOrFetchEventDetails(for: eventID) {
                case .success(let event):
                    if userSettings.app.threadsEnabled,
                       let threadRootEventID = event.threadRootEventId() {
                        actionsSubject.send(.focusEvent(eventID: threadRootEventID))
                        actionsSubject.send(.displayThread(threadRootEventID: threadRootEventID, focussedEventID: eventID))
                    } else {
                        actionsSubject.send(.focusEvent(eventID: eventID))
                    }
                case .failure:
                    userIndicatorController.submitIndicator(.init(title: L10n.errorUnknown))
                }
            }
        }
        state.pinnedEventsBannerState.previousPin()
    }
    
    // MARK: Loading indicators
    
    private static let loadingIndicatorIdentifier = "\(RoomScreenViewModel.self)-Loading"
    private static let errorIndicatorIdentifier = "\(RoomScreenViewModel.self)-Error"
    
    private func showLoadingIndicator() {
        userIndicatorController.submitIndicator(.init(id: Self.loadingIndicatorIdentifier, type: .toast, title: L10n.commonLoading))
    }
    
    private func hideLoadingIndicator() {
        userIndicatorController.retractIndicatorWithId(Self.loadingIndicatorIdentifier)
    }
}

extension RoomScreenViewModel {
    static func mock(roomProxyMock: JoinedRoomProxyMock,
                     userSession: UserSessionProtocol = UserSessionMock(.init())) -> RoomScreenViewModel {
        RoomScreenViewModel(userSession: userSession,
                            roomProxy: roomProxyMock,
                            initialSelectedPinnedEventID: nil,
                            analyticsService: AnalyticsServiceMock(.init()),
                            userIndicatorController: UserIndicatorControllerMock())
    }
}

private extension KnockRequestInfo {
    init(from proxy: KnockRequestProxyProtocol) {
        self.init(displayName: proxy.displayName,
                  avatarURL: proxy.avatarURL,
                  userID: proxy.userID,
                  reason: proxy.reason,
                  eventID: proxy.eventID)
    }
}
