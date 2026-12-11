//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

/// Only SDK-processed anchors may acknowledge the device queue on the next filtered sync.
nonisolated struct BeeperSyncCoverage {
    private(set) var since: String?
    
    init(since: String? = nil) {
        self.since = since
    }
    
    mutating func didCover(_ anchorCapturedBeforeRead: String) {
        since = anchorCapturedBeforeRead
    }
}
