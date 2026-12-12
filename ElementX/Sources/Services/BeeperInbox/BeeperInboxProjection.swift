//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct BeeperInboxSnapshot: Equatable {
    var archivedRoomIDs: Set<String> = []
    var incompleteRoomIDs: Set<String> = []
    var isCatchingUp = false
    var busyRoomIDs: Set<String> = []
}

nonisolated struct BeeperInboxProjection: Codable {
    struct Candidate: Codable, Equatable {
        let activity: BeeperInboxActivity
        let provenance: Provenance
        let liveAfter: BeeperArchiveMarker?
        var source: Gap?
    }
    
    enum Provenance: String, Codable { case snapshot, ahead, continuous, limited, history }
    
    struct Gap: Codable, Equatable {
        var from: String?
        var to: String?
        var liveAfter: BeeperArchiveMarker?
    }
    
    struct Room: Codable {
        var marker: BeeperArchiveMarker?
        var returned = false
        var unread: Bool?
        var latestUnreadTimestamp: Int64?
        var maximumOrder: Int64?
        var candidates: [Candidate] = []
        var gap: Gap?
        var queuedGap: Gap?
        var missingEvidence = false
        var recentEventIDs: [String] = []
        var aheadOriginalIDs: [String]?
        var replayOffset: Int?
        var nextCandidateID: String?
        var historyDue: Bool?
        var lastGapToken: String?
        
        var archived: Bool { marker != nil && !returned }
        var incomplete: Bool { missingEvidence || gap != nil || !candidates.isEmpty || (marker?.order ?? 0) < 0 }
        var coveredOrder: Int64? { incomplete ? nil : maximumOrder }
        
        var prioritizedCandidates: [Candidate] { candidates.filter(canReturn) + candidates.filter { !canReturn($0) } }
        
        mutating func apply(_ update: BeeperMarkerUpdate) {
            let next: BeeperArchiveMarker? = switch update {
            case .set(let marker): marker
            case .clear: nil
            }
            guard next != marker else { return }
            marker = next
            returned = next.map { marker in latestUnreadTimestamp.map { $0 > marker.updated } ?? false } ?? false
            if let order = next?.order, order > 0, let maximumOrder, maximumOrder > order { returned = true }
        }
        
        mutating func resetHistory() {
            gap = nil
            queuedGap = nil
            aheadOriginalIDs = nil
            replayOffset = nil
            nextCandidateID = nil
            historyDue = nil
            lastGapToken = nil
            candidates = candidates.map { Candidate(activity: $0.activity, provenance: $0.provenance, liveAfter: $0.liveAfter) }
            recentEventIDs.removeAll()
            missingEvidence = false
        }
        
        /// Returns false when an encrypted envelope needs to be revisited through history.
        @discardableResult
        mutating func observe(_ candidate: Candidate, decrypted: Bool = false, replay: Bool = false) -> Bool {
            let activity = candidate.activity
            if !decrypted, recentEventIDs.contains(activity.id) { return true }
            if activity.kind == .encrypted, !decrypted, aheadOriginalIDs?.contains(activity.id) != true {
                return retain(candidate, replay: replay)
            }
            // A full-state timeline can run ahead of the durable SDK checkpoint.
            if candidate.provenance == .ahead || (candidate.provenance != .continuous && aheadOriginalIDs?.contains(activity.id) == true) {
                var ids = aheadOriginalIDs ?? []
                if !ids.contains(activity.id) { ids.append(activity.id) }
                aheadOriginalIDs = Array(ids.suffix(100))
            } else {
                aheadOriginalIDs?.removeAll { $0 == activity.id }
                remember(activity.id)
            }
            if let order = activity.order, order > 0 {
                maximumOrder = max(maximumOrder ?? 0, order)
            } else {
                // A timestamp-only original may lie beyond every known ordered event.
                missingEvidence = true
            }
            guard let marker else { return true }
            switch marker.order ?? 0 {
            case let order where order > 0:
                returned = returned || (activity.order ?? 0) > order
            case 0:
                returned = returned || (candidate.liveAfter == marker && activity.timestamp > marker.timestamp)
            default: break
            }
            return true
        }
        
        private mutating func retain(_ candidate: Candidate, replay: Bool) -> Bool {
            let activity = candidate.activity
            if let index = candidates.firstIndex(where: { $0.activity.id == activity.id }) {
                if candidates[index].provenance == .ahead, candidate.provenance == .continuous {
                    candidates[index] = candidate
                }
                return true
            }
            if let order = activity.order, order > 0, let maximumOrder, order <= maximumOrder,
               candidate.liveAfter == nil || (candidate.liveAfter?.order ?? 0) > 0 { return true }
            if candidates.count < 12 {
                candidates.insert(candidate, at: 0)
                return true
            }
            // Retain the newest live delivery immediately. History tries displaced IDs directly.
            if !replay {
                let index = candidates.lastIndex { !canReturn($0) }
                guard index != nil || canReturn(candidate) else { return false }
                let displaced = candidates.remove(at: index ?? candidates.index(before: candidates.endIndex))
                candidates.insert(candidate, at: 0)
                if let source = displaced.source {
                    enqueue(source)
                    return true
                }
            }
            return false
        }
        
        mutating func resolve(_ candidate: Candidate, qualifies: Bool) {
            candidates.removeAll { $0.activity.id == candidate.activity.id }
            if qualifies { observe(candidate, decrypted: true) } else { remember(candidate.activity.id) }
        }
        
        mutating func enqueue(_ next: Gap) {
            guard next != gap, next != queuedGap else { return }
            guard gap != nil else { gap = next; return }
            if let previous = queuedGap {
                // Ask the server for the room head when opaque windows have no common endpoint.
                if let lower = next.to, lower == previous.from {
                    queuedGap = Gap(from: next.from, to: previous.to,
                                    liveAfter: previous.liveAfter == next.liveAfter ? next.liveAfter : nil)
                } else {
                    queuedGap = Gap(from: nil)
                }
            } else {
                queuedGap = next
            }
        }
        
        mutating func finishPage(_ current: Gap, end: String?) {
            replayOffset = nil
            if let end {
                gap = Gap(from: end, to: current.to, liveAfter: current.liveAfter)
            } else {
                gap = queuedGap
                queuedGap = nil
            }
        }
        
        private func canReturn(_ candidate: Candidate) -> Bool {
            guard let marker else { return false }
            if let order = marker.order, order > 0 { return (candidate.activity.order ?? 0) > order }
            return (marker.order ?? 0) == 0 && candidate.liveAfter == marker && candidate.activity.timestamp > marker.timestamp
        }
        
        private mutating func remember(_ id: String) {
            if !recentEventIDs.contains(id) { recentEventIDs.append(id) }
            if recentEventIDs.count > 100 { recentEventIDs.removeFirst() }
        }
        
        mutating func apply(_ joined: BeeperRoomMetadata.JoinedRoom, incremental: Bool, includeAccountData: Bool = true, includeTimeline: Bool = true,
                            potentiallyAhead: Bool = false, from: String? = nil, through: String? = nil) {
            let account = includeAccountData ? joined.accountData?.events ?? [] : []
            for event in account {
                if case .marker(let update) = event.inbox { apply(update) }
            }
            let continuous = incremental && joined.timeline?.limited != true
            let hasMarkerUpdate = account.contains { $0.type == "com.beeper.inbox.done" }
            let established = continuous && !hasMarkerUpdate
            applyUnread(account, established: established)
            guard includeTimeline, let timeline = joined.timeline else { return }
            if timeline.hasMalformedEvents { missingEvidence = true }
            updateGap(timeline, from: from)
            let provenance: Provenance = incremental ? (continuous ? .continuous : .limited) : (from == nil && !potentiallyAhead ? .snapshot : .ahead)
            let source = through.map { Gap(from: $0, to: from, liveAfter: established ? marker : nil) }
            applyTimeline(timeline.events, provenance: provenance, established: established, source: source)
        }
        
        private mutating func applyUnread(_ account: [BeeperRoomMetadata.Event], established: Bool) {
            // Stable unread takes precedence when both forms occur in one delta.
            let flag = account.last { $0.type == "m.marked_unread" } ?? account.last { $0.type == "com.famedly.marked_unread" }
            if case .unread(let value, let timestamp) = flag?.inbox {
                if value, let timestamp { latestUnreadTimestamp = max(latestUnreadTimestamp ?? timestamp, timestamp) }
                if let marker, value, timestamp.map({ $0 > marker.updated }) ?? (established && unread == false) {
                    returned = true
                }
                unread = value
            }
        }
        
        private mutating func updateGap(_ timeline: BeeperRoomMetadata.Events, from: String?) {
            if timeline.limited == true {
                if let token = timeline.previousBatch {
                    if lastGapToken != token {
                        lastGapToken = token
                        enqueue(Gap(from: token, to: from))
                    }
                } else {
                    missingEvidence = true
                }
            }
        }
        
        private mutating func applyTimeline(_ events: [BeeperRoomMetadata.Event], provenance: Provenance, established: Bool, source: Gap?) {
            for event in events {
                if case .activity(let activity) = event.inbox, !observe(.init(activity: activity, provenance: provenance, liveAfter: established ? marker : nil, source: source)), let source {
                    enqueue(Gap(from: source.from))
                }
            }
        }
    }
    
    var rooms: [String: Room] = [:]
    var checkpoint: String?
    var lastReconciledRoom: String?
    
    var snapshot: BeeperInboxSnapshot {
        var snapshot = BeeperInboxSnapshot()
        for (id, room) in rooms {
            if room.archived { snapshot.archivedRoomIDs.insert(id) }
            if room.incomplete { snapshot.incompleteRoomIDs.insert(id) }
        }
        return snapshot
    }
}
