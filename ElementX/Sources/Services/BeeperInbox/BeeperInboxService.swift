//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import MatrixRustSDK

protocol BeeperInboxServiceProtocol {
    var snapshotPublisher: CurrentValuePublisher<BeeperInboxSnapshot, Never> { get }
    func perform(_ action: BeeperInboxAction, roomID: String) async -> Result<Void, BeeperInboxError>
}

final class BeeperInboxService: BeeperInboxServiceProtocol {
    typealias Decrypt = (String, String) async -> Bool?
    typealias SetUnread = (String) async throws -> Void
    
    private struct Cache: Codable {
        let version: Int
        let scope: BeeperInboxTransport.Scope
        var projection: BeeperInboxProjection
        var outstanding: [String: ArchiveAttempt]
    }
    
    private struct Unread: Decodable { let unread: Bool }
    
    private struct ArchiveAttempt: Codable {
        let prior: BeeperArchiveMarker?
    }
    
    private let transport: BeeperInboxTransport
    private let cacheURL: URL?
    private let decrypt: Decrypt
    private let retryDelay: () async throws -> Void
    private let setUnread: SetUnread
    private var cache: Cache
    private var active = false
    private var writes: [String: Task<Result<Void, BeeperInboxError>, Never>] = [:]
    private var reconciliation: Task<Void, Never>?
    private var budget = BeeperInboxBudget()
    private var revision = 0
    private var roomRevisions: [String: Int] = [:]
    private let subject: CurrentValueSubject<BeeperInboxSnapshot, Never>
    var snapshotPublisher: CurrentValuePublisher<BeeperInboxSnapshot, Never> { subject.asCurrentValuePublisher() }
    
