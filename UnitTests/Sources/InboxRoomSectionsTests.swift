//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct InboxRoomSectionsTests {
    @Test("Pin grouping keeps source order within each section and includes every room once")
    func mixedPins() {
        let rooms = (0..<8).map { Room(id: $0) }
        let sections = InboxRoomSections(rooms) { [1, 4, 7].contains($0.id) }
        
        #expect(sections.pinned.map(\.id) == [1, 4, 7])
        #expect(sections.unpinned.map(\.id) == [0, 2, 3, 5, 6])
        #expect(Set((sections.pinned + sections.unpinned).map(\.id)) == Set(rooms.map(\.id)))
    }
    
    @Test("A list without pins remains in its original order")
    func noPins() {
        let rooms = [Room(id: 4), Room(id: 2), Room(id: 8)]
        let sections = InboxRoomSections(rooms) { _ in false }
        
        #expect(sections.pinned.isEmpty)
        #expect(sections.unpinned.map(\.id) == [4, 2, 8])
    }
    
    @Test("A fully pinned list leaves no duplicated regular rows")
    func allPins() {
        let rooms = (0..<8).map { Room(id: $0) }
        let sections = InboxRoomSections(rooms) { _ in true }
        
        #expect(sections.pinned.map(\.id) == Array(0..<8))
        #expect(sections.unpinned.isEmpty)
        #expect(sections.viewport(rows: [], pins: [0], usesGrid: true).range == nil)
        #expect(sections.viewport(rows: [], pins: [7], usesGrid: true).range == 8..<8)
    }
    
    @Test("An empty list has no sections or visible source range")
    func emptyList() {
        let sections = InboxRoomSections<Room>([]) { _ in false }
        
        #expect(sections.pinned.isEmpty)
        #expect(sections.unpinned.isEmpty)
        #expect(sections.sourceRange(forVisibleIDs: [0]) == nil)
    }
    
    @Test("Visible grid and row IDs map to source positions, including the final item", arguments: [
        Visibility(ids: [1, 4], expected: 1..<5),
        Visibility(ids: [0, 7], expected: 0..<8),
        Visibility(ids: [7], expected: 7..<8),
        Visibility(ids: [2, 30], expected: 2..<3),
        Visibility(ids: [30], expected: nil),
        Visibility(ids: [], expected: nil)
    ])
    func visibleSourceRange(_ visibility: Visibility) {
        let sections = InboxRoomSections((0..<8).map { Room(id: $0) }) { [1, 4, 7].contains($0.id) }
        
        #expect(sections.sourceRange(forVisibleIDs: visibility.ids) == visibility.expected)
    }
    
    @Test("A rebuilt list ignores removed IDs and uses updated source positions")
    func changedSource() {
        let initial = InboxRoomSections([Room(id: 1), Room(id: 2), Room(id: 3)]) { $0.id == 2 }
        #expect(initial.sourceRange(forVisibleIDs: [2, 3]) == 1..<3)
        
        let updated = InboxRoomSections([Room(id: 4), Room(id: 3)]) { _ in false }
        #expect(updated.sourceRange(forVisibleIDs: [2, 3]) == 1..<2)
    }
    
    @Test("Only visible regular rows drive paging while sparse pins retain exact subscription IDs")
    func sparsePins() {
        let sections = InboxRoomSections((0..<100).map { Room(id: $0) },
                                         additionalPins: [Room(id: 99), Room(id: 500), Room(id: 500)],
                                         order: [500, 99, 99]) { $0.id == 99 }
        #expect(sections.pinned.map(\.id) == [500, 99])
        let pins = sections.viewport(rows: [], pins: [99, 500], usesGrid: true)
        #expect(pins.range == nil)
        #expect(pins.ids == [99, 500])
        let mixed = sections.viewport(rows: [0, 1, 99, 101], pins: [99, 500], usesGrid: true)
        #expect(mixed.range == 0..<2)
        #expect(mixed.ids == [0, 1, 99, 500])
        let filtered = sections.viewport(rows: [99], pins: [500], usesGrid: false)
        #expect(filtered.range == 99..<100)
        #expect(filtered.ids == [99])
    }
    
    @Test("The last regular row reaches the page boundary even with a long pinned suffix")
    func pinnedSuffix() {
        let rooms = (0..<200).map { Room(id: $0) }
        for count in [100, 200] {
            let sections = InboxRoomSections(Array(rooms.prefix(count))) { (3..<100).contains($0.id) }
            #expect(sections.viewport(rows: [0, 1, 2], pins: [], usesGrid: true).range == 0..<100)
            #expect(sections.viewport(rows: [0, 1], pins: [], usesGrid: true).range == 0..<2)
        }
    }
    
    @Test("A fully pinned first page requests more once and stays loaded when ordinary rows arrive")
    func pinnedFirstPage() {
        let rooms = (0..<200).map { Room(id: $0) }
        let first = InboxRoomSections(Array(rooms.prefix(100))) { _ in true }
        #expect(first.viewport(rows: [], pins: [99], usesGrid: true).range == 100..<100)
        let next = InboxRoomSections(rooms) { $0.id < 100 }
        let visible = next.viewport(rows: [], pins: [99], usesGrid: true)
        #expect(visible.range == nil)
        #expect(visible.ids == [99])
    }
    
    struct Visibility {
        let ids: Set<Int>
        let expected: Range<Int>?
    }
    
    private struct Room: Identifiable {
        let id: Int
    }
}

