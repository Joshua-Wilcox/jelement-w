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
            thumbnail ?? provider?.imageFromSource(content.thumbnailInfo?.source, size: content.thumbnailInfo?.size)
                ?? mediaProvider?.videoPosters.image(for: content.videoInfo.source)
        }
        
        var body: some View {
            Color.compound.bgSubtleSecondary.overlay {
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
