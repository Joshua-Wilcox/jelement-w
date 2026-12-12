//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct TimelineAppearance_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        timeline(groupViewModel)
            .environment(\.colorScheme, .light)
            .previewDisplayName("Group conversation · Light")
        
        timeline(groupViewModel, background: .colour(.purple))
            .environment(\.colorScheme, .dark)
            .previewDisplayName("Group conversation · Dark wallpaper")
        
        timeline(directViewModel)
            .environment(\.colorScheme, .light)
            .previewDisplayName("Direct conversation")
        
        timeline(groupViewModel)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Group conversation · Accessibility text size")
        
        timeline(warningsViewModel)
            .environment(\.colorScheme, .dark)
            .previewDisplayName("Send and scanning failures")
    }
    
    private static let groupViewModel = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: TimelineAppearanceSamples.messages)))
    
    private static let directViewModel: TimelineViewModel = {
        let roomProxy = JoinedRoomProxyMock(.init(name: "Alice", isDirect: true, hasOngoingCall: false, members: [.mockMe, .mockAlice]))
        return TimelineViewModel.mock(timelineController: .init(.init(timelineItems: Array(TimelineAppearanceSamples.messages.prefix(5)))),
                                      roomProxy: roomProxy)
    }()
    
    private static let warningsViewModel = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: TimelineAppearanceSamples.warnings)),
                                                                  contentScannerService: ContentScannerServiceMock(.init(scanResult: false)))
    
    private static func timeline(_ viewModel: TimelineViewModel, background: ChatBackground = .standard) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(viewModel.state.timelineState.itemViewStates) { item in
                    RoomTimelineItemView(viewState: item)
                }
            }
        }
        .background {
            if background == .standard {
                Color.compound.bgCanvasDefault
            } else {
                ChatBackgroundSurface(background: background)
            }
        }
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
    }
}

enum TimelineAppearanceSamples {
    static let station = "Can we meet by the station?"
    private static let alice = TimelineItemSender(id: "@alice:example.org", displayName: "Alice")
    private static let bob = TimelineItemSender(id: "@bob:example.org", displayName: "Bob")
    private static let ownSender = TimelineItemSender(id: RoomMemberProxyMock.mockMe.userID)
    private static let textBuilder = AttributedStringBuilder(cacheKey: "TimelineAppearance", mentionBuilder: MentionBuilder())
    
    static var messages: [RoomTimelineItemProtocol] {
        let first = text("first", station, sender: alice)
        let reply = TimelineItemReplyDetails.loaded(sender: alice,
                                                    eventID: eventID("first"),
                                                    eventContent: .message(.text(first.content)))
        let html = "<p>I’ll bring a printed copy of the <code>schedule.pdf</code> file.</p>"
        
        return [
            first,
            text("middle", "The café opens at ten.", sender: alice),
            text("last", "I’ll get us a table.", sender: alice),
            text("reply", "See you there!", sender: ownSender, properties: .init(replyDetails: reply)),
            text("link", "Here’s the link again https://example.org", sender: ownSender),
            text("emoji", "☕️ 🎉", sender: bob, shouldBoost: true),
            text("rich", "I’ll bring a printed copy of the schedule.pdf file.", sender: ownSender, html: html),
            text("reaction", "I've checked the opening times.", sender: bob, properties: .init(reactions: reactions))
        ]
    }
    
    static var warnings: [RoomTimelineItemProtocol] {
        [
            text("unsent", "This message could not be sent.", sender: ownSender, properties: .init(deliveryStatus: .sendingFailed(.unknown(reason: nil)))),
            FileRoomTimelineItem(id: identifier("attachment"),
                                 timestamp: .mock,
                                 isOutgoing: true,
                                 isEditable: false,
                                 canBeRepliedTo: true,
                                 sender: ownSender,
                                 content: .init(filename: "schedule.pdf",
                                                caption: "Here’s the schedule.",
                                                formattedCaption: nil,
                                                source: try? MediaSourceProxy(url: .mockMXCFile, mimeType: nil),
                                                fileSize: 3 * 1024 * 1024,
                                                thumbnailSource: nil,
                                                contentType: nil))
        ]
    }
    
    private static var reactions: [AggregatedReaction] {
        let userID = RoomMemberProxyMock.mockMe.userID
        return (Array(AggregatedReaction.mockReactions.prefix(4)) + [.mockReactionWithLongText, .mockReactionWithLongTextRTL])
            .enumerated().map { index, reaction in
                .init(accountOwnerID: userID,
                      key: reaction.key,
                      senders: reaction.senders + (index == 0 ? [.init(id: userID, timestamp: .mock)] : []))
            }
    }
    
    private static func text(_ id: String,
                             _ body: String,
                             sender: TimelineItemSender,
                             shouldBoost: Bool = false,
                             html: String? = nil,
                             properties: RoomTimelineItemProperties = .init()) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: identifier(id),
                             timestamp: .mock,
                             isOutgoing: sender == ownSender,
                             isEditable: sender == ownSender,
                             canBeRepliedTo: true,
                             shouldBoost: shouldBoost,
                             sender: sender,
                             content: .init(body: body,
                                            formattedBody: html != nil ? textBuilder.fromHTML(html) : textBuilder.fromPlain(body),
                                            formattedBodyHTMLString: html),
                             properties: properties)
    }
    
    private static func identifier(_ id: String) -> TimelineItemIdentifier {
        .event(uniqueID: .init(id), eventOrTransactionID: .eventID(eventID(id)))
    }
    
    private static func eventID(_ id: String) -> String {
        "$appearance-\(id)"
    }
}
