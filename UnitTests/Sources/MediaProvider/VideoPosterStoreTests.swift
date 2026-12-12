//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import MatrixRustSDKMocks
import SwiftUI
import Testing

struct VideoPosterStoreTests {
    private let client = ClientSDKMock()
    private let provider: MediaProvider
    
    init() {
        provider = MediaProvider(mediaLoader: MediaLoader(client: client),
                                 imageCache: MockImageCache(name: "VideoPosters"),
                                 homeserverReachabilityPublisher: nil)
        client.getCachedMediaContentMediaSourceReturnValue = VideoPosterSmokeFixture.movie
    }
    
    @Test("Repeated requests for a video without a thumbnail decode one cached first frame")
    func cachedVideo() async throws {
        let content = makeContent()
        #expect(provider.videoPosters.image(for: content.videoInfo.source) == nil)
        let first = await provider.loadVideoPoster(content)
        let second = await provider.loadVideoPoster(content)
        let image = try #require(first)
        #expect(image.size == CGSize(width: 160, height: 90))
        #expect(image === second)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 1)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
    }
    
    @Test("A broken thumbnail falls back to the video without requesting the original over the network")
    func invalidThumbnail() async {
        let content = makeContent(thumbnail: .mockThumbnail)
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = Data()
        #expect(provider.videoPosters.image(for: content.videoInfo.source) == nil)
        let image = await provider.loadVideoPoster(content)
        #expect(image?.size == CGSize(width: 160, height: 90))
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 1)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
    }
    
    @Test("A valid thumbnail avoids reading the cached video")
    func validThumbnail() async {
        let content = makeContent(thumbnail: .mockThumbnail)
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in }
        #expect(provider.videoPosters.image(for: content.videoInfo.source) == nil)
        let image = await provider.loadVideoPoster(content)
        #expect(image != nil)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
    }
    
    @Test("Unknown and large sizes wait for explicit playback", arguments: [nil, 0, 8_388_609] as [UInt?])
    func sizeLimit(size: UInt?) async {
        let content = makeContent(size: size)
        #expect(provider.videoPosters.image(for: content.videoInfo.source) == nil)
        let image = await provider.loadVideoPoster(content)
        #expect(image == nil)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
    }
    
    @Test("A decrypted preview handle replaces a failed cached poster only for its own source")
    func previewAfterFailure() async throws {
        let content = makeContent()
        client.getCachedMediaContentMediaSourceReturnValue = Data([1, 2, 3])
        let image = await provider.loadVideoPoster(content)
        #expect(image == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        try VideoPosterSmokeFixture.movie.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await provider.videoPosters.load(content.videoInfo.source, from: .unmanaged(url: url))
        #expect(provider.videoPosters.image(for: content.videoInfo.source) != nil)
        #expect(provider.videoPosters.image(for: ImageInfoProxy.mockImage.source) == nil)
    }
    
    private func makeContent(size: UInt? = UInt(VideoPosterSmokeFixture.movie.count), thumbnail: ImageInfoProxy? = nil) -> VideoRoomTimelineItemContent {
        let video = VideoInfoProxy(source: VideoInfoProxy.mockVideo.source.underlyingSource,
                                   duration: 1, width: 160, height: 90, mimeType: "video/mp4", fileSize: size)
        return .init(filename: "sample.mp4", videoInfo: video, thumbnailInfo: thumbnail)
    }
}
