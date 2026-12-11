//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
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
    
    struct Visibility {
        let ids: Set<Int>
        let expected: Range<Int>?
    }
    
    private struct Room: Identifiable {
        let id: Int
    }
}
