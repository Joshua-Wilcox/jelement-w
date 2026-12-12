//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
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
    
    func loadCached(_ video: VideoInfoProxy) async {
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
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        guard let result = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: result.image)
    }
}

@MainActor
extension MediaProvider {
    func loadVideoPoster(_ content: VideoRoomTimelineItemContent) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let image = videoPosters.image(for: content.videoInfo.source) { return image }
        if let info = content.thumbnailInfo, info.source != content.videoInfo.source {
            let size = info.size.flatMap { (1...2048).contains($0.width) && (1...2048).contains($0.height) ? $0 : nil }
            if case .success(let image) = await loadImageFromSource(info.source, size: size ?? CGSize(width: 640, height: 640)) {
                return image
            }
        }
        await videoPosters.loadCached(content.videoInfo)
        return videoPosters.image(for: content.videoInfo.source)
    }
}
