//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI
import Testing

struct VideoPosterStoreTests {
    private let client = ClientSDKMock()
    private let reachability = CurrentValueSubject<HomeserverReachability, Never>(.reachable)
    private let provider: MediaProvider
    
    init() {
        provider = MediaProvider(mediaLoader: MediaLoader(client: client),
                                 imageCache: MockImageCache(name: "VideoPosters"),
                                 homeserverReachabilityPublisher: reachability.asCurrentValuePublisher())
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = Data()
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
    
    @Test("Unknown and large videos only request a sized poster", arguments: [nil, 0, 8_388_609] as [UInt?])
    func sizeLimit(size: UInt?) async {
        let content = makeContent(size: size)
        #expect(provider.videoPosters.image(for: content.videoInfo.source) == nil)
        let image = await provider.loadVideoPoster(content)
        #expect(image == nil)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 1)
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
    
    @Test("Cold plain videos request a static server poster after a missing or broken thumbnail", arguments: [false, true])
    func coldVideo(broken: Bool) async throws {
        let content = makeContent(thumbnail: broken ? .mockThumbnail : nil)
        client.getCachedMediaContentMediaSourceReturnValue = nil
        let png = Self.png
        let url = content.videoInfo.source.underlyingSource.url()
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedClosure = { @Sendable source, _, _, _ in
            source.url() == url ? png : Data()
        }
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
        let image = await provider.loadVideoPoster(content)
        #expect(image != nil)
        let requests = client.getMediaThumbnailMediaSourceWidthHeightAnimatedReceivedInvocations
        #expect(requests.count == (broken ? 2 : 1))
        let request = try #require(requests.last)
        #expect(request.width == 640 && request.height == 640 && !request.animated)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
    }
    
    @Test("Encrypted and FLOE originals never become thumbnail requests", arguments: ["v2", "com.beeper.floe.v1"])
    func encryptedVideo(version: String) async throws {
        let source = try Self.encryptedSource(version: version)
        client.getCachedMediaContentMediaSourceReturnValue = nil
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = Self.png
        let video = makeContent(source: source)
        let image = await provider.loadVideoPoster(video)
        #expect(image == nil)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
        let thumbnail = try ImageInfoProxy(source: Self.encryptedSource(version: version, id: "poster"), width: nil, height: nil,
                                           mimeType: "image/jpeg", fileSize: 300)
        let poster = await provider.loadVideoPoster(makeContent(thumbnail: thumbnail, source: source))
        #expect(poster != nil)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 1)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedReceivedArguments?.mediaSource.url() == thumbnail.source.underlyingSource.url())
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
    }
    
    @Test("A local echo uses its separate thumbnail without reading the oversized original")
    func localEcho() async throws {
        let local = try MediaSource.fromUrl(url: "mxc://send-queue.localhost/movie")
        let thumbnail = try ImageInfoProxy(source: MediaSource.fromUrl(url: "mxc://send-queue.localhost/poster"),
                                           width: 800, height: 450, mimeType: "image/jpeg", fileSize: 4096)
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = Self.png
        let missing = await provider.loadVideoPoster(makeContent(size: 10_000_000, source: local))
        #expect(missing == nil)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
        let image = await provider.loadVideoPoster(makeContent(size: 10_000_000, thumbnail: thumbnail, source: local))
        #expect(image != nil)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        let request = try #require(client.getMediaThumbnailMediaSourceWidthHeightAnimatedReceivedArguments)
        #expect(request.mediaSource.url() == thumbnail.source.underlyingSource.url())
        #expect(request.width == 800 && request.height == 450)
    }
    
    @Test("Offline cache misses retry once on reconnection unless cancelled", arguments: [true, false])
    func offline(cancel: Bool) async throws {
        reachability.send(.unreachable)
        client.getCachedMediaContentMediaSourceReturnValue = nil
        let (attempts, continuation) = AsyncStream<Void>.makeStream()
        let png = Self.png
        let connection = reachability.asCurrentValuePublisher()
        client.getMediaThumbnailMediaSourceWidthHeightAnimatedClosure = { @Sendable _, _, _, _ in
            let data = connection.value == .reachable ? png : Data()
            continuation.yield()
            return data
        }
        let firstAttempt = deferFulfillment(attempts) { _ in true }
        let task = Task { await provider.loadVideoPoster(makeContent()) }
        defer {
            task.cancel()
            continuation.finish()
        }
        try await firstAttempt.fulfill()
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 1)
        if cancel { task.cancel() }
        reachability.send(.reachable)
        let image = await task.value
        #expect((image == nil) == cancel)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == (cancel ? 1 : 2))
    }
    
    @Test("A cached first frame is available offline without waiting for a thumbnail")
    func offlineCache() async {
        reachability.send(.unreachable)
        let image = await provider.loadVideoPoster(makeContent(thumbnail: .mockThumbnail))
        #expect(image?.size == CGSize(width: 160, height: 90))
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
    }
    
    @Test("Missing or malformed dimensions fall back to valid video metadata or the default layout", arguments: [nil, 0, UInt64.max] as [UInt64?])
    func dimensions(width: UInt64?) {
        let thumbnail = ImageInfoProxy(source: ImageInfoProxy.mockThumbnail.source, width: width, height: 90, mimeType: nil, fileSize: nil)
        #expect(makeContent(thumbnail: thumbnail).posterLayout?.size == CGSize(width: 160, height: 90))
        #expect(makeContent(thumbnail: thumbnail, width: width).posterLayout == nil)
    }
    
    private static var png: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in }
    }
    
    private static func encryptedSource(version: String, id: String = "video") throws -> MediaSource {
        let fields = version == "v2" ?
            #" "key":{"kty":"oct","key_ops":["encrypt","decrypt"],"alg":"A256CTR","k":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","ext":true},"iv":"AAAAAAAAAAAAAAAAAAAAAA","hashes":{"sha256":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"} "# :
            #" "floe_key":"synthetic","floe_header":"synthetic" "#
        return try MediaSource.fromJson(json: #"{"file":{"url":"mxc://example.org/\#(id)","v":"\#(version)",\#(fields)}}"#)
    }
    
    private func makeContent(size: UInt? = UInt(VideoPosterSmokeFixture.movie.count), thumbnail: ImageInfoProxy? = nil,
                             source: MediaSource = VideoInfoProxy.mockVideo.source.underlyingSource, width: UInt64? = 160) -> VideoRoomTimelineItemContent {
        let video = VideoInfoProxy(source: source, duration: 1, width: width, height: 90, mimeType: "video/mp4", fileSize: size)
        return .init(filename: "sample.mp4", videoInfo: video, thumbnailInfo: thumbnail)
    }
}
