//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct BeeperInboxServiceTests {
    @Test("A lost archive response is confirmed by GET before another attempt can advance the marker")
    func unknownCommit() async throws {
        let server = InboxServerFixture([.init(503), .init(200, #"{"updated_ts":false}"#), .init(200, #"{"updated_ts":9,"at_ts":9}"#)])
        let service = makeService(server)
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        await #expect(throws: BeeperInboxError.unconfirmed) { try await service.perform(.archive, roomID: "!a").get() }
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        try await service.perform(.archive, roomID: "!a").get()
        #expect(server.requests.map(\.httpMethod) == ["PUT", "GET", "GET"])
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(service.snapshotPublisher.value.incompleteRoomIDs.isEmpty)
    }
    
    @Test("Mark unread requests the flag and explicitly restores even when already marked unread")
    func markUnreadInArchive() async throws {
        let server = InboxServerFixture([.init(200, archivedSync), .init(200), .init(200)])
        let service = makeService(server)
        await service.sync(anchors: AsyncStream { $0.yield("sdk"); $0.finish() }) { _ in }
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
        await service.sync(anchors: AsyncStream { $0.yield("sdk"); $0.finish() }) { _ in }
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        await #expect(throws: BeeperInboxError.unreadApplied(restoreError: .permissionDenied)) { try await service.perform(.markUnreadAndRestore, roomID: "!a").get() }
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
    }
    
    @Test("Filtered responses ahead of Rust cannot acknowledge its queued room key and leaving evicts the room")
    func filteredReaderAhead() async {
        let leave = #"{"next_batch":"sidecar-after-next-key","rooms":{"leave":{"!a":{}}}}"#
        let server = InboxServerFixture([.init(200, archivedSync), .init(200, leave)])
        let service = makeService(server)
        var placements: [Set<String>] = []
        #expect(server.requests.isEmpty)
        await service.sync(anchors: AsyncStream {
            $0.yield("sdk-before-key")
            $0.yield("sdk-processed-key")
            $0.finish()
        }) { _ in placements.append(service.snapshotPublisher.value.archivedRoomIDs) }
        #expect(placements == [[], ["!a"]])
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
        let cursors = server.requests.map { request -> String? in
            request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "since" }?.value
        }
        #expect(cursors == [nil, "sdk-before-key"])
        let deletesKey = cursors.contains("sidecar-after-key")
        #expect(!deletesKey)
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
        await service.sync(anchors: AsyncStream { $0.yield("processed-token"); $0.finish() }) { _ in }
        await service.stop()
        #expect(makeService(server, cacheURL: file).snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(makeService(InboxServerFixture([], deviceID: "another"), cacheURL: file).snapshotPublisher.value.archivedRoomIDs.isEmpty)
        let cache = try String(contentsOf: file, encoding: .utf8)
        #expect(cache.contains("processed-token"))
        #expect(!cache.contains("sidecar-after-key"))
    }
    
    @Test("An in-flight room write excludes another intent and stop cancels it before the projection changes")
    func concurrentWrite() async throws {
        let entered = CurrentValueSubject<Bool, Never>(false)
        let (gate, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let send: BeeperInboxTransport.Send = { _ in
            entered.send(true)
            for await _ in gate { break }
            throw CancellationError()
        }
        let transport = BeeperInboxTransport(scope: .init(homeserver: "https://matrix.beeper.com", userID: "@me:test", deviceID: "device"), credentials: { "fixture" }, send: send)
        let service = BeeperInboxService(transport: transport, cacheURL: nil, decrypt: { _, _ in nil }, setUnread: { _ in })
        service.start()
        #expect(!entered.value)
        let pending = deferFulfillment(entered) { $0 }
        let write = Task { await service.perform(.archive, roomID: "!a") }
        try await pending.fulfill()
        await #expect(throws: BeeperInboxError.busy) { try await service.perform(.restore, roomID: "!a").get() }
        await service.stop()
        await #expect(throws: BeeperInboxError.cancelled) { try await write.value.get() }
        #expect(service.snapshotPublisher.value.archivedRoomIDs.isEmpty)
    }
    
    @Test("A later foreground can resolve a previously undecryptable event without rendering a room")
    func lateRoomKey() async throws {
        let encrypted = """
        {"next_batch":"sidecar","rooms":{"join":{"!a":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"updated_ts":5,"at_ts":5,"at_order":5}}]},
        "timeline":{"events":[{"event_id":"$e","type":"m.room.encrypted","origin_server_ts":8,"unsigned":{"com.beeper.hs.order":8},"content":{}}]}}}}}
        """
        let server = InboxServerFixture([.init(200, encrypted), .init(200, encrypted), .init(200, #"{"next_batch":"sidecar"}"#)])
        let lookups = CurrentValueSubject<Int, Never>(0)
        let service = BeeperInboxService(transport: server.transport, cacheURL: nil, retryDelay: { throw CancellationError() }, decrypt: { id, eventID in
            #expect(id == "!a" && eventID == "$e")
            lookups.send(lookups.value + 1)
            return lookups.value == 1 ? nil : true
        }, setUnread: { _ in })
        service.start()
        #expect(lookups.value == 0)
        let first = deferFulfillment(lookups) { $0 == 1 }
        await service.sync(anchors: AsyncStream { $0.yield("sdk1"); $0.finish() }) { _ in }
        try await first.fulfill()
        #expect(service.snapshotPublisher.value.archivedRoomIDs == ["!a"])
        #expect(service.snapshotPublisher.value.incompleteRoomIDs == ["!a"])
        await service.stop()
        service.start()
        let resolved = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs.isEmpty && $0.incompleteRoomIDs.isEmpty }
        await service.sync(anchors: AsyncStream { $0.yield("sdk2"); $0.finish() }) { _ in }
        try await resolved.fulfill()
        #expect(lookups.value == 2)
        #expect(server.requests.count == 3)
        await service.stop()
    }
    
    @Test("A missing covered event found by bounded history can return an ordered archived room")
    func gapRecovery() async throws {
        let limited = #"{"next_batch":"other","rooms":{"join":{"!a":{"timeline":{"limited":true,"prev_batch":"older","events":[]},"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"at_order":9,"updated_ts":20,"at_ts":20}}]}}}}}"#
        let page = #"{"chunk":[{"event_id":"$missed","origin_server_ts":18,"type":"m.room.message","content":{"msgtype":"m.text"},"unsigned":{"com.beeper.hs.order":10}}]}"#
        let server = InboxServerFixture([.init(200, limited), .init(200, page)])
        let service = makeService(server)
        #expect(server.requests.isEmpty)
        let archived = deferFulfillment(service.snapshotPublisher) { $0.archivedRoomIDs == ["!a"] }
        await service.sync(anchors: AsyncStream { $0.yield("sdk"); $0.finish() }) { _ in }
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
    
    private var archivedSync: String {
        #"{"next_batch":"sidecar-after-key","rooms":{"join":{"!a":{"account_data":{"events":[{"type":"com.beeper.inbox.done","content":{"updated_ts":100,"at_ts":100,"at_order":10}},{"type":"m.marked_unread","content":{"unread":true}}]}}}}}"#
    }
    
    private func makeService(_ server: InboxServerFixture, cacheURL: URL? = nil) -> BeeperInboxService {
        let service = BeeperInboxService(transport: server.transport, cacheURL: cacheURL, retryDelay: { throw CancellationError() }, decrypt: { _, _ in nil }, setUnread: { _ in throw BeeperInboxError.unavailable })
        service.start()
        return service
    }
}
