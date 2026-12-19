//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

struct BeeperInboxServiceTests {
    @Test("Bridge state arrives without an SDK position and never advances archive coverage")
    func missingAnchor() async throws {
        let server = InboxServerFixture([.init(200, bridgeSync("independent"))])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        #expect(server.requests.isEmpty)
        await service.sync(anchors: AsyncStream { $0.finish() }) { presentations = $0 }
        #expect(presentations["!a"] == contact)
        #expect(service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.count == 1)
        let request = try #require(server.requests.first)
        #expect(query(request, "since") == nil)
        #expect(query(request, "timeout") == "0")
        #expect(query(request, "set_presence") == "offline")
        let filter = try #require(query(request, "filter"))
        let object = try JSONSerialization.jsonObject(with: Data(filter.utf8))
        let root = try #require(object as? [String: Any])
        let room = try #require(root["room"] as? [String: Any])
        let types = ["m.bridge", "uk.half-shot.bridge", "io.element.functional_members", "m.member_hints", "m.room.member"]
        #expect((root["account_data"] as? [String: [String]])?["types"] == ["m.direct"])
        #expect((room["account_data"] as? [String: [String]])?["types"] == [])
        for section in ["state", "timeline"] {
            let events = try #require(room[section] as? [String: Any])
            #expect(events["types"] as? [String] == types)
        }
    }
    
