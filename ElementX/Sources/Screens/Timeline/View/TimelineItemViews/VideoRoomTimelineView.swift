//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VideoRoomTimelineView: View {
    @Environment(\.timelineContext) private var context
    let timelineItem: VideoRoomTimelineItem
    
    @Environment(\.shouldAutomaticallyLoadImages) private var loadAutomatically
    @State private var revealed: VideoRoomTimelineItemContent?
    @State private var contentScanningFailure: ContentScanningFailure?
    
    private var visible: Bool { loadAutomatically || revealed == timelineItem.content }
    
    private var hasMediaCaption: Bool {
        timelineItem.content.caption != nil
    }
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            // The caption sits 8pts below the content scanner failure placeholder, 4pts below the media.
            VStack(alignment: .leading, spacing: contentScanningFailure == nil ? 4 : 8) {
                ContentScanningView(contentScannerService: context?.contentScannerService,
                                    mediaSource: timelineItem.content.videoInfo.source,
                                    thumbnailSource: timelineItem.content.thumbnailInfo?.source) {
                    Button {
                        if visible {
                            context?.send(viewAction: .mediaTapped(itemID: timelineItem.id))
                        } else {
                            revealed = timelineItem.content
                        }
                    } label: {
                        thumbnail
                            .timelineMediaFrame(imageInfo: timelineItem.content.posterLayout)
                            .clipShape(RoundedRectangle(cornerRadius: hasMediaCaption ? 6 : 0))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(visible ? L10n.commonVideo : UntranslatedL10n.a11yShowVideoIos)
                    .accessibilityValue(VideoDurationBadge.formatted(timelineItem.content.videoInfo.duration))
                    .accessibilityHint(visible ? L10n.a11yPlay : L10n.actionShow)
                } scanningContent: {
                    placeholder
                        .overlay { ProgressView() }
                        .timelineMediaFrame(imageInfo: timelineItem.content.posterLayout)
                } unsafeContent: { failure in
                    ContentScanningFailureView(failure: failure)
                }
                
                if let attributedCaption = timelineItem.content.formattedCaption {
                    FormattedBodyText(attributedString: attributedCaption,
                                      trailingReservedSize: timelineItem.trailingReservedSize,
                                      boostFontSize: timelineItem.shouldBoost)
                } else if let caption = timelineItem.content.caption {
                    FormattedBodyText(text: caption,
                                      trailingReservedSize: timelineItem.trailingReservedSize,
                                      boostFontSize: timelineItem.shouldBoost)
                }
            }
            .onChange(of: loadAutomatically) { revealed = nil }
            .onChange(of: timelineItem.content) { revealed = nil }
            .onPreferenceChange(ContentScanningFailurePreferenceKey.self) { contentScanningFailure = $0 }
        }
    }
    
    @ViewBuilder
    var thumbnail: some View {
        if visible {
            VideoPosterView(content: timelineItem.content, mediaProvider: context?.mediaProvider)
                .environment(\.shouldAutomaticallyLoadImages, visible)
                .overlay { playIcon }
                .overlay(alignment: .bottomLeading) {
                    VideoDurationBadge(duration: timelineItem.content.videoInfo.duration, showsPlayIcon: false)
                }
        } else {
            JelementStyle.Conversation.videoCanvas.overlay {
                Label(L10n.actionShow, icon: \.visibilityOn)
                    .font(.compound.bodyMDSemibold)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(JelementStyle.Conversation.videoControl, in: Capsule())
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }
    
    var playIcon: some View {
        CompoundIcon(\.playSolid, size: .medium, relativeTo: .compound.headingLG)
            .foregroundStyle(.white)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(12)
            .background(JelementStyle.Conversation.videoControl, in: Circle())
            .overlay { Circle().stroke(.white.opacity(0.35)) }
    }
    
    var placeholder: some View {
        Rectangle()
            .foregroundStyle(timelineItem.isOutgoing ? .compound._bgBubbleOutgoing : .compound._bgBubbleIncoming)
            .opacity(0.3)
    }
}

struct VideoRoomTimelineView_Previews: PreviewProvider, TestablePreview {
    static let viewModel = TimelineViewModel.mock
    static let scanningViewModel = TimelineViewModel.mock(contentScannerService: ContentScannerServiceMock(.init(scanResult: nil)))
    static let unsafeViewModel = TimelineViewModel.mock(contentScannerService: ContentScannerServiceMock(.init(scanResult: false)))
    
    static var previews: some View {
        ScrollView {
            VStack(spacing: 20.0) {
                VideoRoomTimelineView(timelineItem: makeTimelineItem())
                VideoRoomTimelineView(timelineItem: makeTimelineItem(isEdited: true))
                
                VideoRoomTimelineView(timelineItem: makeTimelineItem(caption: "This is a great video 😎"))
                VideoRoomTimelineView(timelineItem: makeTimelineItem(caption: "This is a great video with a really long multiline caption",
                                                                     isEdited: true))
            }
        }
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
        .previewLayout(.fixed(width: 390, height: 975))
        .padding(.bottom, 20)
        
        VStack(spacing: 20) {
            VideoRoomTimelineView(timelineItem: makeTimelineItem(thumbnail: nil))
            VideoRoomTimelineView(timelineItem: makeTimelineItem(thumbnail: nil))
                .environment(\.shouldAutomaticallyLoadImages, false)
        }
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
        .previewDisplayName("Missing thumbnail and hidden media")
        
        VStack(spacing: 20.0) {
            VideoRoomTimelineView(timelineItem: makeTimelineItem())
                .environmentObject(scanningViewModel.context)
                .environment(\.timelineContext, scanningViewModel.context)
            VideoRoomTimelineView(timelineItem: makeTimelineItem(caption: "This is an unsafe video."))
                .environmentObject(unsafeViewModel.context)
                .environment(\.timelineContext, unsafeViewModel.context)
        }
        .environmentObject(viewModel.context)
        .previewDisplayName("Content Scanner")
    }
    
    private static func makeTimelineItem(caption: String? = nil, isEdited: Bool = false, thumbnail: ImageInfoProxy? = .mockVideoThumbnail) -> VideoRoomTimelineItem {
        VideoRoomTimelineItem(id: .randomEvent,
                              timestamp: .mock,
                              isOutgoing: false,
                              isEditable: false,
                              canBeRepliedTo: true,
                              sender: .init(id: "Bob"),
                              content: .init(filename: "video.mp4",
                                             caption: caption,
                                             videoInfo: .mockVideo,
                                             thumbnailInfo: thumbnail,
                                             blurhash: thumbnail == nil ? nil : "L%KUc%kqS$RP?Ks,WEf8OlrqaekW"),
                              properties: .init(isEdited: isEdited))
    }
}
