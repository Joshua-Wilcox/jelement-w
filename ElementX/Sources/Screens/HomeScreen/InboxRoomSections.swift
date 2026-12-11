//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

/// A room list partition that preserves each item's position in its source list.
struct InboxRoomSections<Item: Identifiable> {
    let pinned: [Item]
    let unpinned: [Item]
    private let sourceIndices: [Item.ID: Int]
    
    init(_ items: [Item], isPinned: (Item) -> Bool) {
        var pinned: [Item] = []
        var unpinned: [Item] = []
        var sourceIndices: [Item.ID: Int] = [:]
        sourceIndices.reserveCapacity(items.count)
        
        for (index, item) in items.enumerated() {
            sourceIndices[item.id] = index
            if isPinned(item) {
                pinned.append(item)
            } else {
                unpinned.append(item)
            }
        }
        
        self.pinned = pinned
        self.unpinned = unpinned
        self.sourceIndices = sourceIndices
    }
    
    func sourceRange(forVisibleIDs visibleIDs: Set<Item.ID>) -> Range<Int>? {
        var first: Int?
        var last: Int?
        for id in visibleIDs {
            guard let index = sourceIndices[id] else { continue }
            first = min(first ?? index, index)
            last = max(last ?? index, index)
        }
        guard let first, let last else { return nil }
        return first..<(last + 1)
    }
}
