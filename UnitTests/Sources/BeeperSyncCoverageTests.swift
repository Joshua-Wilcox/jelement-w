//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct BeeperSyncCoverageTests {
    @Test("Only the exact SDK anchor certifies the end of the filtered interval")
    func filteredBoundary() {
        #expect(BeeperSyncCoverage(since: nil, sdkAnchor: "A", response: "A") == .covered)
        #expect(BeeperSyncCoverage(since: "A", sdkAnchor: "B", response: "A") == .retry)
        #expect(BeeperSyncCoverage(since: "A", sdkAnchor: "B", response: "C") == .refresh)
        #expect(BeeperSyncCoverage(since: "A", sdkAnchor: "B", response: "B") == .covered)
    }
}
