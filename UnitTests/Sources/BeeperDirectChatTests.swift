//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct BeeperDirectChatTests {
    private var metadata = BeeperRoomMetadata()
    private let direct = BeeperRoomPresentation.Kind.direct(.init(userID: "@peer:test", displayName: "Peer"))
    
    @Test("A joined bridge bot leaves the ghost creator as the only peer", arguments: ["m.bridge", "uk.half-shot.bridge"])
    mutating func legacyPortal(alias: String) throws {
        let initial = try apply(state: roster + [bridge(alias: alias)])
        #expect(initial == direct)
        
        let updated = try apply(timeline: [member("@peer:test", name: "Updated")])
        #expect(updated == .direct(.init(userID: "@peer:test", displayName: "Updated")))
        let cleared = try apply(timeline: [bridge(alias: alias, content: "{}")])
        #expect(cleared == nil)
    }
    
    @Test("A legacy DM needs the joined bot when there is no other direct evidence")
    mutating func legacyType() throws {
        let legacy = bridge(content: #"{"bridgebot":"@bot:test","creator":"@peer:test","com.beeper.room_type":"dm"}"#)
        let initial = try apply(state: [legacy, member("@me:test"), member("@peer:test", name: "Peer")])
        #expect(initial == nil)
        let joined = try apply(timeline: [member("@bot:test")])
        #expect(joined == direct)
        let left = try apply(timeline: [member("@bot:test", membership: "leave")])
        #expect(left == nil)
    }
    
    @Test("Both aliases can identify the same bot when only one supplies the direct type")
    mutating func mixedAliases() throws {
        let legacy = bridge(alias: "uk.half-shot.bridge")
        let modern = bridge(content: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}"#)
        let initial = try apply(state: roster + [legacy, modern])
        #expect(initial == direct)
        let left = try apply(timeline: [member("@bot:test", membership: "leave")])
        #expect(left == direct)
        let cleared = try apply(timeline: [bridge(content: "{}")])
        #expect(cleared == nil)
    }
    
    @Test("An explicit group or space overrides the same three members and a direct target", arguments: [
        #"{"bridgebot":"@bot:test","com.beeper.room_type":"dm","com.beeper.room_type.v2":"group_dm"}"#,
        #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"space"}"#,
        #"{"bridgebot":"@bot:test","com.beeper.room_type":"group"}"#
    ])
    mutating func explicitGroup(content: String) throws {
        let initial = try apply(state: roster + [bridge()], targets: ["@peer:test"])
        #expect(initial == direct)
        let updated = try apply(timeline: [bridge(content: content)])
        #expect(updated == .group)
    }
    
    @Test("A conflicting or malformed second bridge blocks inference until cleared", arguments: [
        "null", "[]", #"{"bridgebot":"@bot:test","protocol":false}"#, #"{"creator":"@peer:test"}"#, #"{"bridgebot":"invalid"}"#,
        #"{"bridgebot":"@other:test"}"#, #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":false}"#,
        #"{"bridgebot":"@bot:test","com.beeper.room_type":null}"#
    ])
    mutating func conflictingAlias(content: String) throws {
        let initial = try apply(state: roster + [bridge()])
        #expect(initial == direct)
        let updated = try apply(timeline: [bridge(alias: "uk.half-shot.bridge", content: content)])
        #expect(updated == nil)
        let cleared = try apply(timeline: [bridge(alias: "uk.half-shot.bridge", content: "{}")])
        #expect(cleared == direct)
    }
    
    @Test("Distinct protocol IDs conflict even when the bot matches and the labels are absent")
    mutating func conflictingProtocols() throws {
        let first = bridge(content: #"{"bridgebot":"@bot:test","creator":"@peer:test","protocol":{"id":"one"}}"#)
        let second = bridge(alias: "uk.half-shot.bridge", content: #"{"bridgebot":"@bot:test","protocol":{"id":"two"}}"#)
        let initial = try apply(state: roster + [first])
        #expect(initial == direct)
        let conflict = try apply(timeline: [second])
        #expect(conflict == nil)
    }
    
    @Test("Three people cannot become a direct chat through a bot-like display name")
    mutating func humanMembers() throws {
        let people = [member("@me:test"), member("@bob:test", name: "@bot:test"), member("@peer:test")]
        let initial = try apply(state: people)
        #expect(initial == nil)
        let updated = try apply(timeline: [bridge()])
        #expect(updated == nil)
    }
    
    @Test("Invites and additional joins block inference until the extra member leaves", arguments: ["invite", "join"])
    mutating func additionalMember(membership: String) throws {
        let initial = try apply(state: roster + [bridge()])
        #expect(initial == direct)
        let extra = try apply(timeline: [member("@other:test", membership: membership)])
        #expect(extra == nil)
        let restored = try apply(timeline: [member("@other:test", membership: "leave")])
        #expect(restored == direct)
        let left = try apply(timeline: [member("@peer:test", membership: "leave")])
        #expect(left == nil)
    }
    
    @Test("Conflicting direct targets block inference until the account mapping clears", arguments: [["@bot:test"], ["@peer:test", "@other:test"]])
    mutating func directTargets(targets: [String]) throws {
        let initial = try apply(state: roster + [bridge()])
        #expect(initial == direct)
        let conflict = try apply(targets: targets)
        #expect(conflict == nil)
        let cleared = try apply(targets: [])
        #expect(cleared == direct)
    }
    
    @Test("The bridge bot can be functional but the peer cannot")
    mutating func functionalMembers() throws {
        let initial = try apply(state: roster + [bridge(), functional("@bot:test")])
        #expect(initial == direct)
        let conflict = try apply(timeline: [functional("@peer:test")])
        #expect(conflict == nil)
    }
    
    @Test("Both aliases for service members can confirm the bot but neither can hide a conflicting human")
    mutating func memberHints() throws {
        let modern = functional("@bot:test").replacingOccurrences(of: "io.element.functional_members", with: "m.member_hints")
        let plain = bridge(content: #"{"bridgebot":"@bot:test"}"#)
        let initial = try apply(state: roster + [plain])
        #expect(initial == nil)
        let confirmed = try apply(timeline: [modern])
        #expect(confirmed == direct)
        let conflict = try apply(timeline: [functional("@peer:test")])
        #expect(conflict == nil)
        let restored = try apply(timeline: [functional("@bot:test")])
        #expect(restored == direct)
    }
    
    @Test("Malformed functional membership blocks the trio until a valid replacement")
    mutating func malformedFunctionalMembers() throws {
        let invalid = #"{"type":"io.element.functional_members","state_key":"","content":{"service_members":false}}"#
        let initial = try apply(state: roster + [bridge(), invalid])
        #expect(initial == nil)
        let restored = try apply(timeline: [functional("@bot:test")])
        #expect(restored == direct)
    }
    
    @Test("A matching Beeper bot and ghost can identify a portal without bridge state", arguments: ["demo", "sh-demo", "sh-demo-2", "sh-signal3"])
    mutating func matchingNamespace(prefix: String) throws {
        let bot = "@\(prefix)bot:beeper.local"
        let peer = "@\(prefix)_42:beeper.local"
        let initial = try apply(state: [member("@me:test"), member(bot), member(peer)])
        #expect(initial == .direct(.init(userID: peer)))
        let malformed = try apply(timeline: [bridge(content: "null")])
        #expect(malformed == nil)
    }
    
    @Test("A partial or mismatched Beeper namespace is insufficient", arguments: [
        "@other_42:beeper.local", "@demo_42:beeper.local", "@sh-demo_:beeper.local", "@sh-demo_42:beeper.local.example", "@sh-demo_42:test"
    ])
    func mismatchedNamespace(peer: String) {
        #expect(!BeeperRoomMetadata.matchesBeeperNamespace(botID: "@sh-demobot:beeper.local", peerID: peer))
    }
    
    @Test("A cleared modern group marker cannot turn a legacy group DM into a one-to-one chat")
    mutating func groupAliasRemoved() throws {
        let legacy = bridge(alias: "uk.half-shot.bridge", content: #"{"bridgebot":"@bot:test","com.beeper.room_type":"dm"}"#)
        let group = bridge(content: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"group_dm"}"#)
        let initial = try apply(state: roster + [legacy, group])
        #expect(initial == .group)
        let updated = try apply(timeline: [bridge(content: "{}")])
        #expect(updated == .group)
        let dm = bridge(content: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}"#)
        let confirmed = try apply(timeline: [dm])
        #expect(confirmed == direct)
    }
    
    @Test("A malformed direct mapping cannot reuse a previous matching target", arguments: ["null", #"{"@different:test":["!chat:test"],"@invalid:test":false}"#])
    mutating func invalidReplacement(content: String) throws {
        let initial = try apply(state: roster + [bridge()], targets: ["@peer:test"])
        #expect(initial == direct)
        let update = #"{"next_batch":"delta","account_data":{"events":[{"type":"m.direct","content":\#(content)}]}}"#
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(update.utf8))
        let blocked = metadata.apply(response, ownUserID: "@me:test")
        #expect(blocked["!chat:test"]?.kind == nil)
        let restored = try apply(targets: [])
        #expect(restored == direct)
    }
    
    @Test("A bot field alone cannot hide a human or relabel a shrinking group", arguments: [
        #"{"bridgebot":"@bot:test"}"#, #"{"bridgebot":"@bot:test","com.beeper.room_type":"dm"}"#
    ])
    mutating func unconfirmedBot(content: String) throws {
        let ordinary = try apply(state: roster)
        #expect(ordinary == nil)
        let declared = try apply(timeline: [bridge(content: content)])
        #expect(declared == nil)
        let staleTarget = try apply(targets: ["@peer:test"])
        #expect(staleTarget == nil)
        let group = try apply(timeline: [member("@other:test")])
        #expect(group == nil)
        let smaller = try apply(timeline: [member("@other:test", membership: "leave")])
        #expect(smaller == nil)
        let corroborated = try apply(timeline: [functional("@bot:test")])
        #expect(corroborated == direct)
    }
    
    @Test("A broken mapping elsewhere preserves healthy DMs and keeps conflicts scoped to the affected room")
    mutating func unrelatedMapping() throws {
        let modern = bridge(content: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}"#)
        let initial = try apply(state: roster + [modern])
        #expect(initial == direct)
        let state = (roster + [bridge()]).joined(separator: ",")
        let json = """
        {"next_batch":"more","account_data":{"events":[{"type":"m.direct","content":{
          "@invalid:test":false,"@peer:test":["!good:test",null],"@different:test":[false,"!conflict:test"]
        }}]},"rooms":{"join":{
          "!good:test":{"state":{"events":[\(state)]}},
          "!conflict:test":{"state":{"events":[\(state)]}}
        }}}
        """
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
        let result = metadata.apply(response, ownUserID: "@me:test")
        #expect(result["!chat:test"]?.kind == direct)
        #expect(result["!good:test"]?.kind == direct)
        #expect(result["!conflict:test"]?.kind == nil)
    }
    
    @Test("A namespace-only portal first recognised on departure cannot become a raw DM with the remaining bot")
    mutating func namespaceDeparture() throws {
        let bot = "@demobot:beeper.local"
        let peer = "@demo_42:beeper.local"
        let initial = try apply(state: [member("@me:test"), member("@extra:test"), member(peer), member(bot)])
        #expect(initial == nil)
        let trio = try apply(timeline: [member("@extra:test", membership: "leave")])
        #expect(trio == .direct(UserProfile(userID: peer)))
        _ = try apply(timeline: [member(peer, membership: "leave")])
        let empty = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(#"{"next_batch":"later"}"#.utf8))
        let unresolved = try #require(metadata.apply(empty, ownUserID: "@me:test")["!chat:test"])
        #expect(unresolved.kind == nil)
        var raw = RoomSummary.mock(id: "!chat:test", name: "Relay", activeMembersCount: 2)
        raw.isDM = true
        raw.isDirect = true
        raw.heroes = [.init(userID: bot)]
        let result = raw.applying(unresolved)
        #expect(result.isDM == false)
        #expect(!result.isDirect)
        #expect(result.contact(ownUserID: "@me:test") == nil)
    }
    
    @Test("Additional helpers cannot turn a larger conversation into a pair")
    mutating func extraHelpers() throws {
        let dm = bridge(content: #"{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}"#)
        let helper = member("@helper:test")
        let initial = try apply(state: [member("@me:test"), member("@peer:test", name: "Peer"), helper, functional("@helper:test"), dm])
        #expect(initial == direct)
        let services = #"{"type":"io.element.functional_members","state_key":"","content":{"service_members":["@helper:test","@other:test"]}}"#
        let extra = try apply(timeline: [member("@other:test"), services])
        #expect(extra == nil)
    }
    
    private var roster: [String] {
        [member("@me:test"), member("@bot:test"), member("@peer:test", name: "Peer")]
    }
    
    private func member(_ id: String, membership: String = "join", name: String = "") -> String {
        let display = name.isEmpty ? "" : #","displayname":"\#(name)""#
        return #"{"type":"m.room.member","state_key":"\#(id)","content":{"membership":"\#(membership)"\#(display)}}"#
    }
    
    private func bridge(alias: String = "m.bridge", content: String = #"{"bridgebot":"@bot:test","creator":"@peer:test"}"#) -> String {
        #"{"type":"\#(alias)","state_key":"portal","content":\#(content)}"#
    }
    
    private func functional(_ id: String) -> String {
        #"{"type":"io.element.functional_members","state_key":"","content":{"service_members":["\#(id)"]}}"#
    }
    
    private mutating func apply(state: [String] = [], timeline: [String] = [], targets: [String]? = nil) throws -> BeeperRoomPresentation.Kind? {
        let account = targets.map { ids in
            let mapping = ids.map { #""\#($0)":["!chat:test"]"# }.joined(separator: ",")
            return #"{"type":"m.direct","content":{\#(mapping)}}"#
        } ?? ""
        let json = """
        {"next_batch":"cursor","account_data":{"events":[\(account)]},"rooms":{"join":{"!chat:test":{
          "state":{"events":[\(state.joined(separator: ","))]},"timeline":{"events":[\(timeline.joined(separator: ","))]}
        }}}}
        """
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
        return metadata.apply(response, ownUserID: "@me:test")["!chat:test"]?.kind
    }
}
