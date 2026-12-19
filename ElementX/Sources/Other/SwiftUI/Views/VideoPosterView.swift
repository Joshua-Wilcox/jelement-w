//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VideoPosterView: View {
    @Environment(\.shouldAutomaticallyLoadImages) private var loadAutomatically
    let content: VideoRoomTimelineItemContent
    let mediaProvider: MediaProviderProtocol?
    
    var body: some View {
        if loadAutomatically {
            Poster(content: content, provider: mediaProvider)
                .id(content)
                .id((mediaProvider as? MediaProvider).map { ObjectIdentifier($0.videoPosters) })
        } else {
            Color.compound.bgSubtleSecondary
        }
    }
    
    private struct Poster: View {
        let content: VideoRoomTimelineItemContent
        let provider: MediaProviderProtocol?
        @State private var thumbnail: UIImage?
        
        private var mediaProvider: MediaProvider? { provider as? MediaProvider }
        
        private var image: UIImage? {
            if let mediaProvider { return mediaProvider.videoPosters.image(for: content.videoInfo.source) ?? thumbnail }
            return provider?.imageFromSource(content.thumbnailInfo?.source, size: content.thumbnailInfo?.size)
        }
        
        var body: some View {
            JelementStyle.Conversation.videoCanvas.overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let hash = content.blurhash, let blur = UIImage(blurHash: hash, size: CGSize(width: 10, height: 10)) {
                    Image(uiImage: blur).resizable()
                }
            }
            .clipped()
            .task { await load() }
        }
        
        private func load() async {
            guard image == nil, let mediaProvider else { return }
            let result = await mediaProvider.loadVideoPoster(content)
            guard !Task.isCancelled else { return }
            thumbnail = result
        }
    }
}

struct VideoDurationBadge: View {
    let duration: TimeInterval?
    let showsPlayIcon: Bool
    
    var body: some View {
        if showsPlayIcon || (duration ?? 0) > 0 {
            HStack(spacing: 3) {
                if showsPlayIcon {
                    CompoundIcon(\.playSolid, size: .custom(12), relativeTo: .compound.bodyXSSemibold)
                }
                if let duration, duration.isFinite, duration > 0 {
                    Text(Self.formatted(duration))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .font(.compound.bodyXSSemibold)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(.white)
            .padding(.vertical, 3)
            .padding(.horizontal, 7)
            .background(JelementStyle.Conversation.videoControl, in: Capsule())
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
    
    static func formatted(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let duration = Duration.seconds(seconds)
        let pattern: Duration.TimeFormatStyle.Pattern = duration >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond
        return duration.formatted(.time(pattern: pattern))
    }
}
