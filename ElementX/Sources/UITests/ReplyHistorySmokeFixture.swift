//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI

enum ReplyHistorySmokeFixture {
    static var messages: [TextRoomTimelineItem] {
        let first = message("$station", "Shall we meet at the station?", outgoing: false)
        let second = message("$time", "Around ten?", outgoing: true, parent: first)
        let third = message("$platform", "Yes, by platform two.", outgoing: false, parent: second)
        let fourth = message("$coffee", "I’ll grab coffees on the way.", outgoing: true, parent: third)
        return [first, second, third, fourth, message("$order", "A flat white please!", outgoing: false, parent: fourth)]
    }
    
    static func makeFixture(appSettings: AppSettings, analytics: AnalyticsServiceProtocol) -> FeatureSmokeFixture {
        let userID = RoomMemberProxyMock.mockMe.userID
        let userSettings = appSettings.userSettings(for: userID)
        let client = ClientProxyMock(.init())
        client.ignoredUsersPublisher = .init([])
        let userSession = UserSessionMock(.init(clientProxy: client,
                                                userSettings: userSettings,
                                                contentScannerService: ContentScannerServiceMock(.init(scanResult: false))))
        let roomProxy = JoinedRoomProxyMock(.init(id: "smoke-reply-history",
                                                  name: "Weekend plans",
                                                  hasOngoingCall: false,
                                                  ownUserID: userID))
        roomProxy.loadOrFetchEventDetailsForReturnValue = .failure(.eventNotFound)
        let paging = ProcessInfo.processInfo.environment["UI_TESTS_REPLY_HISTORY_PAGING"] == "1"
        let items = paging ? pagedMessages(in: roomProxy) : messages
        let timelineController = TimelineControllerMock(.init(roomProxy: roomProxy, timelineItems: items))
        timelineController.sendMessageHtmlInReplyToEventIDIntentionalMentionsClosure = { [weak timelineController] body, _, parentID, _ in
            guard let timelineController else { return .success(()) }
            await MainActor.run {
                let parent = timelineController.timelineItems.first { $0.id.eventID == parentID } as? TextRoomTimelineItem
                let sent = message("$" + UUID().uuidString, body, outgoing: true, parent: parent)
                timelineController.timelineItems.append(sent)
                timelineController.callbacks.send(.updatedTimelineItems(timelineItems: timelineController.timelineItems, isSwitchingTimelines: false))
            }
            return .success(())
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
    
    static func pagedMessages(in roomProxy: JoinedRoomProxyMock) -> [TextRoomTimelineItem] {
        var items = messages
        items[0].properties.replyDetails = .notLoaded(eventID: "$older1")
        roomProxy.loadOrFetchEventDetailsForClosure = { id in
            guard let number = (1...9).first(where: { id == "$older\($0)" }) else { return .failure(.eventNotFound) }
            let event = TimelineEventSDKMock()
            event.eventIdReturnValue = id
            event.senderIdReturnValue = "@alice:matrix.org"
            event.timestampReturnValue = UInt64(1_700_000_000 - number * 86400) * 1000
            event.contentReturnValue = .messageLike(content: .roomMessage(messageType: .text(content: .init(body: "Stale preview", formatted: nil)),
                                                                          inReplyToEventId: number < 9 ? "$older\(number + 1)" : nil))
            return .success(event)
        }
        return items
    }
    
    private static func message(_ id: String, _ body: String, outgoing: Bool, parent: TextRoomTimelineItem? = nil) -> TextRoomTimelineItem {
        let reply = parent.flatMap { item in
            item.id.eventID.map { TimelineItemReplyDetails.loaded(sender: item.sender, eventID: $0, eventContent: .message(.text(item.content))) }
        }
        return TextRoomTimelineItem(id: .event(uniqueID: .init(id), eventOrTransactionID: .eventID(id)),
                                    timestamp: .mock,
                                    isOutgoing: outgoing,
                                    isEditable: outgoing,
                                    canBeRepliedTo: true,
                                    sender: outgoing ? .init(id: RoomMemberProxyMock.mockMe.userID, displayName: "Sam") : .init(id: "@alice:example.org", displayName: "Alice"),
                                    content: .init(body: body),
                                    properties: .init(replyDetails: reply))
    }
}
