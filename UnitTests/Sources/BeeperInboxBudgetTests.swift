//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct BeeperInboxBudgetTests {
    @Test("A later SDK generation can retry a key lookup once within the original foreground budget")
    func nextKeyGeneration() {
        var budget = BeeperInboxBudget()
        var lookup = BeeperInboxBudget.Lookup(roomID: "!a", marker: nil, token: "$event", history: false, generation: 1)
        #expect(budget.remaining == 20)
        let first = budget.claim(lookup)
        let duplicate = budget.claim(lookup)
        #expect(first && !duplicate)
        lookup.generation = 2
        let retry = budget.claim(lookup)
        #expect(retry)
        #expect(budget.remaining == 18)
    }
    
    @Test("Each foreground pass coalesces duplicate lookups and limits history to two pages and total requests to twenty")
    func foregroundPass() {
        var budget = BeeperInboxBudget()
        let marker = BeeperArchiveMarker(updated: 10, timestamp: 10, order: 9)
        #expect(budget.remaining == 20)
        let first = BeeperInboxBudget.Lookup(roomID: "!a", marker: marker, token: "page1", history: true)
        let initial = budget.claim(first)
        let duplicate = budget.claim(first)
        #expect(initial && !duplicate)
        let secondPage = budget.claim(.init(roomID: "!a", marker: marker, token: "page2", history: true))
        #expect(secondPage)
        let thirdPage = budget.claim(.init(roomID: "!a", marker: marker, token: "page3", history: true))
        #expect(!thirdPage)
        for index in 0..<18 {
            let accepted = budget.claim(.init(roomID: "!b", marker: marker, token: "$\(index)", history: false))
            #expect(accepted)
        }
        #expect(budget.remaining == 0)
        let exhausted = budget.claim(.init(roomID: "!c", marker: marker, token: "$more", history: false))
        #expect(!exhausted)
    }
}
