//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct BeeperInboxSnapshot: Equatable {
    var archivedRoomIDs: Set<String> = []
    var incompleteRoomIDs: Set<String> = []
}

nonisolated struct BeeperInboxProjection: Codable {
    struct Candidate: Codable, Equatable {
        let activity: BeeperInboxActivity
        let provenance: Provenance
        let liveAfter: BeeperArchiveMarker?
    }
    
    enum Provenance: String, Codable { case snapshot, continuous, limited, history }
    
    struct Gap: Codable, Equatable {
        var from: String
        let stopAt: String?
    }
    
    struct Room: Codable {
        var marker: BeeperArchiveMarker?
        var returned = false
        var unread: Bool?
        var latestUnreadTimestamp: Int64?
        var maximumOrder: Int64?
        var candidates: [Candidate] = []
        var gap: Gap?
        var missingEvidence = false
        var lastEventID: String?
        var recentEventIDs: [String] = []
        var lastGapToken: String?
        
        var archived: Bool { marker != nil && !returned }
        var incomplete: Bool { missingEvidence || gap != nil || !candidates.isEmpty || (marker?.order ?? 0) < 0 }
        var coveredOrder: Int64? { incomplete ? nil : maximumOrder }
        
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
        
        mutating func observe(_ candidate: Candidate, decrypted: Bool = false) {
            let activity = candidate.activity
            if activity.kind == .encrypted, !decrypted {
                guard !candidates.contains(where: { $0.activity.id == activity.id }) else { return }
                if candidates.count < 12 {
                    candidates.append(candidate)
                } else {
                    missingEvidence = true
                }
                return
            }
            if let order = activity.order, order > 0 {
                maximumOrder = max(maximumOrder ?? 0, order)
            } else {
                // A timestamp-only original may lie beyond every known ordered event.
                missingEvidence = true
            }
            guard let marker else { return }
            switch marker.order ?? 0 {
            case let order where order > 0:
                returned = returned || (activity.order ?? 0) > order
            case 0:
                returned = returned || (candidate.liveAfter == marker && activity.timestamp > marker.timestamp)
            default: break
            }
        }
        
        mutating func apply(_ joined: BeeperRoomMetadata.JoinedRoom, incremental: Bool, includeAccountData: Bool = true) {
            let account = includeAccountData ? joined.accountData?.events ?? [] : []
            for event in account {
                if case .marker(let update) = event.inbox { apply(update) }
            }
            let continuous = incremental && joined.timeline?.limited != true
            let hasMarkerUpdate = account.contains { $0.type == "com.beeper.inbox.done" }
            let established = continuous && !hasMarkerUpdate
            applyUnread(account, established: established)
            guard let timeline = joined.timeline else { return }
            if timeline.hasMalformedEvents { missingEvidence = true }
            updateGap(timeline)
            let provenance: Provenance = incremental ? (continuous ? .continuous : .limited) : .snapshot
            applyTimeline(timeline.events, provenance: provenance, established: established)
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
        
        private mutating func updateGap(_ timeline: BeeperRoomMetadata.Events) {
            if timeline.limited == true {
                if let token = timeline.previousBatch {
                    if lastGapToken != token {
                        lastGapToken = token
                        if gap != nil, gap?.from != token { missingEvidence = true }
                        gap = Gap(from: token, stopAt: lastEventID)
                    }
                } else {
                    missingEvidence = true
                }
            }
        }
        
        private mutating func applyTimeline(_ events: [BeeperRoomMetadata.Event], provenance: Provenance, established: Bool) {
            for event in events {
                if case .activity(let activity) = event.inbox {
                    guard !recentEventIDs.contains(activity.id) else { continue }
                    recentEventIDs.append(activity.id)
                    observe(.init(activity: activity, provenance: provenance, liveAfter: established ? marker : nil))
                    lastEventID = activity.id
                }
            }
            if recentEventIDs.count > 100 { recentEventIDs.removeFirst(recentEventIDs.count - 100) }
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
