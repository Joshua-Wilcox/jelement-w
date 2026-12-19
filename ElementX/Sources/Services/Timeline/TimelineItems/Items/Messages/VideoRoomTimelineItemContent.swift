//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import UniformTypeIdentifiers

nonisolated struct VideoRoomTimelineItemContent: Hashable {
    let filename: String
    var caption: String?
    var formattedCaption: AttributedString?
    /// The original textual representation of the formatted caption directly from the event (usually HTML code)
    var formattedCaptionHTMLString: String?
    
    let videoInfo: VideoInfoProxy
    let thumbnailInfo: ImageInfoProxy?
    
    var blurhash: String?
    var contentType: UTType?
    
    var posterLayout: ImageInfoProxy? {
        if let thumbnailInfo, Self.validDimensions(thumbnailInfo.size) { return thumbnailInfo }
        guard let size = videoInfo.size, Self.validDimensions(size) else { return nil }
        return ImageInfoProxy(source: videoInfo.source, width: UInt64(exactly: size.width), height: UInt64(exactly: size.height), mimeType: nil, fileSize: nil)
    }
    
    private static func validDimensions(_ size: CGSize?) -> Bool {
        guard let size else { return false }
        return (1...65535).contains(size.width) && (1...65535).contains(size.height)
    }
}
