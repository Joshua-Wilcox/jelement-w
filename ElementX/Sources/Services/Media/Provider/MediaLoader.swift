//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
@preconcurrency import MatrixRustSDK
import UIKit

actor MediaLoader: MediaLoaderProtocol {
    private struct PosterRequest: Hashable {
        let video: MediaSourceProxy
        let thumbnail: MediaSourceProxy?
        let width: UInt64
        let height: UInt64
    }
    
    private var posterDownloads = [PosterRequest: Task<Data, Error>]()
    
    // We noticed that the keyboard appears to hold onto a reference to the `Context` of the last
    // screen that had text input focus, resulting in its MediaProvider staying alive which in
    // turn keeps this loader alive: https://github.com/element-hq/element-x-ios/issues/4465
    // Therefore the client is `weak` so that the underlying `MatrixRustSDK.Client` is released
    // when e.g. clearing the cache, otherwise we have the potential for 2 `Client`s to be alive
    // at the same time causing havoc.
    //
    // Whilst a more correct fix would be to make `Context.mediaProvider` weak, this requires a
    // bunch of workarounds in our preview tests to keep the mock provider alive as some ViewModels
    // don't have an accompanying ClientMock to own it.
    private weak var client: ClientProtocol?
    private let initialSync: CurrentValuePublisher<Bool, Never>?
    private var ongoingRequests = [MediaSourceProxy: Task<Data, Error>]()
    
    init(client: ClientProtocol, initialSync: CurrentValuePublisher<Bool, Never>? = nil) {
        self.client = client
        self.initialSync = initialSync
    }
    
    func loadMediaContentForSource(_ source: MediaSourceProxy) async throws -> Data {
        try await enqueueLoadMediaRequest(forSource: source) { [weak client] in
            guard let client else { throw MediaLoaderError.missingClient }
            return try await client.getMediaContent(mediaSource: source.underlyingSource)
        }
    }
    
    func loadMediaThumbnailForSource(_ source: MediaSourceProxy, width: UInt, height: UInt) async throws -> Data {
        try await enqueueLoadMediaRequest(forSource: source) { [weak client] in
            guard let client else { throw MediaLoaderError.missingClient }
            return try await client.getMediaThumbnail(mediaSource: source.underlyingSource, width: UInt64(width), height: UInt64(height), animated: false)
        }
    }
    
    func loadCachedMediaThumbnailForSource(_ source: MediaSourceProxy, width: UInt, height: UInt) async throws -> Data? {
        guard let client else { throw MediaLoaderError.missingClient }
        return try await client.getCachedMediaThumbnail(mediaSource: source.underlyingSource, width: UInt64(width), height: UInt64(height), animated: false)
    }
    
    func videoThumbnail(for video: MediaSourceProxy, thumbnail: MediaSourceProxy?, width: UInt64, height: UInt64) async throws -> Data {
        // The bounded SDK path never starts version discovery on a cold session.
        if let initialSync, !initialSync.value {
            for await ready in initialSync.values where ready { break }
            guard initialSync.value else { throw CancellationError() }
        }
        let key = PosterRequest(video: video, thumbnail: thumbnail, width: width, height: height)
        // UniFFI can finish a request after its cell disappears. Share it and cap outstanding bodies.
        while true {
            try Task.checkCancellation()
            if let existing = posterDownloads[key] {
                let data = try await existing.value
                try Task.checkCancellation()
                return data
            }
            if posterDownloads.count < 3 { break }
            if let active = posterDownloads.values.first {
                _ = await active.result
            }
        }
        
        let request = Task {
            defer { posterDownloads[key] = nil }
            guard let client else { throw MediaLoaderError.missingClient }
            return try await client.getVideoPosterThumbnail(videoSource: video.underlyingSource,
                                                            thumbnailSource: thumbnail?.underlyingSource,
                                                            width: width, height: height)
        }
        posterDownloads[key] = request
        let data = try await request.value
        try Task.checkCancellation()
        return data
    }
    
    func loadMediaFileForSource(_ source: MediaSourceProxy, filename: String?) async throws -> MediaFileHandleProxy {
        try await loadMediaFileForSource(source, filename: filename, useCache: true)
    }
    
    func loadVideoForPlayback(_ source: MediaSourceProxy, filename: String?) async throws -> MediaFileHandleProxy {
        // The remote SDK file cache keys plaintext by MXC alone. A local echo only exists in that cache.
        try await loadMediaFileForSource(source, filename: filename, useCache: source.url?.host == "send-queue.localhost")
    }
    
    private func loadMediaFileForSource(_ source: MediaSourceProxy, filename: String?, useCache: Bool) async throws -> MediaFileHandleProxy {
        guard let client else { throw MediaLoaderError.missingClient }
        let result = try await client.getMediaFile(mediaSource: source.underlyingSource,
                                                   filename: filename,
                                                   mimeType: source.mimeType ?? "application/octet-stream",
                                                   useCache: useCache,
                                                   tempDir: nil)
        
        return MediaFileHandleProxy(handle: result)
    }
    
    // MARK: - Private
    
    private func enqueueLoadMediaRequest(forSource source: MediaSourceProxy, operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let ongoingRequest = ongoingRequests[source] {
            return try await ongoingRequest.value
        }
        
        // Wrap the SDK call in a Task so `ongoingRequests` is only mutated when resuming from
        // `task.value` (a runtime-managed await that hops back onto the actor) rather than when
        // resuming directly from the SDK's continuation, which can fire on a Rust thread and
        // mutate the dictionary off-actor, corrupting its storage.
        let ongoingRequest = Task { try await operation() }
        ongoingRequests[source] = ongoingRequest
        
        defer {
            ongoingRequests[source] = nil
        }
        
        return try await ongoingRequest.value
    }
}
