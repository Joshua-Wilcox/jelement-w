//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
import Combine
import SwiftUI

/// Keeps decoded posters in the current media provider only.
@Observable
final class VideoPosterStore {
    private nonisolated struct PosterKey: Hashable, Sendable {
        let video: MediaSourceProxy
        let thumbnail: MediaSourceProxy?
    }
    
    private static let maximumBytes = 4 * 1024 * 1024
    @ObservationIgnored private var thumbnails = [PosterKey: UIImage]()
    private let loader: MediaLoader?
    private var frames = [MediaSourceProxy: UIImage]()
    @ObservationIgnored private var previous: Task<Void, Never>?
    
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
        let explicit = content.thumbnailInfo.flatMap { info in
            info.source.url != video.source.url && (info.fileSize ?? 0) <= Self.maximumBytes ? info : nil
        }
        let remote = Self.isRemote(video.source)
        guard explicit != nil || (remote && video.source.isPlain) else { return nil }
        if let image = await requestPoster(video.source, explicit: explicit) { return image }
        
        guard !Task.isCancelled, remote, let reachability, offline || reachability.value != .reachable else { return nil }
        for await status in reachability.values where status == .reachable {
            guard !Task.isCancelled else { return nil }
            return await requestPoster(video.source, explicit: explicit)
        }
        return nil
    }
    
    private static func isRemote(_ source: MediaSourceProxy) -> Bool {
        source.url?.scheme == "mxc" && source.url?.host != "send-queue.localhost"
    }
    
    private func requestPoster(_ video: MediaSourceProxy, explicit: ImageInfoProxy?) async -> UIImage? {
        if let image = frames[video] { return image }
        if let explicit, let image = await thumbnail(for: video, info: explicit) { return image }
        guard video.isPlain, Self.isRemote(video) else { return nil }
        return await thumbnail(for: video, info: nil)
    }
    
    private func thumbnail(for video: MediaSourceProxy, info: ImageInfoProxy?) async -> UIImage? {
        guard !Task.isCancelled, let loader else { return nil }
        let key = PosterKey(video: video, thumbnail: info?.source)
        if let image = thumbnails[key] { return image }
        let size = info?.size
        let bounds = size.flatMap { (1...2048).contains($0.width) && (1...2048).contains($0.height) ? $0 : nil } ?? CGSize(width: 640, height: 640)
        let data: Data?
        if Self.isRemote(video) {
            data = try? await loader.videoThumbnail(for: video, thumbnail: info?.source, width: UInt64(bounds.width), height: UInt64(bounds.height))
        } else if let source = info?.source, source.isPlain, source.url?.host == "send-queue.localhost", video.url?.host == "send-queue.localhost" {
            data = try? await loader.loadCachedMediaThumbnailForSource(source, width: UInt(bounds.width), height: UInt(bounds.height))
        } else {
            return nil
        }
        
        guard let data, !Task.isCancelled, !data.isEmpty, data.count <= Self.maximumBytes,
              let image = await Self.downsample(data), !Task.isCancelled else { return nil }
        if thumbnails.count >= 16, let first = thumbnails.keys.first { thumbnails[first] = nil }
        thumbnails[key] = image
        return image
    }
    
    @concurrent private static func downsample(_ data: Data) async -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 640]
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int, (1...8192).contains(width),
              let height = metadata[kCGImagePropertyPixelHeight] as? Int, (1...8192).contains(height),
              width * height <= 32_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
    
    func load(_ source: MediaSourceProxy, from handle: MediaFileHandleProxy) async {
        await enqueue(source) {
            defer { withExtendedLifetime(handle) { } }
            guard let url = handle.url else { return nil }
            return await Self.frame(at: url)
        }
    }
    
    // Serialise first-frame decoding across previews in the same session.
    private func enqueue(_ source: MediaSourceProxy, decode: @escaping () async -> UIImage?) async {
        guard frames[source] == nil, !Task.isCancelled else { return }
        let work = Task { [previous] in
            await previous?.value
            guard !Task.isCancelled, frames[source] == nil else { return }
            let image = await decode()
            guard !Task.isCancelled else { return }
            if let image {
                if frames.count >= 16, let key = frames.keys.first { frames[key] = nil }
                frames[source] = image
            }
        }
        previous = work
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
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
