//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
import Combine
import MatrixRustSDK
import SwiftUI

/// Keeps decoded posters in the current media provider only.
@Observable
final class VideoPosterStore {
    private static let maximumBytes = 8 * 1024 * 1024
    private let loader: MediaLoader?
    private var frames = [MediaSourceProxy: UIImage]()
    @ObservationIgnored private var previous: Task<Void, Never>?
    @ObservationIgnored private var failures = [MediaSourceProxy: ContinuousClock.Instant]()
    
    nonisolated init(loader: MediaLoader?) {
        self.loader = loader
    }
    
    func image(for source: MediaSourceProxy) -> UIImage? {
        frames[source]
    }
    
    func poster(for content: VideoRoomTimelineItemContent, reachability: CurrentValuePublisher<HomeserverReachability, Never>?) async -> UIImage? {
        let video = content.videoInfo
        guard !Task.isCancelled else { return nil }
        if let image = frames[video.source] { return image }
        let offline = reachability.map { $0.value != .reachable } ?? false
        if offline {
            await loadCached(video)
            if let image = frames[video.source] { return image }
        }
        let explicit = content.thumbnailInfo.flatMap { info in
            info.source != video.source && (info.fileSize ?? 0) <= Self.maximumBytes ? info : nil
        }
        let canRequestPoster = Self.supportsServerThumbnail(video.source)
        if let image = await requestPoster(video, explicit: explicit, canRequestPoster: canRequestPoster, checkCache: !offline) { return image }
        
        guard !Task.isCancelled, canRequestPoster || explicit != nil, let reachability, offline || reachability.value != .reachable else { return nil }
        for await status in reachability.values where status == .reachable {
            guard !Task.isCancelled else { return nil }
            return await requestPoster(video, explicit: explicit, canRequestPoster: canRequestPoster, checkCache: false)
        }
        return nil
    }
    
    private func requestPoster(_ video: VideoInfoProxy, explicit: ImageInfoProxy?, canRequestPoster: Bool, checkCache: Bool) async -> UIImage? {
        if let image = frames[video.source] { return image }
        if let explicit, let image = await thumbnail(explicit.source, size: explicit.size) { return image }
        if checkCache { await loadCached(video) }
        if let image = frames[video.source] { return image }
        return canRequestPoster ? await thumbnail(video.source) : nil
    }
    
    private static func supportsServerThumbnail(_ source: MediaSourceProxy) -> Bool {
        // Rust fetches the complete attachment for encrypted thumbnail requests, including FLOE.
        // The send queue also maps every format to the full local file.
        guard source.url?.scheme == "mxc", source.url?.host != "send-queue.localhost",
              let plain = try? MediaSource.fromUrl(url: source.underlyingSource.url()) else { return false }
        return source.underlyingSource.toJson() == plain.toJson()
    }
    
    private func thumbnail(_ source: MediaSourceProxy, size: CGSize? = nil) async -> UIImage? {
        guard !Task.isCancelled, let loader else { return nil }
        let bounds = size.flatMap { (1...2048).contains($0.width) && (1...2048).contains($0.height) ? $0 : nil } ?? CGSize(width: 640, height: 640)
        guard let data = try? await loader.videoThumbnail(source, width: UInt64(bounds.width), height: UInt64(bounds.height)),
              !Task.isCancelled, !data.isEmpty, data.count <= Self.maximumBytes else { return nil }
        let image = await Self.downsample(data)
        return Task.isCancelled ? nil : image
    }
    
    @concurrent private static func downsample(_ data: Data) async -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 640]
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
    
    private func loadCached(_ video: VideoInfoProxy) async {
        // The SDK returns the entire cached body. Unknown and large files wait for explicit playback.
        guard let size = video.fileSize, size > 0, size <= Self.maximumBytes, let loader else { return }
        await enqueue(video.source) {
            guard let data = await loader.cachedVideo(video.source), !data.isEmpty, data.count <= Self.maximumBytes else { return nil }
            return await Self.decode(data)
        }
    }
    
    func load(_ source: MediaSourceProxy, from handle: MediaFileHandleProxy) async {
        await enqueue(source, retry: true) {
            defer { withExtendedLifetime(handle) { } }
            guard let url = handle.url else { return nil }
            return await Self.frame(at: url)
        }
    }
    
    // Serialise cache reads and AV decoding, rechecking after any earlier request for the same source.
    private func enqueue(_ source: MediaSourceProxy, retry: Bool = false, decode: @escaping () async -> UIImage?) async {
        guard frames[source] == nil, !Task.isCancelled else { return }
        let work = Task { [previous] in
            await previous?.value
            guard !Task.isCancelled, frames[source] == nil else { return }
            if !retry, let failure = failures[source], failure.duration(to: .now) < .seconds(60) { return }
            let image = await decode()
            guard !Task.isCancelled else { return }
            if let image {
                failures[source] = nil
                if frames.count >= 16, let key = frames.keys.first { frames[key] = nil }
                frames[source] = image
            } else {
                if failures.count >= 64 { failures.removeAll() }
                failures[source] = .now
            }
        }
        previous = work
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
    
    @concurrent private static func decode(_ data: Data) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        do {
            try data.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
            defer { try? FileManager.default.removeItem(at: url) }
            return await frame(at: url)
        } catch {
            return nil
        }
    }
    
    @concurrent private static func frame(at url: URL) async -> UIImage? {
        guard url.isFileURL, !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        guard let image = try? await MediaUploadingPreprocessor.firstFrame(of: asset, maximumSize: CGSize(width: 640, height: 640)) else { return nil }
        return UIImage(cgImage: image)
    }
}

@MainActor
extension MediaProvider {
    func loadVideoPoster(_ content: VideoRoomTimelineItemContent) async -> UIImage? {
        await videoPosters.poster(for: content, reachability: homeserverReachabilityPublisher)
    }
}
