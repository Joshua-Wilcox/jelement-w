//
// Copyright 2025 Element Creations Ltd.
// Copyright 2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

struct RoomSummaryProviderTests {
    private let baseFilters: [RoomListEntriesDynamicFilterKind] = [.any(filters: [.all(filters: [.nonSpace, .nonLeft]),
                                                                                  .all(filters: [.space, .invite])]),
                                                                   .deduplicateVersions]
    
    var roomList: RoomListSDKMock!
    var dynamicEntriesController: RoomListDynamicEntriesControllerSDKMock!
    var roomSummaryProvider: RoomSummaryProvider!
    
    @Test("Default Rust filters are applied and combined with user filters")
    mutating func defaultRustFilters() {
        // Given a new room provider.
        setupProvider()
        
        // Then it should have the default Rust filters enabled.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 1)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters))
        
        // When setting one of our user filters.
        roomSummaryProvider.setFilter(.all(filters: [.favourites]))
        
        // Then that filter should be added to the default Rust filters.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 2)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.all(filters: [.favourite, .joined])] + baseFilters))
    }
    
    @Test("Joined-only providers append the joined filter to default and search filters")
    mutating func joinedRoomsOnlyRustFilters() {
        // Given a new room provider that only includes joined rooms.
        setupProvider(isLowPriorityFilterEnabled: true, scope: .joinedRooms)
        
        // Then the joined filter should be added to the default Rust filters.
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters + [.joined]))
        
        // When searching.
        roomSummaryProvider.setFilter(.search(query: "Foundation"))
        
        // Then the search should be restricted to joined rooms too.
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.normalizedMatchRoomName(pattern: "Foundation")] + baseFilters + [.joined]))
    }
    
    @Test("A filter set before attaching the room list is applied instead of the default filter")
    mutating func filterBeforeRoomList() {
        // Given a new room provider that is filtered before it has a room list.
        setupProvider(setsRoomList: false)
        roomSummaryProvider.setFilter(.search(query: "Foundation"))
        
        // When setting its room list.
        roomSummaryProvider.setRoomList(roomList)
        
        // Then the filter should be applied instead of the default one.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 1)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.normalizedMatchRoomName(pattern: "Foundation")] + baseFilters))
    }
    
    @Test("Low-priority filter toggles the non-low-priority Rust filter appropriately")
    mutating func lowPriorityRustFilters() {
        // Given a new room provider with the low priority filter enabled.
        setupProvider(isLowPriorityFilterEnabled: true)
        
        // Then the default Rust filters should include the non-low priority filter,
        // so that low priority rooms are hidden from the top of the room list.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 1)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters + [.any(filters: [.nonLowPriority, .invite])]))
        
        // When setting the low priority filter.
        roomSummaryProvider.setFilter(.all(filters: [.lowPriority]))
        
        // Then the non-low priority filter should be replaced with the low priority filter.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 2)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.all(filters: [.lowPriority, .joined])] + baseFilters))
        
        // When setting another one of our filters.
        roomSummaryProvider.setFilter(.all(filters: [.rooms]))
        
        // Then the filter should be combined with the non-low priority filter.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 3)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.all(filters: [.category(expect: .group), .joined])] + baseFilters + [.any(filters: [.nonLowPriority, .invite])]))
    }
    
    @Test("Low Priority does not exclude retained-tag invitations or knocks discovered in the full index")
    mutating func retainedTagsOnJoinRequests() async throws {
        setupProvider(isLowPriorityFilterEnabled: true, scope: .fullIndex, roomListPageSize: .max)
        let index = try #require(roomSummaryProvider)
        let indexListener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let loaded = deferFulfillment(index.roomListPublisher) { $0.count == 2 }
        indexListener.onUpdate(roomEntriesUpdate: [.append(values: [room(id: "!invite:test", isLowPriority: true, membership: .invited),
                                                                    room(id: "!knock:test", isLowPriority: true, membership: .knocked)])])
        _ = try await loaded.fulfill()
        #expect(index.roomListPublisher.value.allSatisfy { $0.isLowPriority })
        
        setupProvider(isLowPriorityFilterEnabled: true)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        roomSummaryProvider.configureLocalContacts(store: LocalContactStore(file: file), ownUserID: "@me:test", searchIndex: index)
        let priority = RoomListEntriesDynamicFilterKind.any(filters: [.nonLowPriority, .invite, .identifiers(identifiers: ["!knock:test"])])
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters + [priority]))
        
        roomSummaryProvider.setFilter(.all(filters: [.invites]))
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.invite] + baseFilters + [priority]))
    }
    
    @Test("A low priority chat in the full index can be found by its local contact name")
    mutating func lowPriorityContactSearch() async throws {
        setupProvider(isLowPriorityFilterEnabled: true, scope: .fullIndex, roomListPageSize: .max, usesBeeperRoomPresentation: true)
        let index = try #require(roomSummaryProvider)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters))
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = LocalContactStore(file: file)
        let contact = UserProfile(userID: "@peer:test", displayName: "Bridge name")
        let roomID = "!quiet:test"
        index.configureLocalContacts(store: store, ownUserID: "@me:test")
        let network = ChatNetwork(id: "signal", name: "Signal")
        index.setBeeperPresentations([roomID: .init(kind: .direct(contact), network: network)])
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let loaded = deferFulfillment(index.roomListPublisher) { $0.count == 1 }
        listener.onUpdate(roomEntriesUpdate: [.pushBack(value: room(id: roomID, isLowPriority: true, notificationMode: .mute))])
        let summary = try #require(try await loaded.fulfill().first)
        let row = HomeScreenRoom(summary: summary)
        #expect(row.isLowPriority)
        #expect(row.badges.isMuteShown)
        
        setupProvider(isLowPriorityFilterEnabled: true, scope: .joinedRooms)
        roomSummaryProvider.configureLocalContacts(store: store, ownUserID: "@me:test", searchIndex: index)
        roomSummaryProvider.setFilter(.search(query: "Bridge name"))
        let byPeer = RoomListEntriesDynamicFilterKind.normalizedMatchRoomName(pattern: "Bridge name")
        let byNameOrPeer = RoomListEntriesDynamicFilterKind.any(filters: [byPeer, .identifiers(identifiers: [roomID])])
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [byNameOrPeer] + baseFilters + [.joined]))
        roomSummaryProvider.setFilter(.search(query: "Nickname"))
        let byName = RoomListEntriesDynamicFilterKind.normalizedMatchRoomName(pattern: "Nickname")
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [byName] + baseFilters + [.joined]))
        
        try store.save(name: "Nickname", photo: nil, for: contact.id)
        let byNameOrID = RoomListEntriesDynamicFilterKind.any(filters: [byName, .identifiers(identifiers: [roomID])])
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [byNameOrID] + baseFilters + [.joined]))
        #expect(index.roomListPublisher.value.first?.name == "Nickname")
        #expect(index.roomListPublisher.value.first?.network == network)
    }
    
    @Test("List diffs received during a notification refresh apply to the rebuilt list in order")
    mutating func notificationRefreshDuringRemoval() async throws {
        let settings = NotificationSettingsProxyMockConfiguration()
        setupProvider(notificationSettings: settings)
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let oldRoom = room(id: "!old:test")
        let loaded = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 1 }
        listener.onUpdate(roomEntriesUpdate: [.pushBack(value: oldRoom)])
        try await loaded.fulfill()
        
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (release, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        let info = try #require(oldRoom.roomInfoReturnValue)
        oldRoom.roomInfoClosure = {
            signal.yield()
            signal.finish()
            _ = try await deferFulfillment(release) { true }.fulfill()
            return info
        }
        let entered = deferFulfillment(started) { true }
        settings.callback.send(.settingsDidChange) // Initial settings notification is ignored.
        settings.callback.send(.settingsDidChange)
        try await entered.fulfill()
        let publications = deferFulfillment(roomSummaryProvider.roomListPublisher.dropFirst().map { $0.map(\.id) }.collect(2)) { _ in true }
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [room(id: "!new:test")])])
        gate.yield()
        #expect(try await publications.fulfill() == [["!old:test"], ["!new:test"]])
    }
    
    @Test("Room identifier filters combine user filters with the requested room IDs")
    mutating func roomIdentifierFilters() {
        setupProvider()
        
        // Then it should have the default Rust filters enabled.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 1)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters))
        
        // When setting one of our user filters.
        roomSummaryProvider.setFilter(.rooms(roomsIDs: ["SomeRoom"], filters: [.favourites]))
        
        // Then that filter should be added to the default Rust filters.
        #expect(dynamicEntriesController.setFilterKindCallsCount == 2)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.all(filters: [.favourite, .joined])] + baseFilters + [.identifiers(identifiers: ["SomeRoom"])]))
    }
    
    @Test("Beeper metadata distinguishes direct chats from groups and updates on membership or leave changes")
    func beeperMetadata() throws {
        var metadata = BeeperRoomMetadata()
        let result = try apply("""
        {
          "next_batch": "1",
          "account_data": {"events": [{"type": "m.direct", "content": {"@contact:test": ["!group:test", "!legacy:test", "!native:test"]}}]},
          "rooms": {"join": {
            "!dm:test": {"state": {"events": [
              {"type": "m.bridge", "state_key": "", "content": {"bridgebot": "@bot:test", "com.beeper.room_type.v2": "dm"}},
              {"type": "m.room.member", "state_key": "@me:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@bot:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@contact:test", "content": {"membership": "join", "displayname": "Contact", "avatar_url": "mxc://test/avatar"}}
            ]}},
            "!group:test": {"state": {"events": [
              {"type": "m.bridge", "state_key": "", "content": {"bridgebot": "@bot:test", "com.beeper.room_type.v2": "group_dm"}},
              {"type": "m.room.member", "state_key": "@me:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@bot:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@contact:test", "content": {"membership": "join"}}
            ]}},
            "!legacy:test": {"state": {"events": [
              {"type": "uk.half-shot.bridge", "state_key": "", "content": {"bridgebot": "@bot:test", "com.beeper.room_type": "dm"}},
              {"type": "io.element.functional_members", "state_key": "", "content": {"service_members": ["@helper:test"]}},
              {"type": "m.room.member", "state_key": "@me:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@contact:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@helper:test", "content": {"membership": "join"}}
            ]}},
            "!unknown:test": {"state": {"events": [
              {"type": "m.bridge", "state_key": "", "content": {"bridgebot": "@bot:test", "com.beeper.room_type": "dm"}},
              {"type": "m.room.member", "state_key": "@me:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@contact:test", "content": {"membership": "join"}}
            ]}},
            "!native:test": {"state": {"events": [
              {"type": "m.room.member", "state_key": "@me:test", "content": {"membership": "join"}},
              {"type": "m.room.member", "state_key": "@contact:test", "content": {"membership": "join"}}
            ]}}
          }}
        }
        """, to: &metadata)
        
        #expect(result["!dm:test"]?.kind == .direct(.init(userID: "@contact:test", displayName: "Contact", avatarURL: URL(string: "mxc://test/avatar"))))
        #expect(result["!group:test"] == .group)
        #expect(result["!legacy:test"]?.kind == .direct(.init(userID: "@contact:test")))
        #expect(result["!unknown:test"]?.kind == nil)
        #expect(result["!native:test"] == nil)
        
        let updated = try apply("""
        {
          "next_batch": "2",
          "rooms": {
            "join": {"!dm:test": {"timeline": {"events": [
              {"type": "m.room.member", "state_key": "@second:test", "content": {"membership": "join"}}
            ]}}},
            "leave": {"!legacy:test": {}}
          }
        }
        """, to: &metadata)
        
        #expect(updated["!dm:test"]?.kind == nil)
        #expect(updated["!legacy:test"] == nil)
        #expect(updated["!group:test"] == .group)
    }
    
    @Test("A loaded room gains and loses its network as metadata arrives and clears")
    mutating func networkAfterStartup() async throws {
        setupProvider(usesBeeperRoomPresentation: true)
        try await loadRooms(count: 1)
        let summary = try #require(roomSummaryProvider.roomListPublisher.value.first)
        #expect(summary.network == nil)
        
        let network = ChatNetwork(id: "signal", name: "Signal")
        roomSummaryProvider.setBeeperPresentations([summary.id: .init(kind: nil, network: network)])
        #expect(roomSummaryProvider.roomListPublisher.value.first?.network == network)
        #expect(roomSummaryProvider.roomListPublisher.value.first?.name == summary.name)
        
        roomSummaryProvider.setBeeperPresentations([:])
        let restored = try #require(roomSummaryProvider.roomListPublisher.value.first)
        #expect(restored.network == nil)
    }
    
    @Test("A provider with bridge metadata disabled ignores presentations even with local contacts enabled")
    mutating func disabledMetadata() async throws {
        setupProvider()
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        roomSummaryProvider.configureLocalContacts(store: LocalContactStore(file: file), ownUserID: "@me:test")
        try await loadRooms(count: 1)
        let summary = try #require(roomSummaryProvider.roomListPublisher.value.first)
        #expect(summary.network == nil)
        
        roomSummaryProvider.setBeeperPresentations([summary.id: .init(kind: .group, network: .init(id: "signal", name: "Signal"))])
        let updated = try #require(roomSummaryProvider.roomListPublisher.value.first)
        #expect(updated.network == nil)
        #expect(updated.isDM == summary.isDM)
    }
    
    @Test("Beeper people and rooms filters share the chats presentation")
    mutating func beeperFilters() async throws {
        setupProvider(usesBeeperRoomPresentation: true)
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: baseFilters))
        
        roomSummaryProvider.setFilter(.all(filters: [.people]))
        #expect(dynamicEntriesController.setFilterKindReceivedInvocations.last == .all(filters: [.joined] + baseFilters))
        
        let direct = room(id: "!dm:test")
        let group = room(id: "!group:test")
        let native = room(id: "!native:test", isDM: true)
        
        let contact = UserProfile(userID: "@contact:test", displayName: "Contact")
        roomSummaryProvider.setBeeperPresentations(["!dm:test": .direct(contact), "!group:test": .group])
        let populated = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 2 }
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [direct, group, native])])
        try await populated.fulfill()
        let rooms = roomSummaryProvider.roomListPublisher.value
        #expect(rooms.map(\.id) == ["!dm:test", "!native:test"])
        #expect(rooms.first?.name == "Contact")
        #expect(rooms.first?.heroes == [contact])
        
        roomSummaryProvider.setFilter(.all(filters: [.rooms]))
        #expect(roomSummaryProvider.roomListPublisher.value.map(\.id) == ["!group:test"])
    }
    
    @Test("A delayed legacy bridge roster replaces the generated title and moves the chat between both inbox filters")
    mutating func legacyBridgeRefresh() async throws {
        setupProvider(scope: .fullIndex, roomListPageSize: .max, usesBeeperRoomPresentation: true)
        let provider = try #require(roomSummaryProvider)
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let portal = room(id: "!old:test")
        portal.roomInfoReturnValue.displayName = "Mira Stone + 2 others"
        let native = room(id: "!native:test", isDM: true)
        let friends = room(id: "!friends:test")
        let firstUpdate = deferFulfillment(provider.roomListPublisher) { $0.count == 3 }
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [portal, native, friends])])
        let initial = try await firstUpdate.fulfill()
        #expect(initial.first?.name == "Mira Stone + 2 others")
        
        var metadata = BeeperRoomMetadata()
        let contacts = try apply("""
        {"next_batch":"first","rooms":{"join":{"!old:test":{"state":{"events":[
          {"type":"uk.half-shot.bridge","state_key":"legacy","content":{"bridgebot":"@bot:test","creator":"@mira:test"}},
          {"type":"m.room.member","state_key":"@me:test","content":{"membership":"join"}},
          {"type":"m.room.member","state_key":"@bot:test","content":{"membership":"join","displayname":"Relay Bridge Bot"}},
          {"type":"m.room.member","state_key":"@mira:test","content":{"membership":"join","displayname":"Mira Stone","avatar_url":"mxc://test/avatar"}}
        ]}}}}}
        """, to: &metadata)
        provider.setBeeperPresentations(contacts)
        let index = provider.roomListPublisher.value
        let contact = UserProfile(userID: "@mira:test", displayName: "Mira Stone", avatarURL: URL(string: "mxc://test/avatar"))
        let presented = try #require(index.first)
        #expect(presented.isDM == true && presented.isDirect)
        #expect(presented.name == "Mira Stone")
        #expect(presented.bridgedContact == contact)
        #expect(presented.heroes == [contact])
        #expect(presented.roomListDescription.isEmpty)
        
        let direct = InboxFolder.inbox.rooms(in: index, labels: [], archive: .init(), drafts: [:], filters: [.people])
        let groups = InboxFolder.inbox.rooms(in: index, labels: [], archive: .init(), drafts: [:], filters: [.rooms])
        #expect(direct.map(\.id) == [portal.id(), native.id()])
        #expect(groups.map(\.id) == [friends.id()])
        provider.setFilter(.all(filters: [.people]))
        #expect(provider.roomListPublisher.value.map(\.id) == direct.map(\.id))
        
        for membership in ["join", "leave"] {
            let change = try apply("""
            {"next_batch":"next","rooms":{"join":{"!old:test":{"timeline":{"events":[
              {"type":"m.room.member","state_key":"@another:test","content":{"membership":"\(membership)"}}
            ]}}}}}
            """, to: &metadata)
            provider.setBeeperPresentations(change)
            let expected = membership == "join" ? [native.id()] : [portal.id(), native.id()]
            #expect(provider.roomListPublisher.value.map(\.id) == expected)
        }
        provider.setFilter(.all(filters: [.rooms]))
        #expect(provider.roomListPublisher.value.map(\.id) == groups.map(\.id))
    }
    
    @Test("The main room list revokes a stale recipient while the SDK reports an extra member or invitation")
    mutating func staleBridgeRoster() async throws {
        setupProvider(usesBeeperRoomPresentation: true)
        let contact = UserProfile(userID: "@mira:test", displayName: "Mira Stone")
        let joined = room(id: "!old:test")
        joined.roomInfoReturnValue.activeMembersCount = 4
        joined.roomInfoReturnValue.joinedMembersCount = 4
        let invite = room(id: "!invite:test", membership: .invited)
        roomSummaryProvider.setBeeperPresentations([joined.id(): .direct(contact), invite.id(): .direct(contact)])
        let populated = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 2 }
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [joined, invite])])
        let summaries = try await populated.fulfill()
        #expect(summaries.allSatisfy { $0.bridgedContact == nil && $0.name != contact.displayName })
    }
    
    @Test("SDK departures and invitations withdraw stale contacts through the same provider that supplies inbox filters")
    mutating func staleBridgePair() async throws {
        setupProvider(scope: .fullIndex, roomListPageSize: .max, usesBeeperRoomPresentation: true)
        let provider = try #require(roomSummaryProvider)
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let contact = UserProfile(userID: "@mira:test", displayName: "Mira Stone")
        let id = "!trio:test"
        provider.setBeeperPresentations([id: .direct(contact)])
        #expect(provider.roomListPublisher.value.isEmpty)
        
        for (index, count) in [3, 2, 1, 0, 3, 3].enumerated() {
            let portal = room(id: id, isDM: true)
            let pending = index == 4
            portal.roomInfoReturnValue.activeMembersCount = UInt64(count)
            portal.roomInfoReturnValue.joinedMembersCount = UInt64(pending ? 2 : count)
            portal.roomInfoReturnValue.invitedMembersCount = pending ? 1 : 0
            portal.roomInfoReturnValue.displayName = "Raw \(index)"
            let changed = deferFulfillment(provider.roomListPublisher) { summaries in
                summaries.first?.room === portal
            }
            listener.onUpdate(roomEntriesUpdate: [.reset(values: [portal])])
            let summaries = try await changed.fulfill()
            let row = try #require(summaries.first)
            let direct = count == 3 && !pending
            #expect(row.isDM == direct)
            #expect(row.bridgedContact == (direct ? contact : nil))
            #expect(row.name == (direct ? "Mira Stone" : "Raw \(index)"))
            let people = InboxFolder.inbox.rooms(in: summaries, labels: [], archive: .init(), drafts: [:], filters: [.people])
            #expect(people.isEmpty != direct)
        }
    }
    
    @Test("A confirmed two-person portal stays direct only while both people are joined")
    mutating func confirmedPair() async throws {
        setupProvider(usesBeeperRoomPresentation: true)
        let contact = UserProfile(userID: "@mira:test", displayName: "Mira Stone")
        let pair = room(id: "!pair:test")
        pair.roomInfoReturnValue.activeMembersCount = 2
        pair.roomInfoReturnValue.joinedMembersCount = 2
        let trio = room(id: "!trio:test")
        let presentation = BeeperRoomPresentation.direct(contact, joinedIDs: ["@me:test", contact.id])
        roomSummaryProvider.setBeeperPresentations([pair.id(): presentation, trio.id(): presentation])
        #expect(roomSummaryProvider.roomListPublisher.value.isEmpty)
        let populated = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 2 }
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [pair, trio])])
        let summaries = try await populated.fulfill()
        #expect(summaries.first?.bridgedContact == contact)
        #expect(summaries.last?.bridgedContact == nil)
    }
    
    @Test("Unanswered uses peer and service membership from the SDK rather than preview text")
    mutating func incomingPeers() async throws {
        setupProvider(usesBeeperRoomPresentation: true)
        let contact = UserProfile(userID: "@contact:test", displayName: "Contact")
        roomSummaryProvider.setBeeperPresentations(["!dm:test": .direct(contact), "!other:test": .direct(contact)])
        let service = "@service:test"
        let message = MessageContent(msgType: .text(content: .init(body: "", formatted: nil)), body: "", isEdited: false, mentions: nil)
        let content = TimelineItemContent.msgLike(content: .init(kind: .message(content: message), inReplyTo: nil, threadRoot: nil, threadSummary: nil))
        func event(_ sender: String, own: Bool = false) -> LatestEventValue {
            .remote(timestamp: 1, sender: sender, isOwn: own, profile: .unavailable, content: content)
        }
        let direct = room(id: "!dm:test", services: [service])
        let other = room(id: "!other:test", services: [service])
        let native = room(id: "!native:test", isDM: true)
        let onlyServices = room(id: "!bots:test", isDM: true, services: [service, "@bot2:test"])
        direct.latestEventReturnValue = event(contact.id)
        other.latestEventReturnValue = event("@unknown:test")
        native.latestEventReturnValue = event("@peer:test")
        onlyServices.latestEventReturnValue = event("@previous:test")
        
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let populated = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 4 }
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [direct, other, native, onlyServices])])
        try await populated.fulfill()
        #expect(roomSummaryProvider.roomListPublisher.value.filter(\.isUnanswered).map(\.id) == ["!dm:test", "!native:test"])
        
        direct.latestEventReturnValue = event(service)
        native.latestEventReturnValue = event("@me:matrix.org", own: true)
        let cleared = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == 4 && $0.allSatisfy { !$0.isUnanswered } }
        listener.onUpdate(roomEntriesUpdate: [.reset(values: [direct, other, native, onlyServices])])
        try await cleared.fulfill()
        #expect(roomSummaryProvider.roomListPublisher.value.first?.latestMessageDirection == nil)
    }
    
    @Test("Reaching the bottom with an empty end range requests the next page once")
    mutating func reachingTheBottom() async throws {
        // Given a provider showing its first page of rooms.
        setupProvider(roomListPageSize: 10)
        try await loadRooms(count: 10)
        
        // When a picker reports reaching the bottom with an empty range at the end of the list.
        roomSummaryProvider.updateVisibleRange(10..<10)
        
        // Then the next page should be requested.
        #expect(dynamicEntriesController.addOnePageCallsCount == 1)
        
        // When reaching the bottom again before that page has loaded.
        roomSummaryProvider.updateVisibleRange(10..<10)
        
        // Then the request shouldn't be repeated.
        #expect(dynamicEntriesController.addOnePageCallsCount == 1)
    }
    
    @Test("Scrolling within half a page of the bottom prefetches the next page")
    mutating func scrollingNearTheBottom() async throws {
        // Given a provider showing its first page of rooms.
        setupProvider(roomListPageSize: 10)
        try await loadRooms(count: 10)
        
        // When scrolling to more than half a page away from the bottom.
        roomSummaryProvider.updateVisibleRange(0..<4)
        
        // Then no page should be requested yet.
        #expect(dynamicEntriesController.addOnePageCallsCount == 0)
        
        // When scrolling to half a page away from the bottom.
        roomSummaryProvider.updateVisibleRange(1..<5)
        
        // Then the next page should be requested.
        #expect(dynamicEntriesController.addOnePageCallsCount == 1)
    }
    
    @Test("Reaching the top with an empty start range does not request a page")
    mutating func reachingTheTop() async throws {
        // Given a provider with fewer rooms than half a page.
        setupProvider(roomListPageSize: 10)
        try await loadRooms(count: 4)
        
        // When a picker reports reaching the top with an empty range at the start of the list.
        roomSummaryProvider.updateVisibleRange(0..<0)
        
        // Then no page should be requested.
        #expect(dynamicEntriesController.addOnePageCallsCount == 0)
    }
    
    @Test("Clearing and restoring exact subscriptions leaves paging untouched")
    mutating func emptyViewport() async throws {
        let service = RoomListServiceSDKMock()
        setupProvider(subscriptionService: service)
        try await loadRooms(count: 100)
        #expect(!service.setRoomSubscriptionsRoomIdsCalled)
        let ids = ["!late:test"]
        for expected in [ids, [], ids] {
            await waitForConfirmation { confirm in
                service.setRoomSubscriptionsRoomIdsClosure = { received in
                    #expect(received == expected)
                    confirm()
                }
                roomSummaryProvider.updateVisibleRange(nil, visibleRoomIDs: expected)
            }
        }
        #expect(dynamicEntriesController.addOnePageCallsCount == 0)
        #expect(dynamicEntriesController.resetToOnePageCallsCount == 0)
    }
    
    @Test("Measured subscriptions use bounded visible IDs without filling the intervening range", arguments: [true, false])
    mutating func sparseSubscriptions(pinsOnly: Bool) async throws {
        let service = RoomListServiceSDKMock()
        setupProvider(subscriptionService: service)
        try await loadRooms(count: 100)
        #expect(!service.setRoomSubscriptionsRoomIdsCalled)
        let ids = pinsOnly ? ["!late:test"] : ["!late:test", "!room0:matrix.org"] + (1...40).map { "!pin\($0):test" }
        let expected = Array(ids.prefix(SlidingSyncConstants.maximumVisibleRangeSize))
        await waitForConfirmation { confirm in
            service.setRoomSubscriptionsRoomIdsClosure = { received in
                #expect(received == expected)
                confirm()
            }
            roomSummaryProvider.updateVisibleRange(pinsOnly ? nil : 0..<1, visibleRoomIDs: ids)
        }
        #expect(dynamicEntriesController.addOnePageCallsCount == 0)
        if pinsOnly { #expect(dynamicEntriesController.resetToOnePageCallsCount == 0) }
    }
    
    @Test("Classic sync leaves the complete inbox loaded when the viewport changes")
    mutating func completeInbox() async throws {
        setupProvider(roomListPageSize: .max)
        try await loadRooms(count: 10)
        roomSummaryProvider.updateVisibleRange(0..<3, visibleRoomIDs: ["!room0:matrix.org"])
        #expect(dynamicEntriesController.addOnePageCallsCount == 0)
        #expect(dynamicEntriesController.resetToOnePageCallsCount == 0)
    }
    
    // MARK: - Helpers
    
    private enum TestError: Error {
        case missingRoomInfo
    }
    
    private func apply(_ json: String, to metadata: inout BeeperRoomMetadata) throws -> [String: BeeperRoomPresentation] {
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
        return metadata.apply(response, ownUserID: "@me:test")
    }
    
    private func room(id: String, isDM: Bool = false, isLowPriority: Bool = false, membership: Membership = .joined, notificationMode: RoomNotificationMode? = nil, services: [String] = []) -> RoomSDKMock {
        let room = RoomSDKMock()
        room.idReturnValue = id
        room.latestEventReturnValue = LatestEventValue.none
        room.roomInfoReturnValue = RoomInfo(id: id,
                                            encryptionState: .notEncrypted,
                                            creators: nil,
                                            displayName: id,
                                            rawName: nil,
                                            topic: nil,
                                            avatarUrl: nil,
                                            isDirect: isDM,
                                            isDm: isDM,
                                            isPublic: false,
                                            isSpace: false,
                                            successorRoom: nil,
                                            isFavourite: false,
                                            isLowPriority: isLowPriority,
                                            canonicalAlias: nil,
                                            alternativeAliases: [],
                                            membership: membership,
                                            inviter: nil,
                                            heroes: [],
                                            activeMembersCount: 3,
                                            invitedMembersCount: 0,
                                            joinedMembersCount: 3,
                                            activeServiceMembersCount: UInt64(services.count),
                                            serviceMembers: services,
                                            highlightCount: 0,
                                            notificationCount: 0,
                                            cachedUserDefinedNotificationMode: notificationMode,
                                            hasRoomCall: false,
                                            activeRoomCallParticipants: [],
                                            activeRoomCallConsensusIntent: .none,
                                            isMarkedUnread: false,
                                            numUnreadMessages: 0,
                                            numUnreadNotifications: 0,
                                            numUnreadMentions: 0,
                                            pinnedEventIds: [],
                                            joinRule: nil,
                                            historyVisibility: .joined,
                                            powerLevels: nil,
                                            roomVersion: nil,
                                            privilegedCreatorsRole: false)
        return room
    }
    
    private mutating func setupProvider(isLowPriorityFilterEnabled: Bool = false,
                                        scope: RoomSummaryProvider.Scope = .inbox,
                                        roomListPageSize: UInt32 = 100,
                                        subscriptionService: RoomListServiceSDKMock? = nil,
                                        setsRoomList: Bool = true,
                                        usesBeeperRoomPresentation: Bool = false,
                                        notificationSettings: NotificationSettingsProxyMockConfiguration = .init()) {
        let userSettings = UserSettings.mock()
        userSettings.app.lowPriorityFilterEnabled = isLowPriorityFilterEnabled
        
        let stateEventStringBuilder = RoomStateEventStringBuilder(userID: "@me:matrix.org")
        let attributedStringBuilder = AttributedStringBuilder(mentionBuilder: MentionBuilder())
        let eventStringBuilder = RoomEventStringBuilder(stateEventStringBuilder: stateEventStringBuilder,
                                                        messageEventStringBuilder: RoomMessageEventStringBuilder(attributedStringBuilder: attributedStringBuilder,
                                                                                                                 style: .senderPrefixed),
                                                        shouldPrefixSenderName: true)
        
        roomSummaryProvider = RoomSummaryProvider(roomListService: subscriptionService ?? RoomListServiceSDKMock(),
                                                  eventStringBuilder: eventStringBuilder,
                                                  name: "Test",
                                                  scope: scope,
                                                  shouldUpdateVisibleRange: subscriptionService != nil,
                                                  roomListPageSize: roomListPageSize,
                                                  notificationSettings: NotificationSettingsProxyMock(with: notificationSettings),
                                                  userSettings: userSettings,
                                                  usesBeeperRoomPresentation: usesBeeperRoomPresentation)
        
        dynamicEntriesController = RoomListDynamicEntriesControllerSDKMock()
        dynamicEntriesController.setFilterKindReturnValue = true
        let dynamicAdaptersResult = RoomListEntriesWithDynamicAdaptersResultSDKMock()
        dynamicAdaptersResult.controllerReturnValue = dynamicEntriesController
        roomList = RoomListSDKMock()
        roomList.entriesWithDynamicAdaptersPageSizeListenerReturnValue = dynamicAdaptersResult
        roomList.loadingStateListenerReturnValue = .some(.init(state: .notLoaded, stateStream: TaskHandleSDKMock()))
        
        if setsRoomList {
            roomSummaryProvider.setRoomList(roomList)
        }
    }
    
    private func loadRooms(count: Int) async throws {
        let listener = try #require(roomList.entriesWithDynamicAdaptersPageSizeListenerReceivedArguments?.listener)
        let rooms = (0..<count).map { index in
            let room = RoomSDKMock()
            room.idReturnValue = "!room\(index):matrix.org"
            room.latestEventReturnValue = LatestEventValue.none
            // Only the room count matters, so placeholder summaries avoid mocking a whole RoomInfo.
            room.roomInfoThrowableError = TestError.missingRoomInfo
            return room
        }
        
        let deferred = deferFulfillment(roomSummaryProvider.roomListPublisher) { $0.count == count }
        listener.onUpdate(roomEntriesUpdate: [.append(values: rooms)])
        try await deferred.fulfill()
    }
}

