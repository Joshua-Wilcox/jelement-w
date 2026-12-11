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
        timelineController.toggleReactionToClosure = { [weak timelineController] key, itemID in
            guard let timelineController,
                  let index = timelineController.timelineItems.firstIndex(where: { $0.id.eventOrTransactionID == itemID }),
                  var item = timelineController.timelineItems[index] as? TextRoomTimelineItem else { return }
            item.properties.reactions = toggledReactions(item.properties.reactions, key: key, userID: userID)
            timelineController.timelineItems[index] = item
            timelineController.callbacks.send(.updatedTimelineItems(timelineItems: timelineController.timelineItems, isSwitchingTimelines: false))
        }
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
    
    private static func toggledReactions(_ reactions: [AggregatedReaction], key: String, userID: String) -> [AggregatedReaction] {
        var reactions = reactions
        if let index = reactions.firstIndex(where: { $0.key == key }) {
            let reaction = reactions[index]
            var senders = reaction.senders
            if senders.contains(where: { $0.id == userID }) {
                senders.removeAll { $0.id == userID }
            } else {
                senders.append(.init(id: userID, timestamp: .mock))
            }
            if senders.isEmpty {
                reactions.remove(at: index)
            } else {
                reactions[index] = .init(accountOwnerID: userID, key: key, senders: senders)
            }
        } else {
            reactions.append(.init(accountOwnerID: userID, key: key, senders: [.init(id: userID, timestamp: .mock)]))
        }
        return reactions
    }
}
