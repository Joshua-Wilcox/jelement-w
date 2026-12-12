//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

struct CachedBridgeRosterTests {
    @Test("Only this room's direct targets are used and the joined recipient keeps their profile")
    func directTargets() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: """
        {"@peer:test":["!room:test","!other:test"],"@other:test":["!other:test"]}
        """, ownUserID: "@me:test"))
        let room = makeRoom()
        #expect(!room.stateEventsEventTypeCalled)
        let result = await roster.presentation(for: room)
        #expect(result == .direct(ElementX.UserProfile(userID: "@peer:test", displayName: "A \"quoted\" name")))
        #expect(!room.membersCalled && !room.membersNoSyncCalled && !room.membersFetchingGlobalProfilesCalled)
        #expect(!room.timelineCalled && !room.timelineWithConfigurationConfigurationCalled)
        
        room.idReturnValue = "!other:test"
        #expect(await roster.presentation(for: room) == nil)
    }
    
    @Test("A legacy bridge can identify a recipient when the account has no direct event")
    func legacyBridge() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom(bridge: nil, legacy: #"{"bridgebot":"@bot:test"}"#)
        #expect(await roster.presentation(for: room)?.kind == .direct(ElementX.UserProfile(userID: "@peer:test", displayName: "A \"quoted\" name")))
    }
    
    @Test("Matching Beeper namespaces can identify the joined bot without bridge state")
    func namespace() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom(members: ["@me:test", "@signalbot:beeper.local", "@signal_123:beeper.local"], bridge: nil, hints: nil)
        let result = await roster.presentation(for: room)
        #expect(result?.kind == .direct(ElementX.UserProfile(userID: "@signal_123:beeper.local", displayName: "A \"quoted\" name")))
    }
    
    @Test("Malformed account data prevents creating an index", arguments: ["{", "[]", #"{"@peer:test":1}"#, #"{"bad":["!room:test"]}"#, #"{"@peer:test":["bad"]}"#])
    func malformedDirect(_ content: String) {
        #expect(CachedBridgeRoster(directContent: content, ownUserID: "@me:test") == nil)
    }
    
    @Test("An explicit group overrides a direct signal")
    func group() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: #"{"@peer:test":["!room:test"]}"#, ownUserID: "@me:test"))
        let room = makeRoom(legacy: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"group_dm"}"#)
        #expect(await roster.presentation(for: room) == .group)
    }
    
    @Test("A native Matrix triad stays unclassified even with a direct target")
    func nativeGroup() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: #"{"@peer:test":["!room:test"]}"#, ownUserID: "@me:test"))
        #expect(await roster.presentation(for: makeRoom(bridge: nil, hints: nil)) == nil)
    }
    
    @Test("A v2 DM requires a complete roster including the named bot", arguments: [
        [], ["@me:test", "@peer:test"], ["@me:test", "@peer:test", "@other:test"],
        ["@me:test", "@peer:test", "@peer:test"], ["@other:test", "@peer:test", "@bot:test"],
        ["@me:test", "@peer:test", "@bot:test", "@fourth:test"]
    ])
    func incompleteRoster(_ members: [String]) async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom(members: members, hints: nil)
        #expect(await roster.presentation(for: room) == nil)
        #expect(room.stateEventsEventTypeReceivedInvocations.first == .roomMember)
    }
    
    @Test("Conflicting or malformed bridge data cannot promote a DM", arguments: [
        "{", "null", "{}", #"{"bridgebot":42}"#, #"{"bridgebot":"@other:test"}"#, #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":4}"#
    ])
    func badBridge(_ content: String) async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        #expect(await roster.presentation(for: makeRoom(legacy: content)) == nil)
    }
    
    @Test("Member hints cannot hide a recipient or an unknown service member", arguments: [
        #"{"service_members":["@peer:test"]}"#, #"{"service_members":["@other:test"]}"#, #"{"service_members":1}"#
    ])
    func memberHints(_ hints: String) async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        #expect(await roster.presentation(for: makeRoom(hints: hints)) == nil)
    }
    
    @Test("Invalid membership and pending invitations block repair", arguments: ["{", "{}", #"{"membership":"invite"}"#])
    func pendingMember(_ content: String) async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        #expect(await roster.presentation(for: makeRoom(extraMember: content)) == nil)
    }
    
    @Test("Ineligible rooms skip all state reads")
    func eligibility() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom()
        room.membershipReturnValue = .invited
        #expect(await roster.presentation(for: room) == nil)
        room.membershipReturnValue = .joined
        room.joinedMembersCountReturnValue = 4
        #expect(await roster.presentation(for: room) == nil)
        room.joinedMembersCountReturnValue = 3
        room.invitedMembersCountReturnValue = 1
        #expect(await roster.presentation(for: room) == nil)
        #expect(!room.stateEventsEventTypeCalled)
    }
    
    @Test("An invitation arriving during the last read invalidates the snapshot")
    func lateInvitation() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom(inviteDuringRead: true)
        #expect(room.invitedMembersCountReturnValue == 0)
        #expect(await roster.presentation(for: room) == nil)
        #expect(room.invitedMembersCountReturnValue == 1)
    }
    
    @Test("A failed state read discards the snapshot")
    func failedRead() async throws {
        let roster = try #require(CachedBridgeRoster(directContent: nil, ownUserID: "@me:test"))
        let room = makeRoom()
        room.stateEventsEventTypeThrowableError = CancellationError()
        #expect(await roster.presentation(for: room) == nil)
    }
    
    private nonisolated func makeRoom(members: [String] = ["@me:test", "@bot:test", "@peer:test"],
                                      bridge: String? = #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}"#,
                                      legacy: String? = nil,
                                      hints: String? = #"{"service_members":["@bot:test"]}"#,
                                      extraMember: String? = nil,
                                      inviteDuringRead: Bool = false) -> RoomSDKMock {
        let room = RoomSDKMock(.init())
        room.idReturnValue = "!room:test"
        room.joinedMembersCountReturnValue = 3
        room.invitedMembersCountReturnValue = 0
        room.stateEventsEventTypeClosure = { [weak room] type in
            func event(_ key: String, _ content: String) -> RoomStateEvent {
                RoomStateEvent(eventType: type, stateKey: key, sender: "@me:test", contentJson: content, eventId: "$event", timestamp: 1)
            }
            
            switch type {
            case .roomMember:
                var events = members.map { event($0, #"{"membership":"join","displayname":"A \"quoted\" name"}"#) }
                if let extraMember { events.append(event("@extra:test", extraMember)) }
                return events
            case .memberHints:
                if inviteDuringRead { room?.invitedMembersCountReturnValue = 1 }
                return hints.map { [event("", $0)] } ?? []
            case stateEventTypeFromString(s: "m.bridge"):
                return bridge.map { [event("portal", $0)] } ?? []
            case stateEventTypeFromString(s: "uk.half-shot.bridge"):
                return legacy.map { [event("portal", $0)] } ?? []
            default:
                return []
            }
        }
        return room
    }
}