struct BeeperRoomMetadataTests {
    private let signal = ChatNetwork(id: "signal", name: "Signal")
    private var metadata = BeeperRoomMetadata()
    
    @Test("Dual bridge state projects the protocol independently of the DM contact and workspace")
    mutating func directChat() throws {
        let direct = Self.signalContent
        let result = try apply(state: """
        {"type":"uk.half-shot.bridge","state_key":"portal","content":\(direct)},
        {"type":"m.bridge","state_key":"portal","content":\(direct)},
        {"type":"m.room.member","state_key":"@me:test","content":{"membership":"join"}},
        {"type":"m.room.member","state_key":"@bot:test","content":{"membership":"join"}},
        {"type":"m.room.member","state_key":"@peer:test","content":{"membership":"join","displayname":"Peer"}}
        """)
        #expect(result?.kind == .direct(.init(userID: "@peer:test", displayName: "Peer")))
        #expect(result?.network == signal)
        
        let updated = try apply(timeline: #"{"type":"m.room.member","state_key":"@peer:test","content":{"membership":"leave"}}"#)
        #expect(updated?.kind == nil)
        #expect(updated?.network == signal)
    }
    
    @Test("Legacy group state uses the exact protocol ID and collapses spacing in the label")
    mutating func groupChat() throws {
        let group = try apply(state: """
        {"type":"uk.half-shot.bridge","state_key":"","content":{
          "bridgebot":"@bot:test","com.beeper.room_type":"dm","com.beeper.room_type.v2":"group_dm",
          "protocol":{"id":"example.org/Chat-2","displayname":"  Example   Chat "},
          "channel":{"id":"group","displayname":"Team"}
        }}
        """)
        #expect(group?.kind == .group)
        #expect(group?.network == ChatNetwork(id: "example.org/Chat-2", name: "Example Chat"))
    }
    
    @Test("A protocol can arrive before the room type and survives unrelated updates until leave")
    mutating func ordinaryGroup() throws {
        let group = try apply(state: """
        {"type":"m.bridge","state_key":"","content":{"bridgebot":"@bot:test","protocol":{"id":"signal","displayname":"Signal"},"channel":{"id":"group"}}}
        """)
        #expect(group?.kind == nil)
        #expect(group?.network == signal)
        let unchanged = try apply(timeline: #"{"type":"m.bridge","content":{}}"#)
        #expect(unchanged?.network == signal)
        let left = try apply(leave: true)
        #expect(left == nil)
        let rejoined = try apply()
        #expect(rejoined == nil)
    }
    
    @Test("Protocol replacements follow state then timeline order and clear each alias independently")
    mutating func protocolUpdates() throws {
        let modern = Self.bridge()
        let legacy = Self.bridge(type: "uk.half-shot.bridge")
        let initial = try apply(state: "\(modern),\(legacy)")
        #expect(initial?.network == signal)
        
        let renamed = Self.signalContent.replacingOccurrences(of: "Signal", with: "New name")
        let conflict = try apply(state: modern, timeline: Self.bridge(content: renamed))
        #expect(conflict?.network == nil)
        let updated = try apply(timeline: Self.bridge(type: "uk.half-shot.bridge", content: renamed))
        #expect(updated?.network == ChatNetwork(id: signal.id, name: "New name"))
        
        let surviving = try apply(timeline: Self.bridge(content: "{}"))
        #expect(surviving?.network == updated?.network)
        let removed = try apply(timeline: Self.bridge(type: "uk.half-shot.bridge", content: "{}"))
        #expect(removed == nil)
    }
    
    @Test("Different bridge bots can agree on a protocol while conflicting IDs hide the network")
    mutating func multipleBridges() throws {
        let other = Self.signalContent.replacingOccurrences(of: "@bot:test", with: "@other:test")
        let initial = try apply(state: "\(Self.bridge()),\(Self.bridge(key: "other", content: other))")
        #expect(initial?.network == signal)
        #expect(initial?.kind == nil)
        
        let conflict = try apply(timeline: Self.bridge(key: "other", content: other.replacingOccurrences(of: "signal", with: "different")))
        #expect(conflict?.network == nil)
        let resolved = try apply(timeline: Self.bridge(key: "other", content: "{}"))
        #expect(resolved?.network == signal)
    }
    
    @Test("Malformed protocol replacements hide stale labels and preserve group classification", arguments: [
        "null", "[]", "{}", #"{"id":"signal"}"#, #"{"displayname":"Signal"}"#,
        #"{"id":42,"displayname":"Signal"}"#, #"{"id":"signal","displayname":false}"#,
        #"{"id":"bad id","displayname":"Signal"}"#, #"{"id":"signal","displayname":"   "}"#,
        #"{"id":"signal","displayname":"Hidden\u202eText"}"#, #"{"id":"signal","displayname":"Line\nBreak"}"#,
        #"{"id":"signal","displayname":"123456789012345678901234567890123"}"#
    ])
    mutating func malformedProtocol(value: String) throws {
        let initial = try apply(state: Self.bridge())
        #expect(initial?.network == signal)
        let content = """
        {"bridgebot":"@bot:test","com.beeper.room_type.v2":"group_dm","protocol":\(value)}
        """
        let updated = try apply(timeline: Self.bridge(content: content))
        #expect(updated?.network == nil)
        #expect(updated?.kind == .group)
    }
    
    @Test("An invalid bridge cannot supply or silently confirm a network", arguments: [
        "null", "[]", #"{"protocol":{"id":"signal","displayname":"Signal"}}"#,
        #"{"bridgebot":"invalid","protocol":{"id":"signal","displayname":"Signal"}}"#,
        #"{"bridgebot":"@bot:test","network":{"id":"signal","displayname":"Signal"}}"#
    ])
    mutating func invalidBridge(content: String) throws {
        let initial = try apply(state: Self.bridge())
        #expect(initial?.network == signal)
        let invalid = try apply(timeline: Self.bridge(key: "other", content: content))
        #expect(invalid?.network == nil)
    }
    
    private static let signalContent = """
    {
      "bridgebot":"@bot:test","creator":"@bot:test","com.beeper.room_type":"dm","com.beeper.room_type.v2":"dm",
      "protocol":{"id":"signal","displayname":"Signal","avatar_url":"mxc://test/icon","external_url":"https://signal.org"},
      "network":{"id":"workspace","displayname":"Workspace"},
      "channel":{"id":"remote","displayname":"Chat","fi.mau.receiver":"login"}
    }
    """
    
    private static func bridge(type: String = "m.bridge", key: String = "portal", content: String = signalContent) -> String {
        """
        {"type":"\(type)","state_key":"\(key)","content":\(content)}
        """
    }
    
    private mutating func apply(state: String = "", timeline: String = "", leave: Bool = false) throws -> BeeperRoomPresentation? {
        let rooms = leave ? #"{"leave":{"!chat:test":{}}}"# : """
        {"join":{"!chat:test":{"state":{"events":[\(state)]},"timeline":{"events":[\(timeline)]}}}}
        """
        let json = """
        {"next_batch":"cursor","rooms":\(rooms)}
        """
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
        return metadata.apply(response, ownUserID: "@me:test")["!chat:test"]
    }
}
