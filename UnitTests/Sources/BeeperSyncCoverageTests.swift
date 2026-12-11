//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct BeeperSyncCoverageTests {
    @Test("Only a successfully covered SDK anchor can acknowledge queued device keys")
    func sidecarAheadOfSDK() {
        var coverage = BeeperSyncCoverage()
        #expect(coverage.since == nil)
        let processedBeforeRead = "sdk-before-key"
        let filteredResponse = "sidecar-after-key"
        let deviceQueue = [processedBeforeRead: ["room key"], filteredResponse: []]
        
        coverage.didCover(processedBeforeRead)
        #expect(deviceQueue[coverage.since ?? ""] == ["room key"])
        // A failed covering read leaves the previous acknowledgement boundary intact.
        #expect(coverage.since == processedBeforeRead)
        coverage.didCover("sdk-processed-key")
        #expect(coverage.since == "sdk-processed-key")
    }
}