    init(transport: BeeperInboxTransport, cacheURL: URL?, retryDelay: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(10)) }, decrypt: @escaping Decrypt, setUnread: @escaping SetUnread) {
        self.transport = transport
        self.cacheURL = cacheURL
        self.retryDelay = retryDelay
        self.decrypt = decrypt
        self.setUnread = setUnread
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let stored = try? JSONDecoder().decode(Cache.self, from: data),
           stored.version == 1, stored.scope == transport.scope {
            cache = stored
        } else {
            cache = Cache(version: 1, scope: transport.scope, projection: .init(), outstanding: [:])
        }
        var snapshot = cache.projection.snapshot
        snapshot.incompleteRoomIDs.formUnion(cache.outstanding.keys)
        subject = .init(snapshot)
    }
    
    convenience init(client: ClientProtocol, cacheURL: URL?) throws {
        let scope = try BeeperInboxTransport.Scope(homeserver: client.homeserver(), userID: client.userId(), deviceID: client.deviceId())
        self.init(transport: .init(client: client, scope: scope), cacheURL: cacheURL, decrypt: { roomID, eventID in
            guard let room = try? client.getRoom(roomId: roomID), let event = try? await room.loadOrFetchEvent(eventId: eventID),
                  event.eventId() == eventID, let content = try? event.content() else { return nil }
            guard case .messageLike(let message) = content else { return false }
            switch message {
            case .roomEncrypted: return nil
            case .reactionContent, .sticker: return true
            case .roomMessage(let type, _):
                switch type {
                case .text, .emote, .image, .video, .audio, .file, .location, .gallery: return true
                default: return false
                }
            default: return false
            }
        }, setUnread: { id in
            guard let room = try client.getRoom(roomId: id) else { throw BeeperInboxError.unavailable }
            try await room.setUnreadFlag(newValue: true)
        })
    }
    
    func start() {
        active = true
        budget = BeeperInboxBudget()
    }
    
    func stop() async {
        active = false
        let pending = Array(writes.values)
        let worker = reconciliation
        worker?.cancel()
        for task in pending { task.cancel() }
        for task in pending { _ = await task.value }
        await worker?.value
    }
    
    func perform(_ action: BeeperInboxAction, roomID: String) async -> Result<Void, BeeperInboxError> {
        guard active, !Task.isCancelled else { return .failure(.cancelled) }
        guard writes[roomID] == nil else { return .failure(.busy) }
        let task = Task { () -> Result<Void, BeeperInboxError> in
            defer { writes[roomID] = nil }
            do {
                try await handle(action, id: roomID)
                return .success(())
            } catch {
                return .failure(Self.failure(error))
            }
        }
        writes[roomID] = task
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
    
    func sync(anchors: AsyncStream<String>, present: ([String: BeeperRoomPresentation]) -> Void) async {
        var metadata = BeeperRoomMetadata()
        var bootstrap = true
        var coverage = BeeperSyncCoverage(since: cache.projection.checkpoint)
        for await anchor in anchors {
            repeat {
                guard active, !Task.isCancelled else { return }
                let since = bootstrap ? nil : coverage.since
                let started = revision
                do {
                    var query = [URLQueryItem(name: "filter", value: BeeperRoomMetadata.syncFilter),
                                 URLQueryItem(name: "timeout", value: "0"), URLQueryItem(name: "set_presence", value: "offline")]
                    if let since { query.append(.init(name: "since", value: since)) }
                    let data = try await transport.request(.sync, query: query)
                    let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: data)
                    try Task.checkCancellation()
                    present(metadata.apply(response, ownUserID: transport.scope.userID))
                    if bootstrap {
                        bootstrap = false
                        // Rebuild bridge state from a snapshot, then replay the persisted inbox checkpoint.
                        if coverage.since != nil { continue }
                    }
                    accept(response, incremental: since != nil, started: started)
                    coverage.didCover(anchor)
                    cache.projection.checkpoint = coverage.since
                    publish()
                    scheduleReconciliation()
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    do { try await retryDelay() } catch { return }
                }
            } while !Task.isCancelled
        }
    }
    
    private func accept(_ response: BeeperRoomMetadata.Response, incremental: Bool, started: Int) {
        for id in (response.rooms?.leave ?? [:]).keys {
            writes[id]?.cancel()
            cache.projection.rooms.removeValue(forKey: id)
            cache.outstanding.removeValue(forKey: id)
            roomRevisions.removeValue(forKey: id)
        }
        for (id, joined) in response.rooms?.join ?? [:] {
            let raced = (roomRevisions[id] ?? 0) > started
            let oldMarker = cache.projection.rooms[id]?.marker
            cache.projection.rooms[id, default: .init()].apply(joined, incremental: incremental && !raced, includeAccountData: !raced)
            if cache.projection.rooms[id]?.marker != oldMarker { recordChange(id) }
            if !raced, let pending = cache.outstanding[id], let marker = cache.projection.rooms[id]?.marker, marker != pending.prior {
                cache.outstanding[id] = nil
            }
        }
    }
    
    private func handle(_ action: BeeperInboxAction, id: String) async throws {
        try Task.checkCancellation()
        switch action {
        case .archive: try await archive(id)
        case .markUnreadAndRestore: try await markUnreadAndRestore(id)
        case .restore: try await restore(id)
        }
    }
    
    private func archive(_ id: String) async throws {
        if let pending = cache.outstanding[id] {
            let current = try await readMarker(id)
            if case .set(let marker) = current, marker != pending.prior { return }
        }
        if cache.projection.rooms[id]?.archived == true { return }
        let baseline = cache.projection.rooms[id]?.marker
        let order = cache.projection.rooms[id]?.coveredOrder
        cache.outstanding[id] = .init(prior: baseline)
        publish()
        do {
            if let marker = try await transport.archive(id, order: order) {
                confirmed(.set(marker), id: id)
                return
            }
        } catch {
            let failure = Self.failure(error)
            switch failure {
            case .unconfirmed: break
            case .cancelled: throw failure
            default:
                cache.outstanding[id] = nil
                publish()
                throw failure
            }
        }
        let update = try await readMarker(id)
        guard case .set(let marker) = update, marker != baseline else {
            cache.outstanding[id] = .init(prior: baseline)
            publish()
            throw BeeperInboxError.unconfirmed
        }
    }
    
    private func markUnreadAndRestore(_ id: String) async throws {
        do {
            _ = try await transport.request(.inbox(id), body: ["marked_unread": true])
        } catch BeeperInboxError.unsupported {
            try await setUnread(id)
        } catch {
            guard Self.failure(error) == .unconfirmed else { throw error }
            let data = try await transport.request(.unread(id))
            guard try JSONDecoder().decode(Unread.self, from: data).unread else { throw BeeperInboxError.unconfirmed }
        }
        do {
            try await restore(id)
        } catch {
            throw BeeperInboxError.unreadApplied(restoreError: Self.failure(error))
        }
    }
    
    private func restore(_ id: String) async throws {
        do {
            _ = try await transport.request(.marker(id), body: [:])
            confirmed(.clear, id: id)
        } catch {
            guard Self.failure(error) == .unconfirmed else { throw error }
            guard try await readMarker(id) == .clear else { throw BeeperInboxError.unconfirmed }
        }
    }
    
    private func readMarker(_ id: String) async throws -> BeeperMarkerUpdate {
        let before = roomRevisions[id]
        let update = try await transport.marker(id)
        try Task.checkCancellation()
        if roomRevisions[id] != before {
            let latest = cache.projection.rooms[id]?.marker.map(BeeperMarkerUpdate.set) ?? .clear
            guard latest == update else { throw BeeperInboxError.unconfirmed }
        }
        confirmed(update, id: id)
        return update
    }
    
    private func confirmed(_ update: BeeperMarkerUpdate, id: String) {
        recordChange(id)
        cache.projection.rooms[id, default: .init()].apply(update)
        cache.outstanding[id] = nil
        publish()
    }
    
    private func recordChange(_ id: String) {
        revision += 1
        roomRevisions[id] = revision
    }
    
    private func publish() {
        var snapshot = cache.projection.snapshot
        snapshot.incompleteRoomIDs.formUnion(cache.outstanding.keys)
        if subject.value != snapshot { subject.send(snapshot) }
        guard let cacheURL else { return }
        do {
            try JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        } catch {
            MXLog.error("Unable to save Beeper inbox checkpoint")
        }
    }
    
    private static func failure(_ error: Error) -> BeeperInboxError {
        if let typed = error as? BeeperInboxError { return typed }
        if Task.isCancelled || error is CancellationError { return .cancelled }
        return .unconfirmed
    }
}

