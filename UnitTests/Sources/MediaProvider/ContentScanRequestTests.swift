//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct ContentScanRequestTests {
    @Test("A reused view needs a fresh verdict when the file, thumbnail or scanner changes")
    func reuse() {
        let scanner = ContentScannerServiceMock(.init(scanResult: true))
        let video = VideoInfoProxy.mockVideo.source
        let thumbnail = ImageInfoProxy.mockThumbnail.source
        let original = ContentScanRequest(scanner: scanner, sources: [video, thumbnail])
        #expect(original == ContentScanRequest(scanner: scanner, sources: [video, thumbnail]))
        #expect(original != ContentScanRequest(scanner: scanner, sources: [thumbnail, thumbnail]))
        #expect(original != ContentScanRequest(scanner: scanner, sources: [video]))
        #expect(original != ContentScanRequest(scanner: ContentScannerServiceMock(.init(scanResult: false)), sources: [video, thumbnail]))
    }
}
