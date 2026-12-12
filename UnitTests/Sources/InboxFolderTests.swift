//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct InboxFolderTests {
    @Test("A network matches bridge identity and combines with labels, manual unread and bridge direct status")
    func networkFilters() {
        var direct = RoomSummary.mock(id: "one", name: "Taylor")
        direct.network = ChatNetwork(id: "relay", name: "Relay")
        direct.isDM = true
        direct.isMarkedUnread = true
        var group = RoomSummary.mock(id: "two", name: "Friends")
        group.network = direct.network
        group.isDM = false
        var other = RoomSummary.mock(id: "three", name: "Sam")
        other.network = ChatNetwork(id: "unrelated", name: "Relay")
        var quiet = RoomSummary.mock(id: "four", name: "Library", isLowPriority: true)
        quiet.network = direct.network
        var archived = RoomSummary.mock(id: "five", name: "Alex")
        archived.network = direct.network
        let label = InboxLabel(name: "Weekend", roomIDs: [direct.id, quiet.id, other.id, archived.id])
        let rooms = [direct, group, other, quiet, archived, .mock(id: "six", name: "Native")]
        let archive = BeeperInboxSnapshot(archivedRoomIDs: [archived.id])
        
        func matching(_ folder: InboxFolder, _ filters: Set<RoomListFilter> = []) -> [String] {
            folder.rooms(in: rooms, labels: [label], archive: archive, drafts: [:], networkID: "relay", filters: filters).map(\.id)
        }
        
        #expect(matching(.inbox) == [direct.id, group.id])
        #expect(matching(.inbox, [.rooms]) == [group.id])
        #expect(matching(.inbox, [.people, .unreads]) == [direct.id])
        #expect(matching(.inbox, [.lowPriority]) == [quiet.id])
        #expect(matching(.label(label.id)) == [direct.id, quiet.id, archived.id])
        #expect(matching(.archive) == [archived.id])
    }
    
    @Test("Unanswered includes read DMs and respects bridge, network, archive and Low Priority membership")
    func unanswered() {
        var direct = RoomSummary.mock(id: "one", name: "Jo", activeMembersCount: 2)
        direct.isDirect = true
        direct.canReplyToPeer = true
        direct.latestMessageDirection = .incoming(senderID: "jo")
        var bridge = RoomSummary.mock(id: "two", name: "Room", activeMembersCount: 3)
        bridge.canReplyToPeer = true
        bridge.latestMessageDirection = .incoming(senderID: "peer")
        #expect(!bridge.isUnanswered)
        let peer = UserProfile(userID: "peer")
        bridge = bridge.applying(.direct(peer)).applying(.init(name: "Alias"), to: peer)
        bridge.network = .init(id: "relay", name: "Relay")
        bridge.isMarkedUnread = true
        var outgoing = RoomSummary.mock(id: "three", name: "Alex", activeMembersCount: 2, unreadMessagesCount: 1)
        outgoing.isDM = true
        outgoing.canReplyToPeer = true
        outgoing.latestMessageDirection = .outgoing
        
        func matching(_ filters: Set<RoomListFilter>, networkID: String? = nil, folder: InboxFolder = .inbox, archive: BeeperInboxSnapshot = .init()) -> [String] {
            folder.rooms(in: [direct, bridge, outgoing], labels: [], archive: archive, drafts: [:], networkID: networkID, filters: filters).map(\.id)
        }
        
        #expect(matching([.unanswered]) == ["one", "two"])
        #expect(matching([.unanswered, .unreads]) == ["two"])
        #expect(matching([.unanswered], networkID: "relay") == ["two"])
        let archive = BeeperInboxSnapshot(archivedRoomIDs: ["two"])
        #expect(matching([.unanswered], archive: archive) == ["one"])
        #expect(matching([.unanswered], folder: .archive, archive: archive) == ["two"])
        direct.isLowPriority = true
        #expect(matching([.unanswered]) == ["two"])
        #expect(matching([.unanswered, .lowPriority]) == ["one"])
        bridge.latestMessageDirection = .incoming(senderID: "bot")
        #expect(matching([.unanswered]).isEmpty)
    }
    
    @Test("Unanswered requires a joined, writable direct chat with another member")
    func unansweredEligibility() {
        for room in [RoomSummary.mock(id: "self", name: "Notes", activeMembersCount: 1),
                     .mock(id: "left", name: "Left", isJoined: false, activeMembersCount: 2),
                     .mock(id: "space", name: "Space", isSpace: true, activeMembersCount: 2),
                     .mock(id: "readOnly", name: "Channel", activeMembersCount: 2),
                     .mock(id: "group", name: "Group", activeMembersCount: 2)] {
            var summary = room
            summary.isDirect = true
            summary.latestMessageDirection = .incoming(senderID: "peer")
            summary.canReplyToPeer = room.id != "readOnly"
            if room.id == "group" { summary = summary.applying(.group) }
            #expect(!summary.isUnanswered)
        }
    }
    
    @Test("Selectors distinguish different IDs that share a display name")
    func distinguishNetworks() {
        var first = RoomSummary.mock(id: "one", name: "Person")
        first.network = ChatNetwork(id: "alpha", name: "Relay")
        var second = RoomSummary.mock(id: "two", name: "Person")
        second.network = ChatNetwork(id: "beta", name: "Relay")
        let options = InboxNetworkCatalog.options([second, first])
        #expect(options.map(\.name) == ["Relay (alpha)", "Relay (beta)"])
        #expect(options.map(\.id) == ["alpha", "beta"])
    }
    
    @Test("Unread membership always agrees with the chat indicator")
    func unreadIndicators() {
        var manual = RoomSummary.mock(id: "one", name: "Person")
        manual.isMarkedUnread = true
        let unnotified = RoomSummary.mock(id: "two", name: "Person", unreadMessagesCount: 5)
        let rooms = [unnotified, manual]
        for showAll in [false, true] {
            let results = InboxFolder.inbox.rooms(in: rooms, labels: [], archive: .init(), drafts: [:], showAllActivity: showAll, filters: [.unreads])
            #expect(results.map(\.id) == (showAll ? ["two", "one"] : ["one"]))
            #expect(results.allSatisfy { HomeScreenRoom(summary: $0, showAllActivity: showAll).badges.isDotShown })
        }
    }
    
    @Test("The network list uses a stable name and excludes spaces and unidentified rooms")
    func stableNetworkIdentity() {
        var first = RoomSummary.mock(id: "one", name: "Taylor")
        first.network = ChatNetwork(id: "relay", name: "Relay")
        var next = RoomSummary.mock(id: "two", name: "Sam")
        next.network = ChatNetwork(id: "relay", name: "Ambiguous")
        var third = RoomSummary.mock(id: "three", name: "Group")
        third.network = ChatNetwork(id: "other", name: "Origin")
        var space = RoomSummary.mock(id: "four", name: "Space", isSpace: true)
        space.network = ChatNetwork(id: "space", name: "Space")
        let rooms = [first, next, third, space, .mock(id: "five", name: "Native")]
        let options = InboxNetworkCatalog.options(rooms)
        #expect(options == [.init(id: "other", name: "Origin"), .init(id: "relay", name: "relay")])
        #expect(InboxNetworkCatalog.options(rooms.reversed()) == options)
    }
}