private extension BeeperInboxService {
    struct Page: Decodable {
        let chunk: [LossyRecord<BeeperInboxEvent>]
        let end: String?
    }
    
    func scheduleReconciliation() {
        guard active, budget.remaining > 0, reconciliation == nil else { return }
        reconciliation = Task {
            defer { reconciliation = nil }
            // Use one worker so history/decryption cannot compete with a burst of their own requests.
            let roomIDs = cache.projection.rooms.keys.sorted()
            let start = roomIDs.firstIndex { $0 > (cache.projection.lastReconciledRoom ?? "") } ?? roomIDs.endIndex
            for id in roomIDs[start...] + roomIDs[..<start] {
                while active, !Task.isCancelled, budget.remaining > 0, let room = cache.projection.rooms[id],
                      room.archived, let marker = room.marker {
                    if let candidate = room.candidates.first(where: {
                        budget.claim(.init(roomID: id, marker: marker, token: $0.activity.id, history: false))
                    }) {
                        cache.projection.lastReconciledRoom = id
                        let qualifies = await decrypt(id, candidate.activity.id)
                        guard !Task.isCancelled, cache.projection.rooms[id]?.marker == marker,
                              cache.projection.rooms[id]?.candidates.contains(candidate) == true else { break }
                        if let qualifies {
                            cache.projection.rooms[id]?.candidates.removeAll { $0.activity.id == candidate.activity.id }
                            if qualifies { cache.projection.rooms[id]?.observe(candidate, decrypted: true) }
                            publish()
                        }
                    } else if let gap = room.gap, budget.claim(.init(roomID: id, marker: marker, token: gap.from, history: true)) {
                        cache.projection.lastReconciledRoom = id
                        await recover(gap, id: id, marker: marker)
                    } else {
                        break
                    }
                }
            }
        }
    }
    
    func recover(_ gap: BeeperInboxProjection.Gap, id: String, marker: BeeperArchiveMarker) async {
        do {
            let query = [URLQueryItem(name: "from", value: gap.from), URLQueryItem(name: "dir", value: "b"), URLQueryItem(name: "limit", value: "50")]
            let page = try await JSONDecoder().decode(Page.self, from: transport.request(.history(id), query: query))
            guard !Task.isCancelled, var room = cache.projection.rooms[id], room.marker == marker, room.gap == gap else { return }
            var reachedBoundary = false
            for record in page.chunk.prefix(50) {
                guard case .activity(let activity) = record.value else { continue }
                if activity.id == gap.stopAt { reachedBoundary = true; break }
                room.observe(.init(activity: activity, provenance: .history, liveAfter: nil))
            }
            if reachedBoundary || page.end == nil {
                room.gap = nil
            } else if let end = page.end, end != gap.from {
                room.gap = .init(from: end, stopAt: gap.stopAt)
            }
            cache.projection.rooms[id] = room
            publish()
        } catch {
            // Keep the token for the next foreground pass.
        }
    }
}
