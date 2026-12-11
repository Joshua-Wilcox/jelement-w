//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct BeeperInboxProjectionTests {
    @Test("Equal order, edits, redactions and backup events preserve Archive until an original reaction returns the chat")
    func orderedActivity() throws {
        var room = BeeperInboxProjection.Room()
        #expect(!room.archived)
        try apply(&room, account: [marker(order: 9)])
        #expect(room.archived)
        try apply(&room, events: [
            message("$equal", order: 9), message("$old", order: -1),
            message("$edit", order: 11, content: #"{"msgtype":"m.text","m.relates_to":{"rel_type":"m.replace"}}"#),
            message("$notice", order: 15, content: #"{"msgtype":"m.notice"}"#),
            message("$backup", order: 15, extraUnsigned: #","com.beeper.from_backup":true"#),
            message("$redacted", order: 13, extraUnsigned: #","redacted_because":{}"#),
            message("localEcho", order: 17),
            message("$receipt", order: 18, type: "m.receipt"),
            message("$state", order: 19, extra: #","state_key":"""#)
        ])
        #expect(room.archived)
        #expect(room.coveredOrder == 9)
        try apply(&room, events: [message("$reaction", order: 10, type: "m.reaction", content: #"{"m.relates_to":{"rel_type":"m.annotation","event_id":"$target","key":"ok"}}"#)])
        #expect(!room.archived)
        #expect(room.marker?.order == 9)
        try apply(&room, account: [marker(order: 10)])
        #expect(room.archived)
    }
    
    @Test("Manual unread with a server timestamp returns across order boundaries and remains latched after a read")
    func remoteUnread() throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [marker(order: 50), unread(true, timestamp: 100)])
        #expect(room.archived)
        try apply(&room, account: [unread(true, timestamp: 101)])
        #expect(!room.archived)
        try apply(&room, account: [unread(false), marker(order: 50)])
        #expect(!room.archived)
        #expect(room.marker?.updated == 100)
    }
    
    @Test("A timestamp-free unread transition needs an established marker and continuous feed")
    func unreadTransition() throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [unread(false)])
        try apply(&room, account: [marker(order: nil), unread(true)])
        #expect(room.archived)
        try apply(&room, account: [unread(false)])
        try apply(&room, account: [unread(true)])
        #expect(!room.archived)
    }
    
    @Test("A zero or absent order requires a later live original with a strictly newer timestamp", arguments: [nil, Int64(0)])
    func timestampOnly(order: Int64?) throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [marker(order: order)], events: [message("$snapshot", order: 0, timestamp: 105)], incremental: false)
        #expect(room.archived)
        try apply(&room, events: [message("$snapshot", order: 0, timestamp: 105), message("$tie", order: 0, timestamp: 100)])
        #expect(room.archived)
        try apply(&room, events: [message("$thread", order: 0, timestamp: 101, content: #"{"msgtype":"m.image","m.relates_to":{"rel_type":"m.thread","event_id":"$root"}}"#)])
        #expect(!room.archived)
    }
    
    @Test("Omitted and malformed markers preserve confirmed placement while an explicit empty replacement clears it")
    func markerReplacement() throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [marker(order: -2)])
        #expect(room.incomplete && room.archived)
        try apply(&room, account: ["null", #"{"type":"com.beeper.inbox.done","content":{"unexpected":1}}"#], events: [message("$live", order: 30)])
        try apply(&room)
        #expect(room.marker?.order == -2)
        #expect(room.archived)
        try apply(&room, account: [#"{"type":"com.beeper.inbox.done","content":{}}"#])
        #expect(!room.archived)
        #expect(room.marker == nil)
    }
    
    @Test("Encrypted edits are ignored while a classified candidate retains its original delivery provenance")
    func encryptedCandidates() throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [marker(order: nil)])
        #expect(room.archived)
        try apply(&room, events: [message("$edit", order: 6, type: "m.room.encrypted", content: #"{"m.relates_to":{"rel_type":"m.replace"}}"#),
                                  message("$encrypted", order: 7, timestamp: 101, type: "m.room.encrypted", content: "{}")])
        #expect(room.archived && room.incomplete)
        #expect(room.candidates.count == 1)
        let candidate = try #require(room.candidates.first)
        #expect(candidate.activity.id == "$encrypted")
        room.observe(candidate, decrypted: true)
        #expect(!room.archived)
    }
    
    @Test("Limited history retains its opaque page token and cannot prove a timestamp-only return")
    func limitedHistory() throws {
        var room = BeeperInboxProjection.Room()
        try apply(&room, account: [marker(order: nil)])
        #expect(room.archived && !room.incomplete)
        try apply(&room, events: [message("$limited", order: 10, timestamp: 199)], limited: true)
        #expect(room.archived && room.incomplete)
        #expect(room.gap?.from == "opaque")
        #expect(room.coveredOrder == nil)
    }
    
    @Test("A thirteenth encrypted delivery survives restart and the displaced candidate can be replayed")
    func candidateOverflow() throws {
        var room = BeeperInboxProjection.Room()
        let old = (1...12).map { message("$\($0)", order: Int64($0), type: "m.room.encrypted", content: "{}") }
        try apply(&room, events: old, incremental: false, through: "old-page")
        #expect(room.candidates.count == 12)
        try apply(&room, account: [marker(order: 12)])
        #expect(room.archived)
        try apply(&room, events: [message("$13", order: 13, type: "m.room.encrypted", content: "{}")], from: "old-page", through: "new-page")
        let persisted = try JSONEncoder().encode(room)
        room = try JSONDecoder().decode(BeeperInboxProjection.Room.self, from: persisted)
        #expect(room.candidates.count == 12)
        #expect(room.gap?.from == "old-page")
        #expect(!room.recentEventIDs.contains("$1"))
        let newest = try #require(room.candidates.first)
        #expect(newest.activity.id == "$13")
        room.resolve(newest, qualifies: true)
        #expect(!room.archived)
        #expect(room.maximumOrder == 13)
        try apply(&room, events: [message("$13", order: 13, type: "m.room.encrypted", content: "{}")])
        #expect(!room.candidates.contains { $0.activity.id == "$13" })
        // Free a slot before knowing the latest order in the independent replay of the persisted page.
        room = try JSONDecoder().decode(BeeperInboxProjection.Room.self, from: persisted)
        let oldCandidate = try #require(room.candidates.last)
        room.resolve(oldCandidate, qualifies: false)
        try apply(&room, events: [old[0]], incremental: false, through: "old-page")
        #expect(room.candidates.contains { $0.activity.id == "$1" })
    }
    
    private func apply(_ room: inout BeeperInboxProjection.Room, account: [String] = [], events: [String] = [], incremental: Bool = true, limited: Bool = false, from: String? = nil, through: String? = nil) throws {
        let json = """
        {"account_data":{"events":[\(account.joined(separator: ","))]},
         "timeline":{"events":[\(events.joined(separator: ","))],"limited":\(limited),"prev_batch":"opaque"}}
        """
        try room.apply(JSONDecoder().decode(BeeperRoomMetadata.JoinedRoom.self, from: Data(json.utf8)), incremental: incremental, from: from, through: through)
    }
    
    private func marker(order: Int64?) -> String {
        let field = order.map { #","at_order":\#($0)"# } ?? ""
        return #"{"type":"com.beeper.inbox.done","content":{"at_ts":100,"updated_ts":100\#(field)}}"#
    }
    
    private func unread(_ flag: Bool, timestamp: Int64? = nil) -> String {
        let field = timestamp.map { #","ts":\#($0)"# } ?? ""
        return #"{"type":"m.marked_unread","content":{"unread":\#(flag)\#(field)}}"#
    }
    
    private func message(_ id: String, order: Int64, timestamp: Int64 = 100, type: String = "m.room.message", content: String = #"{"msgtype":"m.text"}"#,
                         extraUnsigned: String = "", extra: String = "") -> String {
        #"{"type":"\#(type)","event_id":"\#(id)","origin_server_ts":\#(timestamp),"content":\#(content),"unsigned":{"com.beeper.hs.order":\#(order)\#(extraUnsigned)}\#(extra)}"#
    }
}
