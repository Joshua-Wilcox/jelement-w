//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

/// A room list partition that preserves each item's position in its source list.
struct InboxRoomSections<Item: Identifiable> {
    private(set) var pinned: [Item] = []
    private let pagePins: [Item]
    let unpinned: [Item]
    private let sourceCount: Int
    private var pinIDs = Set<Item.ID>()
    private let pinnedSuffixEnds: [Int: Int]
    private let sourceIndices: [Item.ID: Int]
    
    init(_ items: [Item], additionalPins: [Item] = [], order: [Item.ID] = [], isPinned: (Item) -> Bool) {
        var pinned: [Item] = []
        var unpinned: [Item] = []
        var suffixEnds: [Int: Int] = [:]
        var previousRow: Int?
        var sourceIndices: [Item.ID: Int] = [:]
        sourceIndices.reserveCapacity(items.count)
        
        for (index, item) in items.enumerated() {
            guard sourceIndices[item.id] == nil else { continue }
            sourceIndices[item.id] = index
            if isPinned(item) {
                pinned.append(item)
            } else {
                if let previousRow, index > previousRow + 1 {
                    suffixEnds[previousRow] = index
                }
                previousRow = index
                unpinned.append(item)
            }
        }
        
        if let previousRow { suffixEnds[previousRow] = items.count }
        pinnedSuffixEnds = suffixEnds
        
        sourceCount = items.count
        pagePins = pinned
        self.unpinned = unpinned
        self.sourceIndices = sourceIndices
        updatePins(additionalPins, order: order)
    }
    
    mutating func updatePins(_ additionalPins: [Item], order: [Item.ID]) {
        var pinned = pagePins
        // Full-index pins outside the loaded page have no paging position.
        var pinIDs = Set(pinned.map(\.id))
        for item in additionalPins where sourceIndices[item.id] == nil && pinIDs.insert(item.id).inserted {
            pinned.append(item)
        }
        if !order.isEmpty, !pinned.isEmpty {
            var remaining = Dictionary(uniqueKeysWithValues: pinned.map { ($0.id, $0) })
            let ordered = order.compactMap { remaining.removeValue(forKey: $0) }
            pinned = ordered + pinned.filter { remaining[$0.id] != nil }
        }
        self.pinIDs = pinIDs
        self.pinned = pinned
    }
    
    func viewport(rows: Set<Item.ID>, pins: Set<Item.ID>, usesGrid: Bool) -> (range: Range<Int>?, ids: Set<Item.ID>) {
        let visibleRows = rows.filter { sourceIndices[$0] != nil && (!usesGrid || !pinIDs.contains($0)) }
        let ids = usesGrid ? visibleRows.union(pins.intersection(pinIDs)) : visibleRows
        var range = sourceRange(forVisibleIDs: visibleRows)
        // Keep the same boundary after the next page arrives, or the provider may immediately reset it.
        if usesGrid, let rows = range, let end = pinnedSuffixEnds[rows.upperBound - 1] {
            range = rows.lowerBound..<end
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

extension InboxRoomSections where Item == HomeScreenRoom {
    /// Filter the measured IDs without scanning the full room list or changing paging positions.
    func eligibleForTyping(_ ids: Set<String>, rooms: [HomeScreenRoom]) -> Set<String> {
        ids.filter { id in
            if let index = sourceIndices[id], rooms.indices.contains(index) {
                return rooms[index].id == id && rooms[index].isSelectable
            }
            return pinIDs.contains(id) && pinned.first { $0.id == id }?.isSelectable == true
        }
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
