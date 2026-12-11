//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

enum TimelineAppearanceSmokeFixture {
    static func makeFixture(appSettings: AppSettings, analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let userID = RoomMemberProxyMock.mockMe.userID
        let userSettings = appSettings.userSettings(for: userID)
        let userSession = UserSessionMock(.init(userSettings: userSettings,
                                                contentScannerService: ContentScannerServiceMock(.init(scanResult: false))))
        let roomProxy = JoinedRoomProxyMock(.init(id: "smoke-timeline-appearance",
                                                  name: "Weekend plans",
                                                  hasOngoingCall: false,
                                                  pinnedEventIDs: ["$appearance-first"],
                                                  ownUserID: userID))
        let items = TimelineAppearanceSamples.messages + TimelineAppearanceSamples.warnings
        let timelineController = TimelineControllerMock(.init(roomProxy: roomProxy, timelineItems: items))
        let parameters = RoomScreenCoordinatorParameters(userSession: userSession,
                                                         roomProxy: roomProxy,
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
}
