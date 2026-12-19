//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI
import WysiwygComposer

struct FeatureSmokeFixture {
    let coordinator: CoordinatorProtocol?
    let retainedState: [Any]
}

enum FeatureSmokeFixtures {
    private enum Constants {
        static let ownUserID = RoomMemberProxyMock.mockMe.userID
        static let bridgedRoomID = "smoke-bridged-dm"
        static let bridgedContactID = "@signal_alex:beeper.local"
        static let bridgedContactName = "Alex Rivera"
        static let profileContactID = "@alex:example.org"
    }
    
    static func makeFixture(id: UITestsScreenIdentifier,
                            windowManager: SecureWindowManagerProtocol,
                            navigationRootCoordinator: NavigationRootCoordinator,
                            appSettings: AppSettings,
                            analytics: AnalyticsServiceProtocol,
                            userIndicatorController: UserIndicatorControllerProtocol) -> FeatureSmokeFixture {
        switch id {
        case .jelementSmokeSession, .jelementSmokeInbox, .jelementSmokeUnanswered, .jelementSmokeTyping, .jelementSmokeChatInfo, .jelementSmokeBridgeDirect:
            makeSmokeSession(id: id,
                             windowManager: windowManager,
                             navigationRootCoordinator: navigationRootCoordinator,
                             appSettings: appSettings,
                             analytics: analytics)
        case .jelementSmokeInboxMenu:
            InboxSmokeFixture.menu(appSettings: appSettings)
        case .jelementSmokeInboxPreferences:
            InboxSmokeFixture.preferences(appSettings: appSettings)
        case .jelementSmokeLabelPicker:
            InboxSmokeFixture.picker()
        case .jelementSmokeUserProfile:
            makeSmokeUserProfile(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeVoiceTimeline:
            makeSmokeVoiceTimeline(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeVoiceSummaryTimeline:
            makeSmokeVoiceSummaryTimeline(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeVoiceSummaryDetail:
            makeSmokeVoiceSummaryDetail(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeMediaFilesVoice:
            makeSmokeMediaFilesVoice(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeVoiceComposer:
            makeSmokeVoiceComposer(analytics: analytics)
        case .jelementSmokeReplyHistory:
            ReplyHistorySmokeFixture.makeFixture(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeHiddenVideoPoster:
            VideoPosterSmokeFixture.makeFixture(appSettings: appSettings, analytics: analytics, hidden: true)
        case .jelementSmokeVideoPoster:
            VideoPosterSmokeFixture.makeFixture(appSettings: appSettings, analytics: analytics)
        case .jelementSmokeTimelineAppearance:
            TimelineAppearanceSmokeFixture.makeFixture(appSettings: appSettings, analytics: analytics)
        default:
            fatalError("Unsupported feature smoke identifier: \(id)")
        }
    }
    
    // MARK: - Session Smoke Fixture
    
    private static func makeSmokeSession(id: UITestsScreenIdentifier,
                                         windowManager: SecureWindowManagerProtocol,
                                         navigationRootCoordinator: NavigationRootCoordinator,
                                         appSettings: AppSettings,
                                         analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let userID = Constants.ownUserID
        let userSettings = makeSmokeUserSettings(appSettings: appSettings, userID: userID)
        let localContactStore = makeIsolatedLocalContactStore()
        let inbox = id != .jelementSmokeSession
        if id == .jelementSmokeUnanswered {
            userSettings.account.inboxSelection = .init(filters: [RoomListFilter.unanswered.rawValue])
        }
        let chatBackgroundStore = makeIsolatedChatBackgroundStore()
        
        let baseRooms = switch id {
        case .jelementSmokeBridgeDirect: InboxSmokeFixture.bridgeRooms(ownUserID: userID)
        case .jelementSmokeSession: makeSmokeRooms()
        default: InboxSmokeFixture.rooms()
        }
        let summaryBridge = SmokeRoomSummaryBridge(baseRooms: baseRooms,
                                                   ownUserID: userID,
                                                   localContactStore: localContactStore)
        
        let clientProxy = makeSmokeClientProxy(userID: userID,
                                               summaryBridge: summaryBridge,
                                               localContactStore: localContactStore)
        
        let userSession = UserSessionMock(.init(clientProxy: clientProxy, userSettings: userSettings))
        if inbox { InboxSmokeFixture.configure(userSession, client: clientProxy) }
        if id == .jelementSmokeBridgeDirect {
            InboxSmokeFixture.configureBridgePhotos(userSession)
        }
        if id == .jelementSmokeChatInfo {
            userSettings.app.threadsEnabled = true
            clientProxy.roomSearchServiceRoomIDClosure = { roomID in
                guard roomID == "smoke-inbox-theatre" else { return nil }
                return RoomSearchSmokeFixture.service(roomID: roomID)
            }
        }
        if id == .jelementSmokeTyping {
            userSettings.account.sharePresence = true
            clientProxy.inboxTyping = InboxTypingServiceMock(typing: ["smoke-inbox-mira", "smoke-inbox-grace", "smoke-inbox-jo"])
        }
        userSession.chatBackgroundStore = chatBackgroundStore
        
        let appMediator = AppMediatorMock(.init())
        appMediator.windowManager = windowManager
        
        let timelineControllerFactory = TimelineControllerFactoryMock(.init())
        timelineControllerFactory.buildTimelineControllerRoomProxyInitialFocussedEventIDTimelineItemFactoryMediaProviderClosure = { _, focusID, _, _ in
            guard id == .jelementSmokeChatInfo else { return TimelineControllerMock(.init(timelineItems: TimelineFixtures.smallChunk)) }
            let items = focusID == "$balcony" ? Array(RoomSearchSmokeFixture.items.prefix(1)) : []
            return TimelineControllerMock(.init(timelineItems: items))
        }
        if id == .jelementSmokeChatInfo {
            timelineControllerFactory.buildThreadTimelineControllerThreadRootEventIDInitialFocussedEventIDRoomProxyTimelineItemFactoryMediaProviderClosure = { rootID, focusID, _, _, _ in
                let items = rootID == "$balcony" && focusID == "$doors" ? RoomSearchSmokeFixture.items : []
                return .success(TimelineControllerMock(.init(timelineKind: .thread(rootEventID: rootID), timelineItems: items)))
            }
        }
        
        timelineControllerFactory.buildPinnedEventsTimelineControllerRoomProxyTimelineItemFactoryMediaProviderClosure = { room, _, _ in
            .success(TimelineControllerMock(.init(roomProxy: room, timelineKind: .pinned, timelineItems: [])))
        }
        
        let flowParameters = CommonFlowParameters(userSession: userSession,
                                                  availableSessionsPublisher: .init([.init(userSession: userSession)]),
                                                  bugReportService: BugReportServiceMock(.init()),
                                                  timelineControllerFactory: timelineControllerFactory,
                                                  emojiProvider: EmojiProvider(userSettings: userSession.userSettings),
                                                  linkMetadataProvider: LinkMetadataProvider(),
                                                  appMediator: appMediator,
                                                  analytics: analytics,
                                                  userIndicatorController: UserIndicatorControllerMock(),
                                                  stateMachineFactory: StateMachineFactory())
        
        let flowCoordinator = UserSessionFlowCoordinator(isNewLogin: false,
                                                         navigationRootCoordinator: navigationRootCoordinator,
                                                         appLockService: AppLockService(keychainController: KeychainControllerMock(),
                                                                                        appSettings: appSettings),
                                                         flowParameters: flowParameters)
        flowCoordinator.start()
        if id == .jelementSmokeChatInfo {
            flowCoordinator.handleAppRoute(.roomDetails(roomID: "smoke-inbox-theatre"), animated: false)
        }
        
        return FeatureSmokeFixture(coordinator: nil, retainedState: [flowCoordinator, summaryBridge])
    }
    
    private static func makeSmokeUserSettings(appSettings: AppSettings, userID: String) -> UserSettings {
        let userSettings = appSettings.userSettings(for: userID)
        userSettings.account.hasRunIdentityConfirmationOnboarding = true
        userSettings.app.hasRunNotificationPermissionsOnboarding = true
        userSettings.app.analyticsConsentState = .optedOut
        userSettings.app.hasSeenNewSoundBanner = true
        userSettings.app.hasSeenMultiAccountAnnouncement = true
        userSettings.app.globalSearchEnabled = true
        userSettings.account.searchBreadcrumbs = [.query("Second"), .room(roomID: "smoke-room-1")]
        return userSettings
    }
    
    private static func makeSmokeRooms() -> [RoomSummary] {
        let bridgedContact = UserProfile(userID: Constants.bridgedContactID, displayName: Constants.bridgedContactName, avatarURL: .mockMXCUserAvatar)
        let bridgedRoom = RoomSummary.mock(id: Constants.bridgedRoomID, name: "Raw Bridge Room", activeMembersCount: 3)
            .applying(.direct(bridgedContact, joinedIDs: [Constants.ownUserID, "@signalbot:beeper.local", Constants.bridgedContactID]))
        
        return [
            .mock(id: "smoke-room-1", name: "Foundation 🔭🪐🌌"),
            .mock(id: "smoke-room-2", name: "Foundation and Empire"),
            .mock(id: "smoke-room-3", name: "Second Foundation"),
            bridgedRoom,
            .mock(id: "smoke-quiet", name: "Weekend reading", isLowPriority: true)
        ]
    }
    
    private static func members(for summary: RoomSummary) -> [RoomMemberProxyMock] {
        guard let contact = summary.bridgedContact,
              let botID = summary.bridgeRoster?.joinedIDs.subtracting([Constants.ownUserID, contact.id]).first else { return .allMembersAsAdmin }
        let own = RoomMemberProxyMock.mockMe
        own.avatarURL = nil
        return [own,
                .init(with: .init(userID: botID, displayName: "Relay Bridge Bot", avatarURL: .mockMXCImage, membership: .join)),
                .init(with: .init(userID: contact.id, displayName: contact.displayName, avatarURL: summary.id == "smoke-inbox-legacy" ? nil : contact.avatarURL, membership: .join))]
    }
    
    private static func makeSmokeClientProxy(userID: String,
                                             summaryBridge: SmokeRoomSummaryBridge,
                                             localContactStore: LocalContactStore) -> ClientProxyMock {
        let clientProxy = ClientProxyMock(.init(userID: userID,
                                                deviceID: "SMOKECLIENT",
                                                roomSummaryProvider: summaryBridge.roomSummaryProvider,
                                                defaultRoomMembers: .allMembersAsAdmin))
        clientProxy.staticRoomSummaryProvider = summaryBridge.staticRoomSummaryProvider
        clientProxy.globalSearchSummaryProvider = summaryBridge.globalSearchSummaryProvider
        clientProxy.localContactStore = localContactStore
        let notifications = NotificationSettingsProxyMock(with: .init())
        notifications.getNotificationSettingsRoomIdIsEncryptedIsOneToOneClosure = { @MainActor [weak summaryBridge] id, _, _ in
            let muted = summaryBridge?.roomSummary(for: id)?.isMuted == true
            return RoomNotificationSettingsProxyMock(with: .init(mode: muted ? .mute : .allMessages, isDefault: !muted))
        }
        notifications.setNotificationModeRoomIdModeClosure = { @MainActor [weak summaryBridge] id, mode in
            summaryBridge?.updateRoom(id) { $0.notificationMode = mode }
        }
        notifications.unmuteRoomRoomIdIsEncryptedIsOneToOneClosure = { @MainActor [weak summaryBridge] id, _, _ in
            summaryBridge?.updateRoom(id) { $0.notificationMode = .allMessages }
        }
        clientProxy.notificationSettings = notifications
        clientProxy.searchService = makeSmokeSearchService()
        clientProxy.startSearchBackfillStrategyClosure = { _ in }
        
        clientProxy.roomSummaryForIdentifierClosure = { [weak summaryBridge] identifier in
            summaryBridge?.roomSummary(for: identifier)
        }
        clientProxy.roomForIdentifierClosure = { @MainActor [weak summaryBridge] identifier in
            guard let summary = summaryBridge?.roomSummary(for: identifier) else {
                return nil
            }
            let legacy = summary.id == "smoke-inbox-legacy"
            let roomProxy = JoinedRoomProxyMock(.init(id: summary.id,
                                                      name: legacy ? "Mira Stone + 2 others" : summary.name,
                                                      isSpace: summary.isSpace,
                                                      members: members(for: summary),
                                                      ownUserID: userID))
            roomProxy.pinnedEventsTimelineReturnValue = .success(TimelineProxyMock(.init(timelineStartReached: true)))
            let details = roomProxy.infoPublisher.value
            let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(details)
            if let mock = details as? RoomInfoProxyMock {
                mock.isLowPriority = summary.isLowPriority
                mock.isFavourite = summary.isFavourite
            }
            roomProxy.infoPublisher = info.asCurrentValuePublisher()
            roomProxy.setLowPriorityClosure = { @MainActor value in
                if let mock = info.value as? RoomInfoProxyMock {
                    mock.isLowPriority = value
                    if value { mock.isFavourite = false }
                    info.send(mock)
                }
                summaryBridge?.updateRoom(identifier) { room in
                    room.isLowPriority = value
                    if value { room.isFavourite = false }
                }
                return .success(())
            }
            roomProxy.flagAsFavouriteClosure = { @MainActor value in
                if let mock = info.value as? RoomInfoProxyMock {
                    mock.isFavourite = value
                    if value { mock.isLowPriority = false }
                    info.send(mock)
                }
                summaryBridge?.updateRoom(identifier) { room in
                    room.isFavourite = value
                    if value { room.isLowPriority = false }
                }
                return .success(())
            }
            roomProxy.flagAsUnreadClosure = { @MainActor value in
                summaryBridge?.updateRoom(identifier) { $0.isMarkedUnread = value }
                return .success(())
            }
            roomProxy.loadOrFetchEventDetailsForClosure = { eventID in
                let event = TimelineEventSDKMock()
                if identifier == "smoke-inbox-theatre", eventID == "$doors" {
                    event.threadRootEventIdReturnValue = "$balcony"
                }
                return .success(event)
            }
            return .joined(roomProxy)
        }
        
        return clientProxy
    }
    
    private static func makeSmokeSearchService() -> SearchServiceProxyMock {
        let searchResultsSubject = CurrentValueSubject<[SearchServiceResult], Never>([])
        let matchingResult = SearchServiceResult(roomID: "smoke-room-3",
                                                 eventID: "$smoke-search-1",
                                                 sender: .init(id: "@alice:matrix.org", displayName: "Alice"),
                                                 content: .message(.text(.init(body: "Second Foundation telemetry check."))),
                                                 timestamp: .mock)
        
        let searchService = SearchServiceProxyMock()
        searchService.underlyingResultsPublisher = searchResultsSubject.asCurrentValuePublisher()
        searchService.underlyingPaginationStatePublisher = CurrentValueSubject(.idle(endReached: true)).asCurrentValuePublisher()
        searchService.setQueryClosure = { @MainActor query in
            let results = query.localizedCaseInsensitiveContains("second") ? [matchingResult] : []
            searchResultsSubject.send(results)
            return .success(())
        }
        searchService.paginateClosure = { }
        return searchService
    }
    
    // MARK: - User Profile Local Contact Smoke Fixture
    
    private static func makeSmokeUserProfile(appSettings: AppSettings,
                                             analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let localContactStore = makeIsolatedLocalContactStore()
        let clientProxy = ClientProxyMock(.init(userID: Constants.ownUserID))
        clientProxy.localContactStore = localContactStore
        clientProxy.profileForReturnValue = .success(UserProfile(userID: Constants.profileContactID,
                                                                 displayName: Constants.bridgedContactName))
        clientProxy.userIdentityForFallBackToServerReturnValue = .success(UserIdentityProxyMock(.init(verificationState: .verified)))
        clientProxy.directRoomForUserIDReturnValue = .success("smoke-dm")
        
        let userSession = UserSessionMock(.init(clientProxy: clientProxy,
                                                userSettings: appSettings.userSettings(for: Constants.ownUserID)))
        
        let navigationStackCoordinator = NavigationStackCoordinator()
        let coordinator = UserProfileScreenCoordinator(parameters: .init(userID: Constants.profileContactID,
                                                                         isPresentedModally: false,
                                                                         userSession: userSession,
                                                                         analytics: analytics,
                                                                         userIndicatorController: UserIndicatorControllerMock()))
        navigationStackCoordinator.setRootCoordinator(coordinator)
        
        return FeatureSmokeFixture(coordinator: navigationStackCoordinator, retainedState: [])
    }
    
    // MARK: - True Room Timeline Voice Smoke Fixtures
    
    private static func makeSmokeVoiceTimeline(appSettings: AppSettings,
                                               analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let unsupportedSource = makeMediaSource("mxc://smoke.local/timeline-unsupported")
        let retrySource = makeMediaSource("mxc://smoke.local/timeline-retry")
        let idleSource = makeMediaSource("mxc://smoke.local/timeline-idle")
        
        let states: [MediaSourceProxy: VoiceMessageTranscriptionState] = [
            unsupportedSource: VoiceMessageTranscriptionState(status: .failed(.unsupportedLanguage)),
            retrySource: VoiceMessageTranscriptionState(status: .failed(.failedTranscribing)),
            idleSource: VoiceMessageTranscriptionState(status: .idle)
        ]
        
        let transcriptsOnAction: [MediaSourceProxy: AudioTranscript] = [
            retrySource: AudioTranscript(text: "Recovered transcript after retry."),
            idleSource: AudioTranscript(text: "Meet at 5pm and bring the Q4 deck.")
        ]
        
        let items: [RoomTimelineItemProtocol] = [
            makeVoiceTimelineItem(eventID: "$smoke-voice-unsupported", senderName: "Alice", duration: 8, source: unsupportedSource),
            makeVoiceTimelineItem(eventID: "$smoke-voice-retry", senderName: "Bob", duration: 12, source: retrySource),
            makeVoiceTimelineItem(eventID: "$smoke-voice-idle", senderName: "Charlie", duration: 10, source: idleSource)
        ]
        
        return makeVoiceRoomFixture(roomID: "smoke-voice-room",
                                    roomName: "Voice Notes",
                                    items: items,
                                    states: states,
                                    transcriptsOnAction: transcriptsOnAction,
                                    appSettings: appSettings,
                                    analytics: analytics)
    }
    
    private static func makeSmokeVoiceSummaryDetail(appSettings: AppSettings,
                                                    analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let source = makeMediaSource("mxc://smoke.local/summary-transcript")
        let state = VoiceMessageTranscriptionState(status: .completed(transcript: .mockTranscript),
                                                   summaryStatus: .completed(["Arriving at 5pm and asking you to bring tomorrow’s slides."]))
        let item = makeVoiceTimelineItem(eventID: "$voice-full-text", senderName: "Alice", duration: 7, source: source)
        return makeVoiceRoomFixture(roomID: "smoke-voice-detail",
                                    roomName: "Planning",
                                    items: [item],
                                    states: [source: state],
                                    transcriptsOnAction: [:],
                                    appSettings: appSettings,
                                    analytics: analytics)
    }
    
    private static func makeSmokeVoiceSummaryTimeline(appSettings: AppSettings,
                                                      analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let completedSummarySource = makeMediaSource("mxc://smoke.local/timeline-summary-completed")
        let loadingSummarySource = makeMediaSource("mxc://smoke.local/timeline-summary-loading")
        
        let states: [MediaSourceProxy: VoiceMessageTranscriptionState] = [
            completedSummarySource: VoiceMessageTranscriptionState(status: .completed(transcript: .mockTranscript),
                                                                   summaryStatus: .completed(["Arriving at 5pm.", "Bring the slides for tomorrow’s meeting."])),
            loadingSummarySource: VoiceMessageTranscriptionState(status: .completed(transcript: AudioTranscript(text: "Long voice note awaiting summary.")),
                                                                 summaryStatus: .loading)
        ]
        
        let items: [RoomTimelineItemProtocol] = [
            makeVoiceTimelineItem(eventID: "$smoke-voice-summary-completed", senderName: "Alice", duration: 18, source: completedSummarySource),
            makeVoiceTimelineItem(eventID: "$smoke-voice-summary-loading", senderName: "Bob", duration: 24, source: loadingSummarySource)
        ]
        
        return makeVoiceRoomFixture(roomID: "smoke-voice-summary-room",
                                    roomName: "Voice Summaries",
                                    items: items,
                                    states: states,
                                    transcriptsOnAction: [:],
                                    appSettings: appSettings,
                                    analytics: analytics)
    }
    
    private static func makeVoiceRoomFixture(roomID: String,
                                             roomName: String,
                                             items: [RoomTimelineItemProtocol],
                                             states: [MediaSourceProxy: VoiceMessageTranscriptionState],
                                             transcriptsOnAction: [MediaSourceProxy: AudioTranscript],
                                             appSettings: AppSettings,
                                             analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let transcriptionService = makeVoiceTranscriptionServiceMock(states: states, transcriptsOnAction: transcriptsOnAction)
        let userSettings = appSettings.userSettings(for: Constants.ownUserID)
        let userSession = UserSessionMock(.init(voiceMessageTranscriptionService: transcriptionService,
                                                userSettings: userSettings))
        userSession.chatBackgroundStore = makeIsolatedChatBackgroundStore()
        
        let timelineController = TimelineControllerMock(.init(timelineItems: items))
        let parameters = RoomScreenCoordinatorParameters(userSession: userSession,
                                                         roomProxy: JoinedRoomProxyMock(.init(id: roomID,
                                                                                              name: roomName,
                                                                                              avatarURL: nil,
                                                                                              ownUserID: Constants.ownUserID)),
                                                         timelineController: timelineController,
                                                         mediaPlayerProvider: MediaPlayerProviderMock(),
                                                         emojiProvider: EmojiProvider(userSettings: userSettings),
                                                         linkMetadataProvider: LinkMetadataProvider(),
                                                         completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                         appMediator: AppMediatorMock(.init()),
                                                         analytics: analytics,
                                                         composerDraftService: ComposerDraftServiceMock(.init()),
                                                         timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                         userIndicatorController: UserIndicatorControllerMock())
        
        let navigationStackCoordinator = NavigationStackCoordinator()
        navigationStackCoordinator.setRootCoordinator(RoomScreenCoordinator(parameters: parameters))
        
        return FeatureSmokeFixture(coordinator: navigationStackCoordinator, retainedState: [])
    }
    
    // MARK: - Media Events Files Tab Voice Smoke Fixture
    
    private static func makeSmokeMediaFilesVoice(appSettings: AppSettings,
                                                 analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let idleSource = makeMediaSource("mxc://smoke.local/media-files-idle")
        let loadingSummarySource = makeMediaSource("mxc://smoke.local/media-files-summary-loading")
        
        let states: [MediaSourceProxy: VoiceMessageTranscriptionState] = [
            idleSource: VoiceMessageTranscriptionState(status: .idle),
            loadingSummarySource: VoiceMessageTranscriptionState(status: .completed(transcript: AudioTranscript(text: "Long voice note awaiting summary.")),
                                                                 summaryStatus: .loading)
        ]
        
        let transcriptsOnAction: [MediaSourceProxy: AudioTranscript] = [
            idleSource: AudioTranscript(text: "Meet at 5pm and bring the Q4 deck.")
        ]
        
        let transcriptionService = makeVoiceTranscriptionServiceMock(states: states, transcriptsOnAction: transcriptsOnAction)
        let userSettings = appSettings.userSettings(for: Constants.ownUserID)
        let userSession = UserSessionMock(.init(voiceMessageTranscriptionService: transcriptionService,
                                                userSettings: userSettings))
        
        let endReachedPagination = TimelinePaginationState(backward: .endReached, forward: .endReached)
        let mediaTimelineController = TimelineControllerMock(.init(timelineKind: .media(.mediaFilesScreen),
                                                                   timelineItems: [],
                                                                   paginationState: endReachedPagination))
        let filesItems: [RoomTimelineItemProtocol] = [
            TimelineFixtures.separator,
            makeVoiceTimelineItem(eventID: "$media-voice-summary-loading", senderName: "Bob", duration: 20, source: loadingSummarySource),
            makeVoiceTimelineItem(eventID: "$media-voice-idle", senderName: "Alice", duration: 10, source: idleSource)
        ]
        let filesTimelineController = TimelineControllerMock(.init(timelineKind: .media(.mediaFilesScreen),
                                                                   timelineItems: filesItems,
                                                                   paginationState: endReachedPagination))
        
        let parameters = MediaEventsTimelineScreenCoordinatorParameters(roomProxy: JoinedRoomProxyMock(.init(id: "smoke-media-files",
                                                                                                             name: "Voice Files",
                                                                                                             ownUserID: Constants.ownUserID)),
                                                                        mediaTimelineController: mediaTimelineController,
                                                                        filesTimelineController: filesTimelineController,
                                                                        userSession: userSession,
                                                                        mediaPlayerProvider: MediaPlayerProviderMock(),
                                                                        appMediator: AppMediatorMock(.init()),
                                                                        analytics: analytics,
                                                                        emojiProvider: EmojiProvider(userSettings: userSettings),
                                                                        linkMetadataProvider: LinkMetadataProvider(),
                                                                        userIndicatorController: UserIndicatorControllerMock(),
                                                                        timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        
        let navigationStackCoordinator = NavigationStackCoordinator()
        navigationStackCoordinator.setRootCoordinator(MediaEventsTimelineScreenCoordinator(parameters: parameters))
        
        return FeatureSmokeFixture(coordinator: navigationStackCoordinator, retainedState: [])
    }
    
    // MARK: - Voice Composer Pause/Resume Smoke Fixture
    
    private static func makeSmokeVoiceComposer(analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let wysiwygViewModel = WysiwygComposerViewModel(minHeight: ComposerConstant.minHeight,
                                                        maxCompressedHeight: ComposerConstant.maxHeight,
                                                        maxExpandedHeight: ComposerConstant.maxHeight,
                                                        parserStyle: .elementX)
        let composerViewModel = ComposerToolbarViewModel(roomProxy: JoinedRoomProxyMock(.init(id: "smoke-voice-composer",
                                                                                              name: "Voice Composer",
                                                                                              ownUserID: Constants.ownUserID)),
                                                         wysiwygViewModel: wysiwygViewModel,
                                                         completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                         mediaProvider: MediaProviderMock(.init()),
                                                         mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                                         userSettings: .mock(),
                                                         analyticsService: analytics,
                                                         composerDraftService: ComposerDraftServiceMock(.init()))
        
        let coordinator = VoiceComposerSmokeCoordinator(composerViewModel: composerViewModel)
        return FeatureSmokeFixture(coordinator: coordinator, retainedState: [])
    }
    
    // MARK: - Helpers
    
    private static func makeIsolatedChatBackgroundStore() -> ChatBackgroundStore {
        let directory = URL.temporaryDirectory
            .appending(path: "jelement-smoke-backgrounds-\(UUID().uuidString)", directoryHint: .isDirectory)
        return ChatBackgroundStore(directory: directory)
    }
    
    private static func makeIsolatedLocalContactStore() -> LocalContactStore {
        let file = URL.temporaryDirectory
            .appending(path: "jelement-smoke-contacts-\(UUID().uuidString)", directoryHint: .isDirectory)
            .appending(path: "Contacts.plist")
        return LocalContactStore(file: file)
    }
    
    private static func makeMediaSource(_ urlString: String) -> MediaSourceProxy {
        guard let url = URL(string: urlString) else {
            fatalError("Invalid mock MXC URL: \(urlString)")
        }
        do {
            return try MediaSourceProxy(url: url, mimeType: "audio/ogg")
        } catch {
            fatalError("Failed to construct mock media source: \(error)")
        }
    }
    
    private static func makeVoiceTimelineItem(eventID: String,
                                              senderName: String,
                                              duration: TimeInterval,
                                              source: MediaSourceProxy) -> VoiceMessageRoomTimelineItem {
        VoiceMessageRoomTimelineItem(id: .event(uniqueID: .init(eventID), eventOrTransactionID: .eventID(eventID)),
                                     timestamp: .mock,
                                     isOutgoing: false,
                                     isEditable: false,
                                     canBeRepliedTo: true,
                                     sender: .init(id: "@\(senderName.lowercased()):matrix.org", displayName: senderName),
                                     content: .init(filename: "voice-note.ogg",
                                                    duration: duration,
                                                    waveform: .mockWaveform,
                                                    source: source,
                                                    fileSize: nil,
                                                    contentType: .audio))
    }
    
    private static func makeVoiceTranscriptionServiceMock(states: [MediaSourceProxy: VoiceMessageTranscriptionState],
                                                          transcriptsOnAction: [MediaSourceProxy: AudioTranscript]) -> VoiceMessageTranscriptionServiceMock {
        let service = VoiceMessageTranscriptionServiceMock()
        service.transcriptionStateForClosure = { source in
            states[source] ?? VoiceMessageTranscriptionState()
        }
        service.transcribeVoiceMessageFromClosure = { @MainActor source in
            guard let state = states[source],
                  let transcript = transcriptsOnAction[source] else {
                return
            }
            state.status = .completed(transcript: transcript)
        }
        return service
    }
}

// MARK: - Reactive Mock Summary Bridge

/// Keeps mock room list, static, and global search summary providers synchronized with an isolated ``LocalContactStore``.
private final class SmokeRoomSummaryBridge {
    let roomSummaryProvider: RoomSummaryProviderMock
    let staticRoomSummaryProvider: RoomSummaryProviderMock
    let globalSearchSummaryProvider: RoomSummaryProviderMock
    
    private var baseRooms: [RoomSummary]
    private let ownUserID: String
    private let localContactStore: LocalContactStore
    
    private let roomListSubject: CurrentValueSubject<[RoomSummary], Never>
    private let staticRoomListSubject: CurrentValueSubject<[RoomSummary], Never>
    private let searchRoomListSubject: CurrentValueSubject<[RoomSummary], Never>
    
    private var activeRoomFilter: RoomSummaryProviderFilter = .all(filters: [])
    private var activeSearchFilter: RoomSummaryProviderFilter = .excludeAll
    private var cancellables = Set<AnyCancellable>()
    
    init(baseRooms: [RoomSummary], ownUserID: String, localContactStore: LocalContactStore) {
        self.baseRooms = baseRooms
        self.ownUserID = ownUserID
        self.localContactStore = localContactStore
        
        let initialRooms = Self.applyOverrides(to: baseRooms, ownUserID: ownUserID, store: localContactStore)
        roomListSubject = CurrentValueSubject(initialRooms.filter { !$0.isLowPriority })
        staticRoomListSubject = CurrentValueSubject(initialRooms)
        searchRoomListSubject = CurrentValueSubject([])
        
        let loadedState = CurrentValueSubject<RoomSummaryProviderState, Never>(.loaded(totalNumberOfRooms: UInt(baseRooms.count)))
            .asCurrentValuePublisher()
        
        roomSummaryProvider = RoomSummaryProviderMock()
        roomSummaryProvider.roomListPublisher = roomListSubject.asCurrentValuePublisher()
        roomSummaryProvider.statePublisher = loadedState
        
        staticRoomSummaryProvider = RoomSummaryProviderMock()
        staticRoomSummaryProvider.roomListPublisher = staticRoomListSubject.asCurrentValuePublisher()
        staticRoomSummaryProvider.statePublisher = loadedState
        
        globalSearchSummaryProvider = RoomSummaryProviderMock()
        globalSearchSummaryProvider.roomListPublisher = searchRoomListSubject.asCurrentValuePublisher()
        globalSearchSummaryProvider.statePublisher = loadedState
        
        roomSummaryProvider.setFilterClosure = { [weak self] filter in
            self?.activeRoomFilter = filter
            self?.publishAll()
        }
        globalSearchSummaryProvider.setFilterClosure = { [weak self] filter in
            self?.activeSearchFilter = filter
            self?.publishAll()
        }
        
        localContactStore.changes
            .sink { [weak self] in
                self?.publishAll()
            }
            .store(in: &cancellables)
    }
    
    func roomSummary(for identifier: String) -> RoomSummary? {
        staticRoomListSubject.value.first { $0.id == identifier }
    }
    
    func updateRoom(_ roomID: String, change: (inout RoomSummary) -> Void) {
        guard let index = baseRooms.firstIndex(where: { $0.id == roomID }) else { return }
        change(&baseRooms[index])
        publishAll()
    }
    
    private func publishAll() {
        let effectiveRooms = Self.applyOverrides(to: baseRooms, ownUserID: ownUserID, store: localContactStore)
        staticRoomListSubject.send(effectiveRooms)
        roomListSubject.send(Self.filter(effectiveRooms, using: activeRoomFilter))
        searchRoomListSubject.send(Self.filter(effectiveRooms, using: activeSearchFilter))
    }
    
    private static func applyOverrides(to rooms: [RoomSummary],
                                       ownUserID: String,
                                       store: LocalContactStore) -> [RoomSummary] {
        rooms.map { summary in
            guard let contact = summary.contact(ownUserID: ownUserID),
                  let override = store.contact(for: contact.id) else {
                return summary
            }
            return summary.applying(override, to: contact)
        }
    }
    
    private static func filter(_ rooms: [RoomSummary], using filter: RoomSummaryProviderFilter) -> [RoomSummary] {
        switch filter {
        case .excludeAll:
            return []
        case .search(let query):
            guard !query.isEmpty else { return rooms }
            return rooms.filter { $0.name.localizedCaseInsensitiveContains(query) }
        case .rooms(_, let filters), .all(let filters):
            return rooms.filter { room in
                if case .rooms(let ids, _) = filter, !ids.contains(room.id) { return false }
                guard room.isLowPriority == filters.contains(.lowPriority) else { return false }
                return filters.allSatisfy { filter in
                    switch filter {
                    case .lowPriority: room.isLowPriority
                    case .favourites: room.isFavourite
                    case .people: room.isDirect
                    case .rooms: !room.isDirect
                    case .unanswered: room.isUnanswered
                    case .unreads: room.hasUnreadNotifications || room.isMarkedUnread
                    case .mentions: room.hasUnreadMentions
                    case .invites: room.joinRequestType?.isInvite == true
                    }
                }
            }
        }
    }
}

// MARK: - Interactive Voice Composer Smoke Coordinator

/// Drives ``ComposerToolbar`` through synthetic voice recording, pause, preview, resume, and delete states without touching audio hardware.
private final class VoiceComposerSmokeCoordinator: CoordinatorProtocol {
    private let events = VoiceComposerSmokeEvents()
    private static let previewSamples: [Float] = (0..<2048).map { index in
        let t = Float(index)
        return 0.22 + 0.6 * abs(sin(t / 37) * cos(t / 19)) + 0.13 * abs(sin(t / 5))
    }
    
    private let composerViewModel: ComposerToolbarViewModel
    private var recorderState: AudioRecorderState?
    private var cancellables = Set<AnyCancellable>()
    
    init(composerViewModel: ComposerToolbarViewModel) {
        self.composerViewModel = composerViewModel
    }
    
    func start() {
        composerViewModel.actions
            .sink { [weak self] action in
                guard let self, case .voiceMessage(let voiceAction) = action else { return }
                handleVoiceAction(voiceAction)
            }
            .store(in: &cancellables)
    }
    
    func toPresentable() -> AnyView {
        AnyView(VoiceComposerSmokeView(composerContext: composerViewModel.context, events: events))
    }
    
    private func handleVoiceAction(_ action: ComposerToolbarVoiceMessageAction) {
        switch action {
        case .startRecording:
            let state = AudioRecorderState()
            recorderState = state
            composerViewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: state)))
            composerViewModel.state.voiceMessageHasAudio = true
        case .stopRecording:
            let playerState = AudioPlayerState(id: .recorderPreview,
                                               title: L10n.commonVoiceMessage,
                                               duration: 10.0)
            composerViewModel.process(timelineAction: .setMode(mode: .previewVoiceMessage(state: playerState,
                                                                                          waveform: .data(Self.previewSamples),
                                                                                          isUploading: false)))
        case .resumeRecording:
            let state = recorderState ?? AudioRecorderState()
            recorderState = state
            composerViewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: state)))
            composerViewModel.state.voiceMessageHasAudio = true
        case .cancelRecording, .deleteRecording:
            recorderState = nil
            composerViewModel.process(timelineAction: .setMode(mode: .default))
        case .seekPlayback(let progress):
            guard case .previewVoiceMessage(let player, _, _) = composerViewModel.state.composerMode else { return }
            Task { await player.updateState(progress: progress) }
        case .send:
            events.sent = true
        case .startPlayback, .pausePlayback, .scrubPlayback:
            break
        }
    }
}

@Observable
private final class VoiceComposerSmokeEvents {
    var sent = false
}

private struct VoiceComposerSmokeView: View {
    @ObservedObject var composerContext: ComposerToolbarViewModel.Context
    let events: VoiceComposerSmokeEvents
    
    var body: some View {
        ElementNavigationStack {
            VStack(spacing: 0) {
                Spacer()
                
                if events.sent {
                    Image(systemName: "checkmark.circle")
                        .accessibilityIdentifier(A11yIdentifiers.roomScreen.composerToolbar.voicePreviewSent)
                }
                ComposerToolbar(context: composerContext)
                    .padding(.top, 8)
                    .background(Color.compound.bgCanvasDefault)
            }
            .background(Color.compound.bgCanvasDefault)
            .navigationTitle("Voice Composer")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
