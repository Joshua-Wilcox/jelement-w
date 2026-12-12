//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation
@preconcurrency import MatrixRustSDK

nonisolated struct MediaSourceProxy: Hashable {
    /// The media source provided by Rust.
    let underlyingSource: MediaSource
    /// The media's mime type, used when loading the media's file.
    /// This is optional when loading images and thumbnails in memory.
    let mimeType: String?
    
    let url: URL!
    
    /// Identifies a complete descriptor without retaining the serialized encryption material as a cache key.
    let cacheIdentity: String
    let isPlain: Bool
    
    private struct PlainSource: Decodable {
        let url: String
    }
    
    init(source: MediaSource, mimeType: String?) {
        underlyingSource = source
        url = URL(string: underlyingSource.url())
        let data = Data(source.toJson().utf8)
        if let plain = try? JSONDecoder().decode(PlainSource.self, from: data), let url, plain.url == url.absoluteString {
            isPlain = true
            cacheIdentity = url.absoluteString
        } else {
            isPlain = false
            cacheIdentity = "encrypted:" + Data(SHA256.hash(data: data)).base64EncodedString()
        }
        self.mimeType = mimeType
    }
    
    init(url: URL, mimeType: String?) throws {
        underlyingSource = try MediaSource.fromUrl(url: url.absoluteString)
        self.url = url
        isPlain = true
        cacheIdentity = url.absoluteString
        self.mimeType = mimeType
    }
    
    // MARK: - Hashable
    
    static func == (lhs: MediaSourceProxy, rhs: MediaSourceProxy) -> Bool {
        lhs.cacheIdentity == rhs.cacheIdentity
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(cacheIdentity)
    }
}
