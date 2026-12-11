//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

struct BeeperInboxBudget {
    private(set) var remaining = 20
    private var tried: Set<Lookup> = []
    private var pages: [String: Int] = [:]
    
    struct Lookup: Hashable {
        let roomID: String
        let marker: BeeperArchiveMarker?
        let token: String?
        let history: Bool
        var generation = 0
    }
    
    mutating func claim(_ lookup: Lookup) -> Bool {
        guard remaining > 0, !tried.contains(lookup), !lookup.history || pages[lookup.roomID, default: 0] < 2 else { return false }
        remaining -= 1
        tried.insert(lookup)
        if lookup.history { pages[lookup.roomID, default: 0] += 1 }
        return true
    }
}
