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
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = Data()
        client.getCachedMediaContentMediaSourceReturnValue = VideoPosterSmokeFixture.movie
        client.getCachedMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = nil
    }
    
    @Test("An explicitly opened video reuses its first frame without reading the URL-only SDK cache")
    func openedVideo() async throws {
        let content = makeContent()
        try await seedFrame(content)
        let first = await provider.loadVideoPoster(content)
        let second = await provider.loadVideoPoster(content)
        let image = try #require(first)
        #expect(image.size == CGSize(width: 160, height: 90))
        #expect(image === second)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
    }
    
    @Test("Only local video echoes use SDK files whose cache keys omit encryption descriptors", arguments: [true, false])
    func playbackCache(local: Bool) async throws {
        let source = try local ? MediaSource.fromUrl(url: "mxc://send-queue.localhost/tmp") : Self.encryptedSource(version: "v2")
        let video = MediaSourceProxy(source: source, mimeType: "video/mp4")
        client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirClosure = { @Sendable _, _, _, _, _ in
            throw MediaLoaderError.unexpectedResponse
        }
        _ = await provider.loadVideoForPlayback(video, filename: nil)
        let arguments = try #require(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirReceivedArguments)
        #expect(arguments.useCache == local)
    }
    
    @Test("Poster requests respect the concurrency limit")
    func posterLimit() async throws {
        let loader = MediaLoader(client: client)
        let gate = PosterDownloadGate()
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightClosure = { @Sendable _, _, _, _ in
            try await gate.load()
        }
        let ready = deferFulfillment(gate.active) { $0 >= 3 }
        let requests = try (0..<6).map { index in
            let url = try #require(URL(string: "mxc://example.org/movie-\(index)"))
            let video = try MediaSourceProxy(url: url, mimeType: nil)
            return Task { try await loader.videoThumbnail(for: video, thumbnail: nil, width: 300, height: 200) }
        }
        defer { gate.release() }
        try await ready.fulfill()
        gate.release()
        for request in requests {
            let result = try await request.value
            #expect(result == Data([42]))
        }
        #expect(gate.peak == 3)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 6)
    }
    
    @Test("A malformed or oversized thumbnail never falls through to an original download", arguments: [0, 10, 4 * 1024 * 1024 + 1])
    func invalidThumbnail(_ length: Int) async {
        let content = makeContent(thumbnail: .mockThumbnail)
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = Data(repeating: 0, count: length)
        let image = await provider.loadVideoPoster(content)
        #expect(image == nil)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 2)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
    }
    
    @Test("A valid thumbnail avoids reading the cached video")
    func validThumbnail() async {
        let content = makeContent(thumbnail: .mockThumbnail)
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { _ in }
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
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 1)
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
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightClosure = { @Sendable source, thumbnail, _, _ in
            source.url() == url && thumbnail == nil ? png : Data()
        }
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
        let image = await provider.loadVideoPoster(content)
        #expect(image != nil)
        let requests = client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReceivedInvocations
        #expect(requests.count == (broken ? 2 : 1))
        let request = try #require(requests.last)
        #expect(request.width == 640 && request.height == 640 && request.thumbnailSource == nil)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
    }
    
    @Test("Encrypted and FLOE originals never become thumbnail requests", arguments: ["v2", "com.beeper.floe.v1"])
    func encryptedVideo(version: String) async throws {
        let source = try Self.encryptedSource(version: version)
        client.getCachedMediaContentMediaSourceReturnValue = nil
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = Self.png
        let video = makeContent(source: source)
        let image = await provider.loadVideoPoster(video)
        #expect(image == nil)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
        let sourceThumb = try Self.encryptedSource(version: version, id: "poster")
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = Self.png
        for size: UInt? in [nil, 1, 9_000_000] {
            let thumbnail = ImageInfoProxy(source: sourceThumb, width: nil, height: nil, mimeType: "image/jpeg", fileSize: size)
            let image = await provider.loadVideoPoster(makeContent(thumbnail: thumbnail, source: source))
            #expect((image != nil) == ((size ?? 0) <= 4 * 1024 * 1024))
        }
        let requests = client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReceivedInvocations
        #expect(requests.count == 1)
        #expect(requests.first?.thumbnailSource?.url() == sourceThumb.url())
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
        #expect(client.getMediaThumbnailMediaSourceWidthHeightAnimatedCallsCount == 0)
        #expect(client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirCallsCount == 0)
    }
    
    @Test("Changing the encryption descriptor on the same MXC invalidates the verdict, request and decoded poster")
    func descriptorIdentity() async throws {
        let first = try makeContent(source: Self.encryptedSource(version: "v2"))
        let other = try makeContent(source: Self.encryptedSource(version: "com.beeper.floe.v1"))
        let received = first.videoInfo.source
        let replacement = other.videoInfo.source
        #expect(received.url == replacement.url)
        #expect(received != replacement)
        let proxy = ContentScannerProxyMock()
        proxy.scanMediaSourceReturnValue = .success(true)
        let service = ContentScannerService(contentScannerProxy: proxy)
        let safe = try await service.loadScanResultFromSource(received).get()
        #expect(safe)
        #expect(service.scanResultFromSource(replacement) == nil)
        let firstRequest = ContentScanRequest(scanner: service, sources: [received])
        let secondRequest = ContentScanRequest(scanner: service, sources: [replacement])
        #expect(firstRequest != secondRequest)
        proxy.scanMediaSourceReturnValue = .success(false)
        let unsafe = try await service.loadScanResultFromSource(replacement).get()
        #expect(!unsafe)
        #expect(service.scanResultFromSource(received) == true)
        try await seedFrame(first)
        let image = await provider.loadVideoPoster(first)
        #expect(image != nil)
        #expect(provider.videoPosters.image(for: replacement) == nil)
    }
    
    @Test("Plain aliases of an encrypted video cannot cause a thumbnail request against the original")
    func aliasedOriginal() async throws {
        let source = try Self.encryptedSource(version: "v2")
        let alias = try MediaSource.fromUrl(url: source.url())
        let thumbnail = ImageInfoProxy(source: alias, width: 320, height: 240, mimeType: "image/jpeg", fileSize: 500)
        client.getCachedMediaContentMediaSourceReturnValue = nil
        let image = await provider.loadVideoPoster(makeContent(thumbnail: thumbnail, source: source))
        #expect(image == nil)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
    }
    
    @Test("A local echo uses its separate thumbnail without reading the oversized original")
    func localEcho() async throws {
        let local = try MediaSource.fromUrl(url: "mxc://send-queue.localhost/movie")
        let thumbnail = try ImageInfoProxy(source: MediaSource.fromUrl(url: "mxc://send-queue.localhost/poster"),
                                           width: 800, height: 450, mimeType: "image/jpeg", fileSize: 4096)
        client.getCachedMediaThumbnailMediaSourceWidthHeightAnimatedReturnValue = Self.png
        let missing = await provider.loadVideoPoster(makeContent(size: 10_000_000, source: local))
        #expect(missing == nil)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
        let image = await provider.loadVideoPoster(makeContent(size: 10_000_000, thumbnail: thumbnail, source: local))
        #expect(image != nil)
        #expect(client.getCachedMediaContentMediaSourceCallsCount == 0)
        let request = try #require(client.getCachedMediaThumbnailMediaSourceWidthHeightAnimatedReceivedArguments)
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
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightClosure = { @Sendable _, _, _, _ in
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
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 1)
        if cancel { task.cancel() }
        reachability.send(.reachable)
        let image = await task.value
        #expect((image == nil) == cancel)
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == (cancel ? 1 : 2))
    }
    
    @Test("A remote poster waits for normal sync and honours cancellation before calling the SDK", arguments: [true, false])
    func syncBarrier(cancel: Bool) async throws {
        let synced = CurrentValueSubject<Bool, Never>(false)
        let (observations, continuation) = AsyncStream<Void>.makeStream()
        let sync: CurrentValuePublisher<Bool, Never> = synced.asCurrentValuePublisher().map { @Sendable ready in
            if !ready { continuation.yield() }
            return ready
        }
        let loader = MediaLoader(client: client, initialSync: sync)
        let video = makeContent().videoInfo.source
        let png = Self.png
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = png
        let awaitingSync = deferFulfillment(observations) { _ in true }
        let request = Task { try? await loader.videoThumbnail(for: video, thumbnail: nil, width: 320, height: 180) }
        defer {
            request.cancel()
            continuation.finish()
        }
        try await awaitingSync.fulfill()
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
        if cancel { request.cancel() }
        synced.send(true)
        let result = await request.value
        #expect(result == (cancel ? nil : png))
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == (cancel ? 0 : 1))
    }
    
    @Test("A narrow image with an excessive source dimension is discarded before thumbnail decoding")
    func oversizedDimension() async {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8193, height: 2), format: format).pngData { _ in }
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightReturnValue = data
        let image = await provider.loadVideoPoster(makeContent())
        #expect(image == nil)
        #expect(client.getMediaContentMediaSourceCallsCount == 0)
    }
    
    @Test("A cached first frame is available offline without waiting for a thumbnail")
    func offlineCache() async throws {
        reachability.send(.unreachable)
        let content = makeContent(thumbnail: .mockThumbnail)
        try await seedFrame(content)
        let image = await provider.loadVideoPoster(content)
        #expect(image?.size == CGSize(width: 160, height: 90))
        #expect(client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightCallsCount == 0)
    }
    
    @Test("Missing or malformed dimensions fall back to valid video metadata or the default layout", arguments: [nil, 0, UInt64.max] as [UInt64?])
    func dimensions(width: UInt64?) {
        let thumbnail = ImageInfoProxy(source: ImageInfoProxy.mockThumbnail.source, width: width, height: 90, mimeType: nil, fileSize: nil)
        #expect(makeContent(thumbnail: thumbnail).posterLayout?.size == CGSize(width: 160, height: 90))
        #expect(makeContent(thumbnail: thumbnail, width: width).posterLayout == nil)
    }
    
    private func seedFrame(_ content: VideoRoomTimelineItemContent) async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("mp4")
        try VideoPosterSmokeFixture.movie.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await provider.videoPosters.load(content.videoInfo.source, from: .unmanaged(url: url))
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

private final class PosterDownloadGate {
    let active = CurrentValueSubject<Int, Never>(0)
    private(set) var peak = 0
    private let open = CurrentValueSubject<Bool, Never>(false)
    
    func load() async throws -> Data {
        active.send(active.value + 1)
        defer { active.send(active.value - 1) }
        peak = max(active.value, peak)
        try await deferFulfillment(open) { $0 }.fulfill()
        return Data([42])
    }
    
    func release() {
        open.send(true)
    }
}