struct InboxPinOrderTests {
    @Test("A pin can move only while the same grid still has that chat at the captured position")
    func dragIdentity() {
        let grid = UUID()
        let drag = InboxPinDrag(grid: grid, roomID: "b", index: 1)
        let original = ["a", "b", "c"]
        #expect(drag.canMove(in: grid, order: original, to: "c", pending: []))
        #expect(!drag.canMove(in: grid, order: ["a", "added", "b", "c"], to: "c", pending: []))
        #expect(!drag.canMove(in: grid, order: ["a", "c"], to: "a", pending: []))
        #expect(!drag.canMove(in: grid, order: ["a"], to: "a", pending: []))
        #expect(!drag.canMove(in: UUID(), order: original, to: "c", pending: []))
        #expect(!drag.canMove(in: grid, order: original, to: "gone", pending: []))
        #expect(!drag.canMove(in: grid, order: original, to: "b", pending: []))
        #expect(!drag.canMove(in: grid, order: original, to: "a", pending: ["a"]))
        #expect(!drag.canMove(in: grid, order: original, to: "a", pending: ["b"]))
    }
    
    @Test("Reordering preserves missing pins across partial loads and ignores stale destinations")
    func partialIndex() {
        var order = InboxPinOrder(saved: ["a", "hidden", "a", "b"], current: ["b", "c", "a"])
        #expect(order.ids == ["a", "hidden", "b", "c"])
        order.move("c", to: "a")
        #expect(order.ids == ["c", "a", "hidden", "b"])
        order.move("a", to: "missing")
        let restored = InboxPinOrder(saved: order.ids, current: ["b", "hidden", "a", "c"])
        #expect(restored.ids == ["c", "a", "hidden", "b"])
    }
}

struct AccountSettingsPinOrderTests {
    @Test("The same room IDs can have independent pin orders on two accounts")
    func separateAccounts() {
        let app = AppSettings.volatile()
        let first = app.userSettings(for: "@first:test").account
        let second = app.userSettings(for: "@second:test").account
        #expect(first.pinnedRoomOrder.isEmpty)
        first.pinnedRoomOrder = ["a", "b"]
        #expect(second.pinnedRoomOrder.isEmpty)
        second.pinnedRoomOrder = ["b", "a"]
        #expect(app.userSettings(for: "@first:test").account.pinnedRoomOrder == ["a", "b"])
        #expect(app.userSettings(for: "@second:test").account.pinnedRoomOrder == ["b", "a"])
    }
}
