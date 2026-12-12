//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VideoMediaEventsTimelineView: View {
    @Environment(\.timelineContext) private var context
    @Environment(\.shouldAutomaticallyLoadImages) private var loadAutomatically
    let timelineItem: VideoRoomTimelineItem
    
    var body: some View {
        ContentScanningView(contentScannerService: context?.contentScannerService,
                            mediaSource: timelineItem.content.videoInfo.source,
                            thumbnailSource: timelineItem.content.thumbnailInfo?.source) {
            Color.clear // Let the image aspect fill in place
                .aspectRatio(1, contentMode: .fill)
                .overlay {
                    if loadAutomatically {
                        VideoPosterView(content: timelineItem.content, mediaProvider: context?.mediaProvider)
                            .mediaGalleryTimelineAspectRatio(imageInfo: timelineItem.content.posterLayout)
                    } else {
                        Color.compound.bgSubtleSecondary
                    }
                }
                .clipped()
                .overlay(alignment: .bottom) { overlay }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.commonVideo)
        } scanningContent: {
            ScanningMediaEventsTimelineView()
        } unsafeContent: { failure in
            UnsafeMediaEventsTimelineView(failure: failure)
        }
    }
    
    var overlay: some View {
        HStack(spacing: 0) {
            CompoundIcon(\.videoCallSolid)
            Spacer()
            Text(Duration.seconds(timelineItem.content.videoInfo.duration).formatted(.time(pattern: .minuteSecond)))
        }
        .padding(8)
        .background {
            LinearGradient(stops: [.init(color: .clear, location: 0.0),
                                   .init(color: .compound.bgCanvasDefault, location: 1.0)],
                           startPoint: .top,
                           endPoint: .bottom)
        }
        .font(.compound.bodyXSSemibold)
        .foregroundStyle(.compound.textPrimary)
    }
}

struct VideoMediaEventsTimelineView_Previews: PreviewProvider, TestablePreview {
    static let viewModel = TimelineViewModel.mock
    
    static var previews: some View {
        HStack(spacing: 8) {
            VideoMediaEventsTimelineView(timelineItem: makeTimelineItem())
                .frame(width: 100, height: 100)
            VideoMediaEventsTimelineView(timelineItem: makeTimelineItem(thumbnail: nil))
                .frame(width: 100, height: 100)
        }
        .environmentObject(viewModel.context)
        .environment(\.timelineContext, viewModel.context)
        .previewLayout(.sizeThatFits)
        .background(.black)
    }
    
    private static func makeTimelineItem(thumbnail: ImageInfoProxy? = .mockVideoThumbnail) -> VideoRoomTimelineItem {
        VideoRoomTimelineItem(id: .randomEvent,
                              timestamp: .mock,
                              isOutgoing: false,
                              isEditable: false,
                              canBeRepliedTo: true,
                              sender: .init(id: "Bob"),
                              content: .init(filename: "video.mp4",
                                             videoInfo: .mockVideo,
                                             thumbnailInfo: thumbnail))
    }
}