    @Test("An initial response presents the contact before an unmatched token encounters a missing witness")
    func missingFirstWitness() async {
        let server = InboxServerFixture([.init(200, bridgeSync("foreign")), .init(200, emptySync("A"))])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        server.beforeReply = { request in
            if query(request, "full_state") == "true" { #expect(presentations["!a"] == contact) }
        }
        #expect(server.requests.isEmpty)
        await sync(service, "A") { presentations = $0 }
        #expect(presentations["!a"] == contact)
        #expect(service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.map { query($0, "since") } == [nil, "A"])
        await #expect(throws: BeeperInboxError.busy) { try await service.perform(.archive, roomID: "!a").get() }
    }
    
    @Test("Delayed contact membership completes partial bridge state even while the archive witness is missing")
    func delayedMembership() async {
        let partial = bridgeSync("initial").replacingOccurrences(of: #""membership":"join","displayname":"Contact""#, with: #""membership":"leave""#)
        let joined = #"{"type":"m.room.member","state_key":"@contact:test","content":{"membership":"join","displayname":"Contact"}}"#
        let server = InboxServerFixture([.init(200, partial)])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        await service.sync(anchors: AsyncStream { $0.finish() }) { presentations = $0 }
        #expect(presentations["!a"] != contact)
        server.replies = [.init(200, roomSync("foreign", events: [joined])), .init(200, emptySync("A"))]
        await sync(service, "A") { presentations = $0 }
        #expect(presentations["!a"] == contact)
        #expect(service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.count == 3)
    }
    
    @Test("A failed initial archive request falls back to state alone and retries without losing the contact")
    func failedInitialArchive() async {
        let server = InboxServerFixture([])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        server.respond = { request in
            let filter = try #require(query(request, "filter"))
            return filter.contains("com.beeper.inbox.done") ? .init(503) : .init(200, bridgeSync("independent"))
        }
        #expect(server.requests.isEmpty)
        await sync(service, "A") { presentations = $0 }
        #expect(presentations["!a"] == contact)
        #expect(service.snapshotPublisher.value.isCatchingUp)
        server.respond = nil
        server.replies = [.init(200, roomSync("A"))]
        await sync(service, "A") { presentations = $0 }
        #expect(presentations["!a"] == contact)
        #expect(!service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.count == 3)
    }
    
    @Test("A partial first barrier and a selective refresh preserve the bootstrapped contact")
    func partialRefresh() async throws {
        let witness = #"{"next_batch":"foreign","account_data":{"events":[{"type":"m.push_rules","content":{}}]},"rooms":{"join":{"!a":{},"!b":{}}}}"#
        let server = InboxServerFixture([.init(200, bridgeSync("initial"))])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        await service.sync(anchors: AsyncStream { $0.finish() }) { presentations = $0 }
        #expect(presentations["!a"] == contact)
        for token in ["A", "B"] {
            server.replies += [.init(200, emptySync("other")), .init(200, witness)]
            await sync(service, token, updatedRooms: ["!b"]) { presentations = $0 }
            #expect(presentations["!a"] == contact)
            #expect(!service.snapshotPublisher.value.isCatchingUp)
        }
        let selective = try #require(server.requests.last)
        #expect(query(selective, "filter")?.contains("!b") == true)
        #expect(server.requests.map { query($0, "since") } == [nil, nil, "A", "A", "B"])
    }
    
    @Test("Membership changes, bridge clears and a leave invalidate the old identity until sufficient state returns")
    func bridgeMembership() async {
        let extra = #"{"type":"m.room.member","state_key":"@other:test","content":{"membership":"join"}}"#
        let clear = #"{"type":"m.bridge","state_key":"","content":{}}"#
        let leave = #"{"next_batch":"F","rooms":{"leave":{"!a":{}}}}"#
        let server = InboxServerFixture([.init(200, bridgeSync("A")), .init(200, roomSync("B", events: [extra])),
                                         .init(200, roomSync("C", events: [extra.replacingOccurrences(of: "join", with: "leave")])),
                                         .init(200, roomSync("D", events: [clear])), .init(200, bridgeSync("E")),
                                         .init(200, leave), .init(200, roomSync("G")), .init(200, bridgeSync("H"))])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        #expect(server.requests.isEmpty)
        for token in ["A", "B", "C", "D", "E", "F", "G", "H"] {
            await sync(service, token) { presentations = $0 }
            #expect((presentations["!a"] == contact) == ["A", "C", "E", "H"].contains(token))
        }
    }
    
    @Test("A direct account data clear removes legacy DM evidence without discarding membership")
    func directAccountUpdate() async {
        let legacy = bridgeSync("A", bot: "leave").replacingOccurrences(of: #","com.beeper.room_type.v2":"dm""#, with: "")
        let direct = #"{"type":"m.direct","content":{"@contact:test":["!a"]}}"#
        let server = InboxServerFixture([.init(200, legacy),
                                         .init(200, #"{"next_batch":"B","account_data":{"events":[\#(direct)]}}"#),
                                         .init(200, #"{"next_batch":"C","account_data":{"events":[{"type":"m.direct","content":{}}]}}"#),
                                         .init(200, #"{"next_batch":"D","account_data":{"events":[\#(direct)]}}"#)])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        #expect(server.requests.isEmpty)
        for token in ["A", "B", "C", "D"] {
            await sync(service, token) { presentations = $0 }
            #expect((presentations["!a"]?.kind == contact.kind) == ["B", "D"].contains(token))
        }
    }
    
    @Test("Cancellation discards an in-flight state response before presentation")
    func cancelledPresentation() async throws {
        let gate = InboxGate()
        let server = InboxServerFixture([.init(200, bridgeSync("initial"))])
        let service = makeService(server)
        server.beforeReply = { _ in try await gate.wait() }
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task {
            await service.sync(anchors: AsyncStream { $0.finish() }) { _ in Issue.record("Published after cancellation") }
        }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(service.snapshotPublisher.value.isCatchingUp)
        read.cancel()
        gate.open()
        await read.value
        #expect(server.requests.count == 1)
    }
    
    @Test("A queued archive read cannot delay identity even after a transient state failure", arguments: [false, true])
    func slowArchive(firstAttemptFails: Bool) async throws {
        let server = InboxServerFixture([])
        var retries = 0
        let retry = {
            retries += 1
            if retries > 1 { throw CancellationError() }
        }
        let service = makeService(server, bootstrapDelay: .zero, retry: retry)
        let gate = InboxGate()
        let published = CurrentValueSubject<BeeperRoomPresentation?, Never>(nil)
        let ready = deferFulfillment(published) { $0 == contact }
        server.respond = { request in
            if query(request, "filter")?.contains("com.beeper.inbox.done") == true { return .init(200, roomSync("A")) }
            return firstAttemptFails && retries == 0 ? .init(503) : .init(200, bridgeSync("identity"))
        }
        server.beforeReply = { request in
            if query(request, "filter")?.contains("com.beeper.inbox.done") == true { try await gate.wait() }
        }
        #expect(published.value == nil)
        let read = Task { await sync(service, "A") { published.send($0["!a"]) } }
        defer { gate.open(); read.cancel() }
        try await ready.fulfill()
        #expect(retries == (firstAttemptFails ? 1 : 0))
        #expect(service.snapshotPublisher.value.isCatchingUp)
        gate.open()
        await read.value
        #expect(published.value == contact)
        #expect(!service.snapshotPublisher.value.isCatchingUp)
    }
    
    @Test("Stopping during the delayed state request's cleanup discards the completed archive response", arguments: [false, true])
    func cancelledArchive(restart: Bool) async throws {
        let server = InboxServerFixture([])
        let service = makeService(server, bootstrapDelay: .zero)
        let archive = InboxGate()
        let state = InboxGate()
        let cancelled = InboxGate()
        server.respond = { _ in .init(200, bridgeSync("A")) }
        server.beforeReply = { request in
            if query(request, "filter")?.contains("com.beeper.inbox.done") == true {
                try await archive.wait()
            } else {
                // Model a transport that still has to finish cleanup after receiving cancellation.
                let pending = Task { try await state.wait() }
                try await withTaskCancellationHandler {
                    try await pending.value
                } onCancel: {
                    Task { @MainActor in cancelled.open() }
                }
            }
        }
        let started = deferFulfillment(state.entered) { $0 }
        let read = Task { await sync(service, "A") { _ in Issue.record("Published from an obsolete session") } }
        defer { archive.open(); state.open(); read.cancel() }
        try await started.fulfill()
        #expect(archive.entered.value)
        archive.open()
        try await cancelled.wait()
        if restart {
            await service.stop()
            service.start()
        } else {
            read.cancel()
        }
        state.open()
        await read.value
        #expect(service.snapshotPublisher.value.isCatchingUp)
    }
    
    @Test("Partial barriers neither promote a stale recipient nor cancel recovery on the next message", arguments: [false, true])
    func overtakenBarrier(initial: Bool) async throws {
        let witness = #"{"next_batch":"other","account_data":{"events":[{"type":"m.push_rules","content":{}}]},"rooms":{"join":{"!a":{}}}}"#
        let gate = InboxGate()
        let server = InboxServerFixture([])
        let service = makeService(server)
        if !initial {
            server.replies = [.init(200, roomSync("A"))]
            await sync(service, "A")
        }
        server.replies = [.init(200, bridgeSync("foreign")), .init(200, witness)]
        server.beforeReply = { request in
            if query(request, "full_state") == nil { try await gate.wait() }
        }
        var published: [BeeperRoomPresentation] = []
        let started = deferFulfillment(gate.entered) { $0 }
        let read = Task {
            await sync(service, "B") {
                if let presentation = $0["!a"] { published.append(presentation) }
            }
        }
        defer { gate.open(); read.cancel() }
        try await started.fulfill()
        #expect(published.isEmpty)
        service.receivedSDKAnchor("C", updatedRooms: ["!a"])
        gate.open()
        await read.value
        #expect(published.isEmpty)
        #expect(service.snapshotPublisher.value.isCatchingUp)
        
        server.beforeReply = nil
        let replacement = bridgeSync("latest").replacingOccurrences(of: "@contact:test", with: "@new:test")
        server.replies = [.init(200, replacement), .init(200, roomSync("C", events: [activity(9)]))]
        await sync(service, "C") {
            if let presentation = $0["!a"] { published.append(presentation) }
        }
        #expect(published.last?.kind == .direct(.init(userID: "@new:test", displayName: "Contact")))
        #expect(!published.contains(contact))
        #expect(!service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.suffix(2).map { query($0, "since") } == [nil, "B"])
    }
    
    @Test("A complete joined snapshot discards missing rooms before a partial rejoin")
    func missedLeave() async {
        let server = InboxServerFixture([.init(200, bridgeSync("initial")), .init(200, emptySync("A")), .init(200, roomSync("B"))])
        let service = makeService(server)
        var presentations: [String: BeeperRoomPresentation] = [:]
        await service.sync(anchors: AsyncStream { $0.finish() }) { presentations = $0 }
        #expect(presentations["!a"] == contact)
        await sync(service, "A") { presentations = $0 }
        #expect(presentations["!a"] == nil)
        await sync(service, "B") { presentations = $0 }
        #expect(presentations["!a"] == nil)
    }
    
    @Test("A changed room cannot publish a stale DM from before another join or departure", arguments: [false, true])
    func outdatedContact(leave: Bool) async throws {
        let gate = InboxGate()
        let other = #"{"type":"m.room.member","state_key":"@fourth:test","content":{"membership":"join"}} "#
        let next = leave ? emptySync("latest") : bridgeSync("latest").replacingOccurrences(of: "]}}}}}", with: ",\(other)]}}}}}")
        let server = InboxServerFixture([.init(200, bridgeSync("old")), .init(200, next)])
        let service = makeService(server)
        server.beforeReply = { _ in try await gate.wait() }
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task {
            await service.sync(anchors: AsyncStream { $0.finish() }) { #expect($0["!a"] != contact) }
        }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(server.requests.count == 1)
        service.receivedSDKAnchor("updated", updatedRooms: ["!a"])
        gate.open()
        await read.value
        #expect(server.requests.count == 2)
        #expect(service.snapshotPublisher.value.isCatchingUp)
    }
    
    @Test("Overlapping ordinary updates preserve the confirmed contact without more initial reads")
    func overlappingMessages() async {
        let server = InboxServerFixture([.init(200, bridgeSync("A")), .init(200, roomSync("B")), .init(200, roomSync("C"))])
        let service = makeService(server)
        var visible: [String: BeeperRoomPresentation] = [:]
        await sync(service, "A") { visible = $0 }
        #expect(visible["!a"] == contact)
        server.beforeReply = { _ in service.receivedSDKAnchor("C", updatedRooms: ["!a"]) }
        await sync(service, "B") { #expect($0["!a"] == contact) }
        server.beforeReply = nil
        await sync(service, "C") { #expect($0["!a"] == contact) }
        #expect(server.requests.map { query($0, "since") } == [nil, "A", "B"])
        #expect(!service.snapshotPublisher.value.isCatchingUp)
    }
    
    @Test("A lost archive response survives restart and storage loss without a second clock write", arguments: [false, true])
    func unknownCommit(loseFile: Bool) async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let server = InboxServerFixture([.init(200, emptySync("A")), .init(200), .init(503), .init(200, #"{"updated_ts":false}"#)])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await #expect(throws: BeeperInboxError.unconfirmed) { try await service.perform(.archive, roomID: "!a").get() }
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        await service.stop()
        if loseFile { try FileManager.default.removeItem(at: file) }
        let resumed = makeService(server, cacheURL: file)
        if loseFile {
            await #expect(throws: BeeperInboxError.busy) { try await resumed.perform(.archive, roomID: "!a").get() }
            server.replies.append(.init(200, emptySync("B")))
            await sync(resumed, "B")
        }
        server.replies.append(.init(200, markerContent(9)))
        try await resumed.perform(.archive, roomID: "!a").get()
        #expect(server.requests.filter { $0.httpMethod == "PUT" }.count == 1)
        #expect(server.requests.last?.httpMethod == "GET")
        #expect(resumed.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(resumed.snapshotPublisher.value.incompleteRoomIDs.isEmpty)
    }
    
    @Test("Mark unread requests the flag and explicitly restores even when already marked unread")
    func markUnreadInArchive() async throws {
        let server = InboxServerFixture([.init(200, archivedSync), .init(200), .init(200)])
        let service = makeService(server)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        try await service.perform(.markUnreadAndRestore, roomID: "!a").get()
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        let writes = server.requests.filter { $0.httpMethod == "PUT" }
        #expect(writes.count == 2)
        #expect(try JSONDecoder().decode([String: Bool].self, from: #require(writes.first?.httpBody)) == ["marked_unread": true])
        #expect(try JSONDecoder().decode([String: Bool].self, from: #require(writes.last?.httpBody)) == [:])
    }
    
    @Test("Successful unread and denied restore report the partial outcome and retain the confirmed marker")
    func partialRestore() async {
        let server = InboxServerFixture([.init(200, archivedSync), .init(200), .init(403)])
        let service = makeService(server)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        await #expect(throws: BeeperInboxError.unreadApplied(restoreError: .permissionDenied)) { try await service.perform(.markUnreadAndRestore, roomID: "!a").get() }
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
    }
    
    @Test("Filtered responses ahead of Rust cannot acknowledge its queued room key and leaving evicts the room")
    func filteredReaderAhead() async throws {
        let barrier = #"{"next_batch":"foreign","account_data":{"events":[{"type":"m.push_rules","content":{}}]},"rooms":{"leave":{"!a":{}}}}"#
        let server = InboxServerFixture([.init(200, archivedSync), .init(200, emptySync("C")), .init(200, barrier)])
        let service = makeService(server)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        await sync(service, "B")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(!service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.map { query($0, "since") } == [nil, "A", "B"])
        #expect(try query(#require(server.requests.last), "full_state") == "true")
    }
    
    @Test("Stopping a session disables writes until its next foreground pass")
    func suspendedSession() async throws {
        let server = InboxServerFixture([.init(200)])
        let service = makeService(server)
        #expect(server.requests.isEmpty)
        await service.stop()
        await #expect(throws: BeeperInboxError.cancelled) { try await service.perform(.restore, roomID: "!a").get() }
        #expect(server.requests.isEmpty)
        service.start()
        try await service.perform(.restore, roomID: "!a").get()
        #expect(server.requests.count == 1)
    }
    
    @Test("Only the owning device can restore a cached marker and SDK checkpoint")
    func deviceCache() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = InboxServerFixture([.init(200, archivedSync)])
        let service = makeService(server, cacheURL: file)
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await sync(service, "A")
        await service.stop()
        #expect(makeService(server, cacheURL: file).snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(makeService(InboxServerFixture([], deviceID: "another"), cacheURL: file).snapshotPublisher.value.archivedRoomIDs.isEmpty)
        let cache = try String(contentsOf: file, encoding: .utf8)
        #expect(cache.contains(#""checkpoint":"A""#))
        #expect(!cache.contains("sidecar-after-key"))
    }
    
    @Test("An in-flight room write excludes another intent and stop cancels it before the projection changes")
    func concurrentWrite() async throws {
        let gate = InboxGate()
        defer { gate.open() }
        let server = InboxServerFixture([.init(200)])
        server.beforeReply = { _ in try await gate.wait() }
        let service = makeService(server)
        #expect(!gate.entered.value)
        let pending = deferFulfillment(gate.entered) { $0 }
        let write = Task { await service.perform(.restore, roomID: "!a") }
        try await pending.fulfill()
        #expect(service.snapshotPublisher.value.busyRoomIDs == ["!a"])
        await #expect(throws: BeeperInboxError.busy) { try await service.perform(.restore, roomID: "!a").get() }
        await service.stop()
        await #expect(throws: BeeperInboxError.cancelled) { try await write.value.get() }
        #expect(service.snapshotPublisher.value.busyRoomIDs.isEmpty)
    }
    
    @Test("A held response from a stopped session cannot overwrite the resumed projection")
    func lateSyncResponse() async throws {
        let gate = InboxGate()
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10))), .init(200, roomSync("B"))])
        let service = makeService(server)
        server.beforeReply = { _ in if !gate.entered.value { try await gate.wait() } }
        let entered = deferFulfillment(gate.entered) { $0 }
        let earlier = Task { await sync(service, "A") }
        defer { gate.open(); earlier.cancel() }
        try await entered.fulfill()
        #expect(service.snapshotPublisher.value.isCatchingUp)
        await service.stop()
        service.start()
        await sync(service, "B")
        gate.open()
        await earlier.value
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(!service.snapshotPublisher.value.isCatchingUp)
        #expect(server.requests.count == 2)
    }
    
    @Test("An SDK key update retries an undecryptable event in the same foreground")
    func lateRoomKey() async throws {
        let encrypted = """
        {"next_batch":"A","rooms":{"join":{"!a":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"updated_ts":5,"at_ts":5,"at_order":5}}]},
        "timeline":{"events":[{"event_id":"$e","type":"m.room.encrypted","origin_server_ts":8,"unsigned":{"com.beeper.hs.order":8},"content":{}}]}}}}}
        """
        let server = InboxServerFixture([.init(200, encrypted), .init(200, emptySync("B"))])
        let lookups = CurrentValueSubject<Int, Never>(0)
        let service = makeService(server) { id, eventID in
            #expect(id == "!a" && eventID == "$e")
            lookups.send(lookups.value + 1)
            return lookups.value == 1 ? nil : true
        }
        #expect(lookups.value == 0)
        let first = deferFulfillment(lookups) { $0 == 1 }
        await sync(service, "A")
        try await first.fulfill()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        let resolved = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs.isEmpty && $0.incompleteRoomIDs.isEmpty }
        await sync(service, "B")
        try await resolved.fulfill()
        #expect(lookups.value == 2)
        #expect(server.requests.count == 2)
        await service.stop()
    }
    
    @Test("The newest encrypted return gets a decryption slot ahead of twelve old events")
    func encryptedBurst() async throws {
        let old = (1...12).map { activity($0, encrypted: true) }
        let server = InboxServerFixture([.init(200, roomSync("A", events: old)),
                                         .init(200, roomSync("B", marker: markerContent(12), events: [activity(13, encrypted: true)]))])
        var lookups: [String] = []
        let service = makeService(server) { _, id in
            lookups.append(id)
            return id == "$13" ? true : nil
        }
        await sync(service, "A")
        #expect(lookups.isEmpty)
        let archived = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs == ["!a"] }
        await sync(service, "B")
        try await archived.fulfill()
        let returned = deferFulfillment(service.snapshotPublisher) { !$0.isCatchingUp && $0.archivedRoomIDs.isEmpty }
        try await returned.fulfill()
        #expect(lookups == ["$13"])
        await service.stop()
    }
    
    @Test("A missing covered event found by bounded history can return an ordered archived room")
    func gapRecovery() async throws {
        let limited = #"{"next_batch":"A","rooms":{"join":{"!a":{"timeline":{"limited":true,"prev_batch":"older","events":[]},"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"at_order":9,"updated_ts":20,"at_ts":20}}]}}}}}"#
        let page = #"{"chunk":[{"event_id":"$missed","origin_server_ts":18,"type":"m.room.message","content":{"msgtype":"m.text"},"unsigned":{"com.beeper.hs.order":10}}]}"#
        let server = InboxServerFixture([.init(200, limited), .init(200, page)])
        let service = makeService(server)
        #expect(server.requests.isEmpty)
        let archived = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs == ["!a"] }
        await sync(service, "A")
        try await archived.fulfill()
        let returned = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs.isEmpty }
        try await returned.fulfill()
        #expect(server.requests.count == 2)
        #expect(server.requests.last?.url?.lastPathComponent == "messages")
        let query = try #require(server.requests.last?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        #expect(query.contains(.init(name: "limit", value: "50")))
        #expect(query.contains(.init(name: "from", value: "older")))
        await service.stop()
    }
    
    @Test("A worker timeout retains the old boundary until the missed remote activity is delivered")
    func workerCatchUp() async throws {
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10))), .init(200, emptySync("A")), .init(200, roomSync("B", events: [activity(11)]))])
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let gate = InboxGate()
        let service = makeService(server, cacheURL: file, retry: gate.wait)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task { await sync(service, "B") }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(try String(contentsOf: file, encoding: .utf8).contains(#""checkpoint":"A""#))
        #expect(service.snapshotPublisher.value.isCatchingUp)
        gate.open()
        await read.value
        #expect(server.requests.map { query($0, "since") } == [nil, "A", "A"])
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8).contains(#""checkpoint":"B""#))
        server.replies.append(.init(200, roomSync("D", marker: markerContent(11), events: [activity(11)])))
        await sync(service, "D")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
    }
    
    @Test("A transient read failure resumes from the same persisted cursor")
    func transientRead() async throws {
        let server = InboxServerFixture([.init(200, archivedSync), .init(503), .init(200, roomSync("B", marker: "{}"))])
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let gate = InboxGate()
        let service = makeService(server, cacheURL: file, retry: gate.wait)
        await sync(service, "A")
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task { await sync(service, "B") }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(try String(contentsOf: file, encoding: .utf8).contains(#""checkpoint":"A""#))
        gate.open()
        await read.value
        #expect(server.requests.map { query($0, "since") } == [nil, "A", "A"])
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
    }
    
    @Test("An unrelated response token needs a witnessed snapshot and explicit recovery of the missing interval")
    func unrelatedWorkerPosition() async throws {
        let barrier = roomSync("foreign", marker: markerContent(10)).replacingOccurrences(of: #""rooms":"#, with: #""account_data":{"events":[{"type":"m.push_rules","content":{}}]},"rooms":"#)
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10))), .init(200, emptySync("C")), .init(200, emptySync("B"))])
        let gate = InboxGate()
        let service = makeService(server, retry: gate.wait)
        await sync(service, "A")
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task { await sync(service, "B") }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(service.snapshotPublisher.value.isCatchingUp)
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        server.replies += [.init(200, emptySync("C")), .init(200, barrier), .init(200, #"{"chunk":[\#(activity(11))]}"#)]
        let returned = deferFulfillment(service.snapshotPublisher) { !$0.isCatchingUp && $0.archivedRoomIDs.isEmpty }
        gate.open()
        await read.value
        try await returned.fulfill()
        #expect(server.requests.map { query($0, "since") } == [nil, "A", "B", "A", "B", nil])
        let history = try #require(server.requests.last)
        #expect(query(history, "from") == "B")
        #expect(query(history, "to") == "A")
    }
    
    @Test("Rejecting a persisted cursor replaces old markers and absent rooms before resuming at the SDK anchor")
    func rejectedCheckpoint() async {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let initial = """
        {"next_batch":"A","rooms":{"join":{"!left":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":\(markerContent(1))}]}},
        "!a":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":\(markerContent(10))}]}}}}}
        """
        let replacement = roomSync("B")
        let server = InboxServerFixture([.init(200, initial)])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!left", "!a"])
        await service.stop()
        let resumed = makeService(server, cacheURL: file)
        server.replies += [.init(200, replacement), .init(400, #"{"errcode":"M_UNKNOWN","error":"Invalid stream token"}"#), .init(200, replacement)]
        await sync(resumed, "B")
        #expect(resumed.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(!resumed.snapshotPublisher.value.isCatchingUp)
        server.replies.append(.init(200, roomSync("D", marker: markerContent(20))))
        await sync(resumed, "D")
        #expect(resumed.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(server.requests.map { query($0, "since") } == [nil, nil, "A", nil, "B"])
    }
    
    @Test("An archive tap during resumed sync cannot send the cached order")
    func foregroundArchive() async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let server = InboxServerFixture([.init(200, roomSync("A", events: [activity(10)]))])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        await service.stop()
        service.start()
        let updated = roomSync("B", events: [activity(11)])
        server.replies += [.init(200, updated), .init(200, updated)]
        let gate = InboxGate()
        server.beforeReply = { if query($0, "since") == "A" { try await gate.wait() } }
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task { await sync(service, "B") }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        #expect(service.snapshotPublisher.value.isCatchingUp)
        await #expect(throws: BeeperInboxError.busy) { try await service.perform(.archive, roomID: "!a").get() }
        #expect(!server.requests.contains { $0.httpMethod == "PUT" })
        gate.open()
        await read.value
        server.replies += [.init(200), .init(200), .init(200, markerContent(11))]
        try await service.perform(.archive, roomID: "!a").get()
        let write = try #require(server.requests.first { $0.httpMethod == "PUT" })
        #expect(try JSONDecoder().decode([String: [String: Int]].self, from: #require(write.httpBody)) == ["done": ["at_order": 11]])
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
    }
    
    @Test("A delayed PUT response reads back the newer remote archive or restore and persists it", arguments: [false, true])
    func remoteMarkerDuringWrite(archive: Bool) async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let initial = roomSync("A", marker: archive ? nil : markerContent(10), events: [activity(10)])
        let server = InboxServerFixture([.init(200, initial)])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
        var stored = archive ? "{}" : markerContent(10)
        server.respond = { request in
            switch request.url?.lastPathComponent {
            case "inbox_state": return unsupported
            case "sync": return .init(200, roomSync("B", marker: stored))
            case "com.beeper.inbox.done":
                if request.httpMethod == "PUT" {
                    let body = try #require(request.httpBody)
                    stored = try #require(String(data: body, encoding: .utf8))
                    return .init(200)
                }
                return .init(200, stored)
            default: throw BeeperInboxError.unavailable
            }
        }
        let gate = InboxGate()
        server.beforeReply = { request in
            if request.httpMethod == "PUT", request.url?.lastPathComponent == "com.beeper.inbox.done" { try await gate.wait() }
        }
        let entered = deferFulfillment(gate.entered) { $0 }
        let write = Task { await service.perform(archive ? .archive : .restore, roomID: "!a") }
        defer { gate.open(); write.cancel() }
        try await entered.fulfill()
        #expect((stored == "{}") == !archive)
        stored = archive ? "{}" : markerContent(25)
        await sync(service, "B")
        gate.open()
        await #expect(throws: BeeperInboxError.unconfirmed) { try await write.value.get() }
        #expect(server.requests.last?.httpMethod == "GET")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
        await service.stop()
        #expect(makeService(server, cacheURL: file).snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
    }
    
    @Test("An unarchived room can resolve encrypted activity or limited history for an unsupported inbox route", arguments: [false, true])
    func selectedRoomEvidence(encrypted: Bool) async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let update = roomSync("A", events: encrypted ? [activity(17, encrypted: true)] : [], limited: !encrypted)
        let server = InboxServerFixture([.init(200, update), .init(200), unsupported])
        if !encrypted { server.replies.append(.init(200, #"{"chunk":[\#(activity(17))]}"#)) }
        server.replies.append(.init(200))
        var decrypted: [String] = []
        let service = makeService(server, cacheURL: file) { _, eventID in decrypted.append(eventID); return true }
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        #expect(server.requests.count == 1)
        try await service.perform(.archive, roomID: "!a").get()
        let request = try #require(server.requests.last)
        #expect(request.url?.lastPathComponent == "com.beeper.inbox.done")
        #expect(try JSONDecoder().decode(BeeperArchiveMarker.self, from: #require(request.httpBody)).order == 17)
        #expect(decrypted == (encrypted ? ["$17"] : []))
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
    }
    
    @Test("A failed durable intent save prevents either archive PUT")
    func unavailableIntentFile() async {
        let missing = temporaryFile.appending(path: "no-parent.json")
        let server = InboxServerFixture([.init(200, roomSync("A", events: [activity(10)])), .init(200)])
        let service = makeService(server, cacheURL: missing)
        await sync(service, "A")
        #expect(!service.snapshotPublisher.value.isCatchingUp)
        await #expect(throws: BeeperInboxError.unavailable) { try await service.perform(.archive, roomID: "!a").get() }
        #expect(server.requests.allSatisfy { $0.httpMethod == "GET" })
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
    }
    
    @Test("A stale cached unread flag still sends the standard room flag before explicit restore")
    func fallbackUnread() async throws {
        let server = InboxServerFixture([.init(200, archivedSync), unsupported, .init(200), .init(200)])
        let service = makeService(server)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        var serverUnread = false
        server.beforeReply = { request in
            if request.url?.lastPathComponent == "m.marked_unread" {
                #expect(request.httpMethod == "PUT")
                serverUnread = try JSONDecoder().decode([String: Bool].self, from: #require(request.httpBody))["unread"] == true
            } else if request.url?.lastPathComponent == "com.beeper.inbox.done" {
                #expect(serverUnread)
            }
        }
        try await service.perform(.markUnreadAndRestore, roomID: "!a").get()
        #expect(serverUnread)
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(server.requests.suffix(2).map { $0.url?.lastPathComponent } == ["m.marked_unread", "com.beeper.inbox.done"])
    }
    
    @Test("A timeline ahead of the SDK can prove a timestamp return when the exact live interval arrives", arguments: [false, true], [false, true])
    func aheadOfCheckpoint(encrypted: Bool, initial: Bool) async {
        let event = activity(12, encrypted: encrypted)
        let barrier = roomSync("foreign", marker: markerContent(0), events: [event])
            .replacingOccurrences(of: #""rooms":"#, with: #""account_data":{"events":[{"type":"m.push_rules","content":{}}]},"rooms":"#)
        let server = InboxServerFixture([])
        let service = makeService(server) { _, _ in true }
        if initial {
            #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
            server.replies.append(.init(200, roomSync("C", marker: markerContent(0), events: [event])))
        } else {
            server.replies.append(.init(200, roomSync("A", marker: markerContent(0))))
            await sync(service, "A")
            #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
            server.replies.append(.init(200, emptySync("C")))
        }
        server.replies.append(.init(200, barrier))
        server.respond = { request in
            if request.url?.lastPathComponent == "messages" { return .init(200, #"{"chunk":[]}"#) }
            return server.replies.isEmpty ? .init(200, roomSync("D", events: [event])) : server.replies.removeFirst()
        }
        defer { server.respond = nil }
        await sync(service, "B")
        await service.waitForReconciliation()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        await sync(service, "D")
        await service.waitForReconciliation()
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await service.stop()
    }
    
    @Test("A stale marker GET cannot supersede a synced choice during a clock archive or ambiguous restore", arguments: [false, true], [false, true])
    func laggingReadback(archive: Bool, duringPut: Bool) async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let server = InboxServerFixture([.init(200, roomSync("A", marker: archive ? nil : markerContent(10)))])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
        let put = InboxGate()
        let get = InboxGate()
        var sent = false
        server.respond = { request in
            if request.url?.lastPathComponent == "sync" { return .init(200, roomSync("B", marker: archive ? "{}" : markerContent(25))) }
            if request.httpMethod == "PUT" {
                sent = true
                return .init(archive ? 200 : 503)
            }
            return .init(200, sent && archive ? markerContent(20) : "{}")
        }
        server.beforeReply = { request in
            guard sent, request.url?.lastPathComponent != "sync" else { return }
            if request.httpMethod == "PUT" { try await put.wait() } else { try await get.wait() }
        }
        let writing = deferFulfillment(put.entered) { $0 }
        let reading = deferFulfillment(get.entered) { $0 }
        let write = Task { await service.perform(archive ? .archive : .restore, roomID: "!a") }
        defer { put.open(); get.open(); write.cancel() }
        try await writing.fulfill()
        if duringPut { await sync(service, "B") }
        put.open()
        try await reading.fulfill()
        if !duringPut { await sync(service, "B") }
        get.open()
        await #expect(throws: BeeperInboxError.unconfirmed) { try await write.value.get() }
        #expect(service.snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
        await service.stop()
        #expect(makeService(server, cacheURL: file).snapshotPublisher.value.archivedRoomIDs.contains("!a") == !archive)
    }
    
    @Test("A leave received after a local archive evicts the room across restart")
    func delayedLeave() async throws {
        let file = temporaryFile
        defer { try? FileManager.default.removeItem(at: file) }
        let leave = #"{"next_batch":"B","rooms":{"leave":{"!a":{}}}}"#
        let server = InboxServerFixture([.init(200, roomSync("A")), .init(200), .init(200), .init(200, leave), .init(200, markerContent(10))])
        let service = makeService(server, cacheURL: file)
        await sync(service, "A")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        let put = InboxGate()
        let gate = InboxGate()
        server.beforeReply = { request in
            if request.httpMethod == "PUT" { try await put.wait() }
            if request.url?.lastPathComponent == "sync" { try await gate.wait() }
        }
        let writing = deferFulfillment(put.entered) { $0 }
        let write = Task { await service.perform(.archive, roomID: "!a") }
        defer { put.open(); write.cancel() }
        try await writing.fulfill()
        let entered = deferFulfillment(gate.entered) { $0 }
        let read = Task { await sync(service, "B") }
        defer { gate.open(); read.cancel() }
        try await entered.fulfill()
        put.open()
        try await write.value.get()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        gate.open()
        await read.value
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await service.stop()
        #expect(makeService(server, cacheURL: file).snapshotPublisher.value.archivedRoomIDs.isEmpty)
    }
    
    @Test("History tries a displaced original even when all twelve retained events lack keys")
    func displacedOriginal() async {
        let events = (11...23).map { activity($0, encrypted: true) }
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10), events: events)),
                                         .init(200, #"{"chunk":[\#(events[0])]}"#)])
        var attempts: [String] = []
        let service = makeService(server) { _, id in
            attempts.append(id)
            return id == "$11" ? true : nil
        }
        #expect(attempts.isEmpty)
        await sync(service, "A")
        await service.waitForReconciliation()
        #expect(attempts == ["$23", "$11"])
        #expect(server.requests.last?.url?.lastPathComponent == "messages")
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        await service.stop()
    }
    
    @Test("Two busy encrypted rooms share history and advance through pending keys over consecutive budgets", arguments: [false, true])
    func rotatingCandidates(limited: Bool) async {
        let events = (11...22).map { activity($0, encrypted: true) }.joined(separator: ",")
        let room = """
        {"account_data":{"events":[{"type":"com.beeper.inbox.done","content":\(markerContent(10))}]},
        "timeline":{"events":[\(events)],"limited":\(limited),"prev_batch":"page"}}
        """
        let initial = #"{"next_batch":"A","rooms":{"join":{"!a":\#(room),"!b":\#(room)}}}"#
        let server = InboxServerFixture([.init(200, initial), .init(200, #"{"chunk":[]}"#), .init(200, #"{"chunk":[]}"#)])
        var instant = ContinuousClock.now
        var attempts: [String: [String]] = [:]
        let service = makeService(server, decrypt: { id, event in
            attempts[id, default: []].append(event)
            return event == "$12" ? true : nil
        }, now: { instant })
        #expect(attempts.isEmpty)
        await sync(service, "A", updatedRooms: ["!a", "!b"])
        await service.waitForReconciliation()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a", "!b"])
        #expect(server.requests.filter { $0.url?.lastPathComponent == "messages" }.count == (limited ? 2 : 0))
        #expect(attempts["!a"]?.count == (limited ? 9 : 10))
        #expect(attempts["!b"]?.count == (limited ? 9 : 10))
        instant = instant.advanced(by: .seconds(60))
        service.receivedSDKAnchor("later", updatedRooms: [])
        await service.waitForReconciliation()
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        for id in ["!a", "!b"] {
            #expect(attempts[id] == (12...22).reversed().map { "$\($0)" })
        }
        await service.stop()
    }
    
    @Test("Unrelated room updates preserve a retry for a key-only SDK response")
    func unrelatedActivity() async {
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10), events: [activity(11, encrypted: true)]))])
        var attempts = 0
        var ready = false
        let service = makeService(server) { _, _ in
            attempts += 1
            return ready ? true : nil
        }
        await sync(service, "A")
        await service.waitForReconciliation()
        #expect(attempts == 1)
        for index in 1...25 {
            let token = "other-\(index)"
            server.replies.append(.init(200, roomSync(token, events: [activity(index)]).replacingOccurrences(of: "!a", with: "!b")))
            await sync(service, token, updatedRooms: ["!b"])
            await service.waitForReconciliation()
        }
        #expect(attempts == 1)
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        ready = true
        server.replies.append(.init(200, emptySync("key")))
        await sync(service, "key", updatedRooms: [])
        await service.waitForReconciliation()
        #expect(attempts == 2)
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await service.stop()
    }
    
    @Test("An exhausted foreground allowance replenishes on a later SDK anchor")
    func retryWindow() async {
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10), events: [activity(11, encrypted: true)]))])
        var instant = ContinuousClock.now
        var attempts = 0
        let service = makeService(server, decrypt: { _, _ in
            attempts += 1
            return attempts > 20 ? true : nil
        }, now: { instant })
        await sync(service, "A")
        await service.waitForReconciliation()
        #expect(attempts == 1)
        for index in 1...22 {
            service.receivedSDKAnchor("key-\(index)", updatedRooms: [])
            await service.waitForReconciliation()
        }
        #expect(attempts == 20)
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        instant = instant.advanced(by: .seconds(60))
        service.receivedSDKAnchor("later", updatedRooms: [])
        await service.waitForReconciliation()
        #expect(attempts == 21)
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await service.stop()
    }
    
    @Test("The decrypted callback distinguishes hidden edits from originals by room and event ID", arguments: [false, true])
    func decryptedRelation(edit: Bool) async throws {
        let server = InboxServerFixture([.init(200, roomSync("A", marker: markerContent(10), events: [activity(11, encrypted: true)]))])
        let text = MessageType.text(content: .init(body: "", formatted: nil))
        let message = MessageLikeEventContent.roomMessage(messageType: text, inReplyToEventId: nil)
        let service = makeService(server) { _, _ in BeeperInboxMessageProof.classify(message, threadRoot: nil) }
        await sync(service, "A")
        await service.waitForReconciliation()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        let original = #"{"msgtype":"m.text"}"#
        let replacement = #"{"msgtype":"m.text","m.relates_to":{"rel_type":"m.replace","event_id":"$target"}}"#
        try service.receive(#require(BeeperInboxMessageProof(roomID: "!other", eventID: "$11", sticker: false, content: original)))
        try service.receive(#require(BeeperInboxMessageProof(roomID: "!a", eventID: "$12", sticker: false, content: original)))
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        let listener = BeeperInboxMessageListener(roomID: "!a") { service.receive($0) }
        let resolved = deferFulfillment(service.snapshotPublisher) { $0.incompleteRoomIDs.isEmpty }
        listener.onEvent(event: .init(eventType: .roomMessage, eventId: "$11", sender: "@sender:test", timestamp: 11, contentJson: edit ? replacement : original,
                                      encryptionInfo: .init(senderId: "@sender:test", senderDeviceId: nil, senderCurve25519Key: nil, sessionId: nil, shieldState: .none, shieldStateStrict: .none)))
        try await resolved.fulfill()
        #expect(service.snapshotPublisher.value.archivedRoomIDs.contains("!a") == edit)
        await service.stop()
    }
    
    private var unsupported: InboxServerFixture.Reply { .init(404, #"{"errcode":"M_UNRECOGNIZED"}"#) }
    
    private var archivedSync: String {
        #"{"next_batch":"A","rooms":{"join":{"!a":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"updated_ts":100,"at_ts":100,"at_order":10}},{"type":"m.marked_unread","content":{"unread":true}}]}}}}}"#
    }
    
    private var temporaryFile: URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    
    private func makeService(_ server: InboxServerFixture, cacheURL: URL? = nil, bootstrapDelay: Duration = .milliseconds(500),
                             decrypt: @escaping BeeperInboxService.Decrypt = { _, _ in nil },
                             now: @escaping () -> ContinuousClock.Instant = { .now }, retry: @escaping () async throws -> Void = { throw CancellationError() }) -> BeeperInboxService {
        let service = BeeperInboxService(transport: server.transport, cacheURL: cacheURL, refreshInterval: .zero, bootstrapDelay: bootstrapDelay, now: now, retryDelay: retry, decrypt: decrypt)
        service.start()
        return service
    }
    
    private func sync(_ service: BeeperInboxService, _ anchor: String, updatedRooms: [String] = ["!a"], present: BeeperInboxService.Present = { _ in }) async {
        service.receivedSDKAnchor(anchor, updatedRooms: updatedRooms)
        await service.sync(anchors: AsyncStream { $0.yield(anchor); $0.finish() }, present: present)
    }
    
    private func query(_ request: URLRequest, _ key: String) -> String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == key }?.value
    }
    
    private var contact: BeeperRoomPresentation {
        .direct(.init(userID: "@contact:test", displayName: "Contact"), joinedIDs: ["@me:test", "@bot:test", "@contact:test"])
    }
    
    private func bridgeSync(_ token: String, bot: String = "join") -> String {
        """
        {"next_batch":"\(token)","rooms":{"join":{"!a":{"state":{"events":[
          {"type":"m.bridge","state_key":"","content":{"bridgebot":"@bot:test","com.beeper.room_type.v2":"dm"}},
          {"type":"m.room.member","state_key":"@me:test","content":{"membership":"join"}},
          {"type":"m.room.member","state_key":"@bot:test","content":{"membership":"\(bot)"}},
          {"type":"m.room.member","state_key":"@contact:test","content":{"membership":"join","displayname":"Contact"}}
        ]}}}}}
        """
    }
    
    private func emptySync(_ token: String) -> String { #"{"next_batch":"\#(token)"}"# }
    
    private func markerContent(_ order: Int) -> String {
        #"{"updated_ts":\#(order),"at_ts":\#(order),"at_order":\#(order)}"#
    }
    
    private func roomSync(_ token: String, marker: String? = nil, events: [String] = [], limited: Bool = false) -> String {
        let account = marker.map { #"{"type":"com.beeper.inbox.done","content":\#($0)}"# } ?? ""
        return """
        {"next_batch":"\(token)","rooms":{"join":{"!a":{"account_data":{"events":[\(account)]},
        "timeline":{"events":[\(events.joined(separator: ","))],"limited":\(limited),"prev_batch":"page"}}}}}
        """
    }
    
    private func activity(_ order: Int, encrypted: Bool = false) -> String {
        let type = encrypted ? "m.room.encrypted" : "m.room.message"
        return #"{"event_id":"$\#(order)","type":"\#(type)","origin_server_ts":\#(order),"content":{"msgtype":"m.text"},"unsigned":{"com.beeper.hs.order":\#(order)}}"#
    }
}

private final class InboxGate {
    let entered = CurrentValueSubject<Bool, Never>(false)
    private let released = CurrentValueSubject<Bool, Never>(false)
    
    func wait() async throws {
        let release = deferFulfillment(released) { $0 }
        entered.send(true)
        try await release.fulfill()
    }
    
    func open() { released.send(true) }
}
