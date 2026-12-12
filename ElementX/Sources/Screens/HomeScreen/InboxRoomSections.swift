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
    private let sourceCount: Int
    private let pinIDs: Set<Item.ID>
    private let sourceIndices: [Item.ID: Int]
    
    init(_ items: [Item], additionalPins: [Item] = [], order: [Item.ID] = [], isPinned: (Item) -> Bool) {
        var pinned: [Item] = []
        var unpinned: [Item] = []
        var sourceIndices: [Item.ID: Int] = [:]
        sourceIndices.reserveCapacity(items.count)
        
        for (index, item) in items.enumerated() {
            guard sourceIndices[item.id] == nil else { continue }
            sourceIndices[item.id] = index
            if isPinned(item) {
                pinned.append(item)
            } else {
                unpinned.append(item)
            }
        }
        
        // Full-index pins outside the loaded page have no paging position.
        var pinIDs = Set(pinned.map(\.id))
        for item in additionalPins where sourceIndices[item.id] == nil && pinIDs.insert(item.id).inserted {
            pinned.append(item)
        }
        if !order.isEmpty {
            let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            pinned.sort { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
        }
        self.pinIDs = pinIDs
        sourceCount = items.count
        self.pinned = pinned
        self.unpinned = unpinned
        self.sourceIndices = sourceIndices
    }
    
    func viewport(rows: Set<Item.ID>, pins: Set<Item.ID>, usesGrid: Bool) -> (range: Range<Int>?, ids: Set<Item.ID>) {
        let visibleRows = rows.filter { sourceIndices[$0] != nil && (!usesGrid || !pinIDs.contains($0)) }
        let ids = usesGrid ? visibleRows.union(pins.intersection(pinIDs)) : visibleRows
        var range = sourceRange(forVisibleIDs: visibleRows)
        // A pinned suffix must not strand the next page behind rows removed from the list.
        if usesGrid, let last = unpinned.last, visibleRows.contains(last.id), let start = range?.lowerBound {
            range = start..<sourceCount
        } else if usesGrid, unpinned.isEmpty, let last = pinned.last, ids.contains(last.id), sourceCount > 0 {
            range = sourceCount..<sourceCount
        }
        return (range, ids)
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

struct InboxPinOrder {
    private(set) var ids: [String]
    
    init(saved: [String], current: [String]) {
        // An absent room may just be outside the loaded page. Keep its slot.
        var seen = Set<String>()
        ids = (saved + current).filter { seen.insert($0).inserted }
    }
    
    mutating func move(_ source: String, to destination: String) {
        guard let from = ids.firstIndex(of: source), let to = ids.firstIndex(of: destination), from != to else { return }
        ids.insert(ids.remove(at: from), at: to)
    }
}
