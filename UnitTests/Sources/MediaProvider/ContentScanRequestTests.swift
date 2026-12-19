//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing

struct ContentScanRequestTests {
    @Test("A transient failure retries on reconnect and a definitive unsafe verdict ends the retry loop")
    func reconnect() async {
        let status = CurrentValueSubject<HomeserverReachability, Never>(.unreachable)
        let proxy = ContentScannerProxyMock()
        proxy.scanMediaSourceReturnValue = .failure(.missingClient)
        let scanner = ContentScannerService(contentScannerProxy: proxy, homeserverReachabilityPublisher: status.asCurrentValuePublisher())
        let source = VideoInfoProxy.mockVideo.source
        let request = ContentScanRequest(scanner: scanner, sources: [source])
        var results = [Bool?]()
        await request.scan { result in
            results.append(try? result.get())
            if case .failure = result {
                proxy.scanMediaSourceReturnValue = .success(false)
                status.send(.reachable)
            }
        }
        #expect(results == [nil, false])
        #expect(scanner.scanResultFromSource(source) == false)
        #expect(proxy.scanMediaSourceCallsCount == 2)
    }
    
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
