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
    typealias Present = @MainActor ([String: BeeperRoomPresentation]) -> Void
    typealias Decrypt = (String, String) async -> Bool?
    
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
    private var messageClient: ClientProtocol?
    private var listeners: [String: [TaskHandle]] = [:]
    private var proofs: [BeeperInboxMessageProof] = []
    private let retryDelay: () async throws -> Void
    private let refreshInterval: Duration
    private let bootstrapDelay: Duration
    private var nextRefresh: ContinuousClock.Instant?
    private var metadata = BeeperRoomMetadata()
    private var publishedMetadata: [String: BeeperRoomPresentation] = [:]
    private var needsBootstrap = true
    private var pendingRosters = Set<String>()
    private var latestAnchor: String?
    private var coveredAnchor: String?
    private var sdkGeneration = 0
    private var session = 0
    private var changedRooms: [String: Int] = [:]
    private var rejectedCursor: String?
    private var needsAnotherPass = false
    private var reconcilingSelection = false
    private var selectionBudget = BeeperInboxBudget()
    private var cache: Cache
    private var active = false
    private var writes: [String: Task<Result<Void, BeeperInboxError>, Never>] = [:]
    private var reconciliation: Task<Void, Never>?
    private var budget = BeeperInboxBudget()
    private var nextBudget = ContinuousClock.now
    private let now: () -> ContinuousClock.Instant
    private var keyGenerations: [String: Int] = [:]
    private var keyOnlyGeneration = 0
    private var revision = 0
    private var roomRevisions: [String: Int] = [:]
    private var racedMarkerReads: Set<String> = []
    private let subject: CurrentValueSubject<BeeperInboxSnapshot, Never>
    var snapshotPublisher: CurrentValuePublisher<BeeperInboxSnapshot, Never> { subject.asCurrentValuePublisher() }
    
    private var isCurrent: Bool { active && coveredAnchor != nil && coveredAnchor == latestAnchor }
    
    init(transport: BeeperInboxTransport, cacheURL: URL?, refreshInterval: Duration = .seconds(10), bootstrapDelay: Duration = .milliseconds(500),
         now: @escaping () -> ContinuousClock.Instant = { .now }, retryDelay: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(10)) }, decrypt: @escaping Decrypt) {
        self.transport = transport
        self.cacheURL = cacheURL
        self.refreshInterval = refreshInterval
        self.bootstrapDelay = bootstrapDelay
        self.now = now
        self.retryDelay = retryDelay
        self.decrypt = decrypt
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let stored = try? JSONDecoder().decode(Cache.self, from: data),
           [1, 2].contains(stored.version), stored.scope == transport.scope {
            cache = stored
            if stored.version == 1 {
                // Earlier projections promoted unproved SDK cursors and recorded dropped encrypted IDs as seen.
                var projection = stored.projection
                projection.checkpoint = nil
                for id in projection.rooms.keys { projection.rooms[id]?.resetHistory() }
                cache = Cache(version: 2, scope: transport.scope, projection: projection, outstanding: stored.outstanding)
            }
        } else {
            cache = Cache(version: 2, scope: transport.scope, projection: .init(), outstanding: [:])
        }
        var snapshot = cache.projection.snapshot
        snapshot.isCatchingUp = true
        snapshot.incompleteRoomIDs.formUnion(cache.outstanding.keys)
        subject = .init(snapshot)
    }
    
    convenience init(client: ClientProtocol, cacheURL: URL?) throws {
        let scope = try BeeperInboxTransport.Scope(homeserver: client.homeserver(), userID: client.userId(), deviceID: client.deviceId())
        self.init(transport: .init(client: client, scope: scope), cacheURL: cacheURL) { roomID, eventID in
            guard let room = try? client.getRoom(roomId: roomID), let event = try? await room.loadOrFetchEvent(eventId: eventID),
                  event.eventId() == eventID, let content = try? event.content() else { return nil }
            guard case .messageLike(let message) = content else { return false }
            return BeeperInboxMessageProof.classify(message, threadRoot: event.threadRootEventId())
        }
        messageClient = client
    }
    
    func start() {
        guard !active else { return }
        active = true
        metadata = BeeperRoomMetadata()
        publishedMetadata.removeAll()
        pendingRosters.removeAll()
        needsBootstrap = true
        nextRefresh = nil
        latestAnchor = nil
        coveredAnchor = nil
        session += 1
        changedRooms.removeAll()
        renewBudget()
        updateListeners()
        publishSnapshot()
    }
    
    private func renewBudget() {
        budget = BeeperInboxBudget()
        nextBudget = now().advanced(by: .seconds(60))
        keyGenerations.removeAll()
        keyOnlyGeneration = sdkGeneration
    }
    
    func receivedSDKAnchor(_ anchor: String, updatedRooms: [String]) {
        guard active else { return }
        if latestAnchor != anchor { sdkGeneration += 1 }
        latestAnchor = anchor
        if now() >= nextBudget { renewBudget() }
        if updatedRooms.isEmpty { keyOnlyGeneration = sdkGeneration }
        for id in updatedRooms {
            changedRooms[id] = sdkGeneration
            keyGenerations[id] = sdkGeneration
        }
        publishSnapshot()
        if coveredAnchor != nil { scheduleReconciliation() }
    }
    
    func waitForReconciliation() async {
        await reconciliation?.value
    }
    
    func stop() async {
        active = false
        updateListeners()
        proofs.removeAll()
        coveredAnchor = nil
        publishSnapshot()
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
            defer { writes[roomID] = nil; publishSnapshot() }
            do {
                try await handle(action, id: roomID)
                return .success(())
            } catch {
                return .failure(Self.failure(error))
            }
        }
        writes[roomID] = task
        publishSnapshot()
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
    
    func sync(anchors: AsyncStream<String>, present: Present) async {
        let currentSession = session
        // The SDK may not have produced a position yet. Never use the presentation token for archive coverage.
        while active, session == currentSession, !Task.isCancelled, latestAnchor == nil, needsBootstrap {
            do {
                try await bootstrapMetadata(present: present)
            } catch {
                guard active, session == currentSession, !Task.isCancelled, latestAnchor == nil else { break }
                do { try await retryDelay() } catch { return }
            }
        }
        for await anchor in anchors {
            guard session == currentSession, active, !Task.isCancelled else { return }
            guard latestAnchor == anchor, coveredAnchor != anchor || needsBootstrap else { continue }
            await synchronize(anchor, present: present)
        }
    }
    
    private func synchronize(_ anchor: String, present: Present) async {
        let currentSession = session
        let generation = sdkGeneration
        var retryUnchanged = true
        while active, session == currentSession, !Task.isCancelled, latestAnchor == anchor {
            do {
                let since = rejectedCursor == nil ? cache.projection.checkpoint : nil
                if needsBootstrap, since != nil { try await bootstrapMetadata(present: present) }
                let started = revision
                let readGeneration = sdkGeneration
                let batch = try await fetchArchive(since: since, present: present)
                // The delayed state request may have been unwinding since the archive response was checked.
                try validateSession(currentSession)
                let coverage = BeeperSyncCoverage(since: since, sdkAnchor: anchor, response: batch.response.nextBatch)
                // Initial reads can complete partial bridge state even while the archive barrier is unavailable.
                if since == nil || coverage == .covered {
                    applyMetadata(batch, snapshot: since == nil && (coverage == .covered || rejectedCursor != nil),
                                  generation: readGeneration, present: present)
                }
                if let rejectedCursor {
                    replaceInvalidCursor(with: batch, coverage: coverage, started: started)
                    if coverage != .covered, rejectedCursor == anchor { return }
                }
                if coverage == .retry, retryUnchanged {
                    retryUnchanged = false
                    try await retryDelay()
                    continue
                }
                try await project(batch, coverage: coverage, anchor: anchor, since: since, started: started, generation: readGeneration, present: present)
                try await finishSync(at: anchor, generation: generation, session: currentSession)
                return
            } catch BeeperInboxTransport.SyncError.rejectedCursor(let token) {
                rejectedCursor = token
            } catch {
                guard active, !Task.isCancelled, session == currentSession else { return }
                do { try await retryDelay() } catch { return }
            }
        }
    }
    
    private func bootstrapMetadata(present: Present) async throws {
        let currentSession = session
        // One immediate retry covers a racing initial sync. Continuous activity must not starve Archive.
        for _ in 0..<2 {
            guard active, session == currentSession, needsBootstrap, !Task.isCancelled else { return }
            let generation = sdkGeneration
            let initial = try await fetch(since: nil, filter: BeeperInboxBatch.presentationFilter)
            guard needsBootstrap else { return }
            applyMetadata(initial, snapshot: true, generation: generation, present: present)
        }
    }
    
    private func fetchArchive(since: String?, present: Present) async throws -> BeeperInboxBatch {
        guard needsBootstrap, since == nil else { return try await fetch(since: since) }
        let currentSession = session
        do {
            // Allow a fast archive response to supply identities without issuing another request.
            async let _: Void = delayedBootstrap(session: currentSession, present: present)
            return try await fetch(since: nil)
        } catch {
            if needsBootstrap, active, currentSession == session, !Task.isCancelled {
                try? await bootstrapMetadata(present: present)
            }
            throw error
        }
    }
    
    private func delayedBootstrap(session: Int, present: Present) async {
        do {
            try await Task.sleep(for: bootstrapDelay)
            while active, self.session == session, needsBootstrap, !Task.isCancelled {
                do {
                    try await bootstrapMetadata(present: present)
                } catch is CancellationError {
                    return
                } catch {
                    // A transient state failure must not make identity wait for the archive response.
                }
                guard active, self.session == session, needsBootstrap, !Task.isCancelled else { return }
                try await retryDelay()
            }
        } catch { }
    }
    
    private func applyMetadata(_ batch: BeeperInboxBatch, snapshot: Bool, generation: Int, present: Present) {
        if snapshot { metadata.retainJoinedRooms(batch.joinedRoomIDs) }
        var presentations = metadata.apply(batch.response, ownUserID: transport.scope.userID)
        // SDK callbacks also report messages and receipts. Only a new, overtaken identity needs another snapshot.
        let stale = Set(changedRooms.compactMap { id, updated -> String? in
            guard updated > generation, case .direct(let peer) = presentations[id]?.kind,
                  publishedMetadata[id]?.kind != .direct(peer) else { return nil }
            return id
        })
        // An empty room entry in a filtered barrier is not evidence of current membership.
        pendingRosters = pendingRosters.filter { id in
            if (changedRooms[id] ?? 0) > generation { return true }
            if batch.response.rooms?.leave?[id] != nil || (snapshot && !batch.joinedRoomIDs.contains(id)) { return false }
            guard snapshot, let room = batch.response.rooms?.join?[id] else { return true }
            return room.state?.events.contains { $0.type == "m.room.member" && $0.stateKey == transport.scope.userID && $0.content.membership == "join" } != true
        }
        pendingRosters.formUnion(stale)
        metadata.discardRooms(pendingRosters)
        for id in pendingRosters { presentations[id] = nil }
        needsBootstrap = !pendingRosters.isEmpty
        publishedMetadata = presentations
        present(presentations)
    }
    
    private func finishSync(at anchor: String, generation: Int, session: Int) async throws {
        for id in racedMarkerReads {
            _ = try await readMarker(id)
            racedMarkerReads.remove(id)
        }
        try validateSession(session)
        for proof in proofs { apply(proof) }
        cache.projection.checkpoint = anchor
        coveredAnchor = anchor
        rejectedCursor = nil
        changedRooms = changedRooms.filter { $0.value > generation }
        publish()
        scheduleReconciliation()
    }
    
    private func replaceInvalidCursor(with batch: BeeperInboxBatch, coverage: BeeperSyncCoverage, started: Int) {
        for id in cache.projection.rooms.keys { cache.projection.rooms[id]?.resetHistory() }
        guard coverage != .covered else { return }
        accept(batch, since: nil, snapshot: true, started: started, potentiallyAhead: true)
        cache.projection.checkpoint = nil
        coveredAnchor = nil
        publish()
    }
    
    private func project(_ batch: BeeperInboxBatch, coverage: BeeperSyncCoverage, anchor: String, since: String?, started: Int,
                         generation: Int, present: Present) async throws {
        if coverage == .covered {
            accept(batch, since: since, snapshot: since == nil, started: started)
            return
        }
        
        // A Synapse catch-up timeout cannot contain the full-state push rules witness, even for an empty account.
        let changed = coveredAnchor == nil ? nil : Set(changedRooms.keys)
        let filter = try BeeperInboxBatch.refreshFilter(changedRooms: changed)
        let barrier = try await fetch(since: anchor, refreshFilter: filter)
        guard barrier.response.accountData?.events.contains(where: { $0.type == "m.push_rules" }) == true else {
            throw BeeperInboxError.incomplete
        }
        for (id, joined) in batch.response.rooms?.join ?? [:] where barrier.joinedRoomIDs.contains(id) {
            // An unmatched response supplies activity evidence, but its membership and marker may be behind the barrier.
            let authoritative = barrier.response.rooms?.join?[id]?.accountData?.events
            let marker = authoritative?.last { $0.type == "com.beeper.inbox.done" }
            let unchanged: Bool = if case .marker(.set(let value)) = marker?.inbox { value == cache.projection.rooms[id]?.marker } else { false }
            let hasMarker = joined.accountData?.events.contains { $0.type == "com.beeper.inbox.done" } == true
            let continuous = since != nil && unchanged && !hasMarker && (roomRevisions[id] ?? 0) <= started
            cache.projection.rooms[id, default: .init()].apply(joined, incremental: continuous, includeAccountData: continuous, potentiallyAhead: true,
                                                               from: since, through: batch.response.nextBatch)
        }
        accept(barrier, since: anchor, snapshot: true, started: started, timelineRooms: changed)
        for id in barrier.joinedRoomIDs where changed?.contains(id) != false {
            // Full-state timelines start at the supplied SDK position. Preserve the missing interval separately.
            cache.projection.rooms[id]?.enqueue(.init(from: anchor, to: since))
        }
        // A sparse barrier can still depend on the earlier delta. Validate the combined result against the older read.
        if since != nil { _ = metadata.apply(batch.response, ownUserID: transport.scope.userID) }
        applyMetadata(barrier, snapshot: true, generation: generation, present: present)
    }
    
    private func fetch(since: String?, filter: String = BeeperRoomMetadata.syncFilter, refreshFilter: String? = nil) async throws -> BeeperInboxBatch {
        let currentSession = session
        var query = [URLQueryItem(name: "filter", value: refreshFilter ?? filter), .init(name: "timeout", value: "0"), .init(name: "set_presence", value: "offline")]
        if let since { query.append(.init(name: "since", value: since)) }
        if refreshFilter != nil {
            let clock = ContinuousClock()
            if let nextRefresh, nextRefresh > clock.now { try await clock.sleep(until: nextRefresh) }
            guard active, session == currentSession else { throw CancellationError() }
            nextRefresh = clock.now.advanced(by: refreshInterval)
            query.append(.init(name: "full_state", value: "true"))
        }
        let data = try await transport.request(.sync, query: query)
        try validateSession(currentSession)
        return try JSONDecoder().decode(BeeperInboxBatch.self, from: data)
    }
    
    private func validateSession(_ expected: Int) throws {
        try Task.checkCancellation()
        guard active, session == expected else { throw CancellationError() }
    }
    
    private func accept(_ batch: BeeperInboxBatch, since: String?, snapshot: Bool, started: Int, timelineRooms: Set<String>? = nil, potentiallyAhead: Bool = false) {
        let response = batch.response
        let joined = response.rooms?.join ?? [:]
        var removed = Set((response.rooms?.leave ?? [:]).keys)
        if snapshot { removed.formUnion(cache.projection.rooms.keys.filter { !batch.joinedRoomIDs.contains($0) }) }
        // The serialized sync reader owns membership independently of marker writes.
        for id in removed {
            writes[id]?.cancel()
            cache.projection.rooms.removeValue(forKey: id)
            racedMarkerReads.remove(id)
            keyGenerations[id] = nil
            proofs.removeAll { $0.roomID == id }
            // A clock intent may still need readback after a leave and rejoin.
            recordChange(id)
        }
        for (id, update) in joined {
            let raced = (roomRevisions[id] ?? 0) > started
            let account = update.accountData
            let markerEvent = account?.events.last { $0.type == "com.beeper.inbox.done" }
            let replaceMissing = snapshot && account?.hasMalformedEvents == false && markerEvent == nil
            if raced, markerEvent?.inbox != nil || replaceMissing { racedMarkerReads.insert(id) }
            if !raced, replaceMissing { cache.projection.rooms[id, default: .init()].apply(.clear) }
            cache.projection.rooms[id, default: .init()].apply(update, incremental: !snapshot && !raced, includeAccountData: !raced,
                                                               includeTimeline: timelineRooms?.contains(id) != false, potentiallyAhead: potentiallyAhead,
                                                               from: since, through: response.nextBatch)
            if !raced, markerEvent?.inbox != nil || replaceMissing {
                recordChange(id)
                if let pending = cache.outstanding[id], let marker = cache.projection.rooms[id]?.marker, pending.prior != marker {
                    cache.outstanding[id] = nil
                }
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
        // Read before every clock write, including the first intent after lost or unreadable storage.
        let priorAttempt = cache.outstanding[id]
        guard priorAttempt != nil || hasFreshActivity(in: id) else { throw BeeperInboxError.busy }
        let current = try await readMarker(id)
        if case .set(let marker) = current, let priorAttempt, marker != priorAttempt.prior {
            cache.outstanding[id] = nil
            publish()
            return
        }
        guard hasFreshActivity(in: id) else { throw BeeperInboxError.busy }
        if cache.projection.rooms[id]?.archived == true { return }
        let baseline = cache.projection.rooms[id]?.marker
        cache.outstanding[id] = .init(prior: baseline)
        do { try persist() } catch {
            cache.outstanding[id] = priorAttempt
            throw BeeperInboxError.unavailable
        }
        publishSnapshot()
        let before = roomRevisions[id]
        var generated: BeeperArchiveMarker?
        do {
            generated = try await writeArchive(id, before: before)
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
        if let generated {
            try await confirmWrite(.set(generated), id: id, before: before)
            return
        }
        let update = try await readMarker(id, preservingObservation: roomRevisions[id] != before)
        guard case .set(let marker) = update, marker != baseline else { throw BeeperInboxError.unconfirmed }
        cache.outstanding[id] = nil
        publish()
    }
    
    private func hasFreshActivity(in id: String) -> Bool {
        active && coveredAnchor != nil && rejectedCursor == nil && (isCurrent || changedRooms[id] == nil)
    }
    
    private func writeArchive(_ id: String, before: Int?) async throws -> BeeperArchiveMarker? {
        guard hasFreshActivity(in: id) else { throw BeeperInboxError.busy }
        do {
            try await transport.archive(id, order: cache.projection.rooms[id]?.coveredOrder)
            return nil
        } catch BeeperInboxError.unsupported {
            try await reconcileSelection(id)
            guard hasFreshActivity(in: id), before == roomRevisions[id] else { throw BeeperInboxError.busy }
            guard let order = cache.projection.rooms[id]?.coveredOrder else { throw BeeperInboxError.incomplete }
            return try await transport.archiveWithAccountData(id, order: order)
        }
    }
    
    private func markUnreadAndRestore(_ id: String) async throws {
        do {
            _ = try await transport.request(.inbox(id), body: ["marked_unread": true])
        } catch BeeperInboxError.unsupported {
            do {
                _ = try await transport.request(.unread(id), body: ["unread": true])
            } catch {
                try await verifyUnread(after: error, id: id)
            }
        } catch {
            try await verifyUnread(after: error, id: id)
        }
        do {
            try await restore(id)
        } catch {
            throw BeeperInboxError.unreadApplied(restoreError: Self.failure(error))
        }
    }
    
    private func verifyUnread(after error: Error, id: String) async throws {
        guard Self.failure(error) == .unconfirmed else { throw error }
        let data = try await transport.request(.unread(id))
        guard try JSONDecoder().decode(Unread.self, from: data).unread else { throw BeeperInboxError.unconfirmed }
    }
    
    private func restore(_ id: String) async throws {
        let before = roomRevisions[id]
        do {
            _ = try await transport.request(.marker(id), body: [:])
        } catch {
            guard Self.failure(error) == .unconfirmed else { throw error }
            guard try await readMarker(id, preservingObservation: roomRevisions[id] != before) == .clear else { throw BeeperInboxError.unconfirmed }
            cache.outstanding[id] = nil
            publish()
            return
        }
        try await confirmWrite(.clear, id: id, before: before)
    }
    
    private func confirmWrite(_ expected: BeeperMarkerUpdate, id: String, before: Int?) async throws {
        try Task.checkCancellation()
        let actual: BeeperMarkerUpdate
        if before == roomRevisions[id] {
            confirmed(expected, id: id)
            actual = expected
        } else {
            actual = try await readMarker(id, preservingObservation: true)
        }
        cache.outstanding[id] = nil
        publish()
        guard actual == expected else { throw BeeperInboxError.unconfirmed }
    }
    
    private func readMarker(_ id: String, preservingObservation: Bool = false) async throws -> BeeperMarkerUpdate {
        let before = roomRevisions[id]
        let currentSession = session
        let update = try await transport.marker(id)
        try Task.checkCancellation()
        guard active, session == currentSession else { throw CancellationError() }
        if preservingObservation || roomRevisions[id] != before {
            let latest = cache.projection.rooms[id]?.marker.map(BeeperMarkerUpdate.set) ?? .clear
            guard latest == update else { throw BeeperInboxError.unconfirmed }
        }
        if (cache.projection.rooms[id]?.marker.map(BeeperMarkerUpdate.set) ?? .clear) != update {
            confirmed(update, id: id)
        }
        return update
    }
    
    private func confirmed(_ update: BeeperMarkerUpdate, id: String) {
        recordChange(id)
        cache.projection.rooms[id, default: .init()].apply(update)
        publish()
    }
    
    private func recordChange(_ id: String) {
        revision += 1
        roomRevisions[id] = revision
    }
    
    private func publishSnapshot() {
        var snapshot = cache.projection.snapshot
        snapshot.isCatchingUp = !isCurrent
        snapshot.incompleteRoomIDs.formUnion(cache.outstanding.keys)
        snapshot.busyRoomIDs = Set(writes.keys)
        if subject.value != snapshot { subject.send(snapshot) }
    }
    
    func receive(_ proof: BeeperInboxMessageProof) {
        guard active else { return }
        proofs.append(proof)
        if proofs.count > 256 { proofs.removeFirst() }
        if apply(proof) { publish() }
    }
    
    @discardableResult
    private func apply(_ proof: BeeperInboxMessageProof) -> Bool {
        guard let candidate = cache.projection.rooms[proof.roomID]?.candidates.first(where: { $0.activity.id == proof.eventID }) else { return false }
        cache.projection.rooms[proof.roomID]?.resolve(candidate, qualifies: proof.qualifies)
        return true
    }
    
    private func updateListeners() {
        guard let messageClient else { return }
        let wanted: Set<String> = active ? Set(cache.projection.rooms.compactMap { $0.value.archived ? $0.key : nil }.sorted().prefix(128)) : []
        for id in listeners.keys where !wanted.contains(id) {
            listeners.removeValue(forKey: id)?.forEach { $0.cancel() }
        }
        for id in wanted where listeners[id] == nil {
            guard let room = try? messageClient.getRoom(roomId: id) else { continue }
            let listener = BeeperInboxMessageListener(roomID: id) { [weak self, session] proof in
                guard let self, self.session == session, listeners[id] != nil else { return }
                receive(proof)
            }
            listeners[id] = [MessageLikeEventType.roomMessage, .sticker].map { room.subscribeToMessageLikeEvents(eventType: $0, listener: listener) }
        }
    }
    
    private func classify(_ id: String, _ eventID: String) async -> Bool? {
        if let proof = proofs.last(where: { $0.roomID == id && $0.eventID == eventID }) { return proof.qualifies }
        let result = await decrypt(id, eventID)
        let proof = proofs.last { $0.roomID == id && $0.eventID == eventID }
        return proof?.qualifies ?? result
    }
    
    private func publish() {
        updateListeners()
        publishSnapshot()
        guard cacheURL != nil else { return }
        do { try persist() } catch { MXLog.error("Unable to save Beeper inbox checkpoint") }
    }
    
    private func persist() throws {
        guard let cacheURL else { throw BeeperInboxError.unavailable }
        try JSONEncoder().encode(cache).write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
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
        let start: String?
        let end: String?
    }
    
    enum Lookup {
        case decrypt(BeeperInboxProjection.Candidate), history(BeeperInboxProjection.Gap)
    }
    
    func scheduleReconciliation() {
        guard active, budget.remaining > 0 else { return }
        needsAnotherPass = true
        guard reconciliation == nil, !reconcilingSelection else { return }
        reconciliation = Task {
            let initialBudget = budget.remaining
            defer {
                reconciliation = nil
                if active, !Task.isCancelled, budget.remaining < initialBudget { publish() }
            }
            while needsAnotherPass, active, !Task.isCancelled, !reconcilingSelection, budget.remaining > 0 {
                needsAnotherPass = false
                let ids = cache.projection.rooms.keys.sorted()
                let start = ids.firstIndex { $0 > (cache.projection.lastReconciledRoom ?? "") } ?? ids.endIndex
                for id in ids[start...] + ids[..<start] {
                    guard active, !Task.isCancelled, !reconcilingSelection else { return }
                    guard writes[id] == nil, var room = cache.projection.rooms[id], room.archived,
                          let lookup = Self.nextLookup(room: &room, id: id, budget: &budget, generation: max(keyOnlyGeneration, keyGenerations[id] ?? 0)) else { continue }
                    cache.projection.rooms[id] = room
                    cache.projection.lastReconciledRoom = id
                    await resolve(lookup, id: id, selection: false)
                    needsAnotherPass = true
                }
            }
        }
    }
    
    func reconcileSelection(_ id: String) async throws {
        guard cache.projection.rooms[id]?.incomplete == true else { return }
        guard !reconcilingSelection else { throw BeeperInboxError.busy }
        reconcilingSelection = true
        defer {
            reconcilingSelection = false
            scheduleReconciliation()
        }
        await waitForReconciliation()
        selectionBudget = BeeperInboxBudget()
        while var room = cache.projection.rooms[id], room.incomplete {
            try Task.checkCancellation()
            guard hasFreshActivity(in: id) else { throw BeeperInboxError.busy }
            guard let lookup = Self.nextLookup(room: &room, id: id, budget: &selectionBudget, generation: sdkGeneration) else { break }
            cache.projection.rooms[id] = room
            await resolve(lookup, id: id, selection: true)
        }
        try Task.checkCancellation()
    }
    
    static func nextLookup(room: inout BeeperInboxProjection.Room, id: String, budget: inout BeeperInboxBudget, generation: Int) -> Lookup? {
        // A renewed request budget must resume both queues, even when every attempted key was missing.
        let candidates = room.prioritizedCandidates
        let start = candidates.firstIndex { $0.activity.id == room.nextCandidateID } ?? 0
        let gap = room.gap
        let history = BeeperInboxBudget.Lookup(roomID: id, marker: room.marker, token: gap?.from, history: true, generation: generation)
        if room.historyDue == true, let gap, budget.claim(history) {
            room.historyDue = false
            return .history(gap)
        }
        for offset in candidates.indices {
            let index = (start + offset) % candidates.count
            let candidate = candidates[index]
            guard budget.claim(.init(roomID: id, marker: room.marker, token: candidate.activity.id, history: false, generation: generation)) else { continue }
            room.nextCandidateID = candidates[(index + 1) % candidates.count].activity.id
            room.historyDue = gap != nil
            return .decrypt(candidate)
        }
        if let gap, budget.claim(history) {
            room.historyDue = false
            return .history(gap)
        }
        return nil
    }
    
    func resolve(_ lookup: Lookup, id: String, selection: Bool) async {
        let before = roomRevisions[id]
        switch lookup {
        case .decrypt(let candidate):
            let result = await classify(id, candidate.activity.id)
            guard active, !Task.isCancelled, roomRevisions[id] == before,
                  cache.projection.rooms[id]?.candidates.contains(candidate) == true, let result else { return }
            cache.projection.rooms[id]?.resolve(candidate, qualifies: result)
            publish()
        case .history(let gap):
            do {
                var query = [URLQueryItem(name: "dir", value: "b"), .init(name: "limit", value: "50")]
                if let from = gap.from { query.append(.init(name: "from", value: from)) }
                if let to = gap.to { query.append(.init(name: "to", value: to)) }
                let data = try await transport.request(.history(id), query: query)
                let page = try JSONDecoder().decode(Page.self, from: data)
                guard active, !Task.isCancelled, roomRevisions[id] == before, var room = cache.projection.rooms[id], room.gap == gap else { return }
                let displaced = apply(page, to: &room, gap: gap)
                if let displaced {
                    let lookup = BeeperInboxBudget.Lookup(roomID: id, marker: room.marker, token: displaced.activity.id, history: false,
                                                          generation: max(keyOnlyGeneration, keyGenerations[id] ?? 0))
                    cache.projection.rooms[id] = room
                    publish()
                    guard selection ? selectionBudget.claim(lookup) : budget.claim(lookup) else { return }
                    let result = await classify(id, displaced.activity.id)
                    guard active, !Task.isCancelled, roomRevisions[id] == before, let result,
                          var current = cache.projection.rooms[id], current.gap == room.gap else { return }
                    current.resolve(displaced, qualifies: result)
                    room = current
                }
                cache.projection.rooms[id] = room
                publish()
            } catch {
                // The persisted page remains available to another SDK generation, foreground or tap.
            }
        }
    }
    
    func apply(_ page: Page, to room: inout BeeperInboxProjection.Room, gap: BeeperInboxProjection.Gap) -> BeeperInboxProjection.Candidate? {
        var overflow: [BeeperInboxProjection.Candidate] = []
        var retained = page.chunk.count <= 50
        for record in page.chunk.prefix(50) {
            guard let event = record.value else { room.missingEvidence = true; continue }
            guard case .activity(let activity) = event else { continue }
            let candidate = BeeperInboxProjection.Candidate(activity: activity, provenance: .history, liveAfter: gap.liveAfter, source: gap)
            if !room.observe(candidate, replay: true) {
                retained = false
                overflow.append(candidate)
            }
        }
        if retained {
            room.finishPage(gap, end: page.end == gap.to ? nil : page.end)
        } else if gap.from == nil {
            room.gap?.from = page.start
        }
        guard !overflow.isEmpty else { return nil }
        let index = (room.replayOffset ?? 0) % overflow.count
        room.replayOffset = index + 1
        return overflow[index]
    }
}
