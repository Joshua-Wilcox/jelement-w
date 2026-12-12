//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// Serialises favourite and Low Priority changes until the SDK sees the resulting tags.
final class RoomTagService {
    enum Change {
        case favourite(Bool)
        case lowPriority(Bool)
        
        func matches(favourite: Bool, lowPriority: Bool) -> Bool {
            switch self {
            case .favourite(let value): favourite == value && (!value || !lowPriority)
            case .lowPriority(let value): lowPriority == value && (!value || !favourite)
            }
        }
        
        func matches(_ info: RoomInfoProxyProtocol) -> Bool {
            matches(favourite: info.isFavourite, lowPriority: info.isLowPriority)
        }
        
        func matches(_ summary: RoomSummary) -> Bool {
            matches(favourite: summary.isFavourite, lowPriority: summary.isLowPriority)
        }
    }
    
    enum Phase: Equatable {
        case idle, writing, waiting, overdue, retryFailed
        
        var canRetry: Bool { self == .overdue || self == .retryFailed }
    }
    
    struct Status: Equatable, Identifiable {
        let roomID: String
        var id = UUID()
        var phase = Phase.writing
        var name: String?
    }
    
    private final class Claim {
        let change: Change
        var status: Status
        var room: JoinedRoomProxyProtocol?
        var observation: AnyCancellable?
        var task: Task<Void, Never>?
        var indexMatched = false
        var confirmed = false
        
        init(roomID: String, change: Change) {
            status = Status(roomID: roomID)
            self.change = change
        }
    }
    
    typealias Schedule = (@escaping @MainActor @Sendable () -> Void) -> Void
    
    private let client: ClientProxyProtocol
    private let schedule: Schedule
    private var claims: [String: Claim] = [:]
    private var indexObservation: AnyCancellable?
    private let subject = CurrentValueSubject<[String: Status], Never>([:])
    var updates: CurrentValuePublisher<[String: Status], Never> { subject.asCurrentValuePublisher() }
    
    init(client: ClientProxyProtocol, schedule: @escaping Schedule = { action in
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { action() }
    }) {
        self.client = client
        self.schedule = schedule
    }
    
    isolated deinit {
        for claim in claims.values { claim.task?.cancel() }
    }
    
    func submit(_ change: Change, roomID: String, room: JoinedRoomProxyProtocol? = nil,
                onFavourite: @escaping () -> Void, onFailure: @escaping () -> Void) {
        guard claims[roomID] == nil else { return }
        let claim = Claim(roomID: roomID, change: change)
        claims[roomID] = claim
        subject.value[roomID] = claim.status
        write(claim, room: room, retry: false, onFavourite: onFavourite, onFailure: onFailure)
    }
    
    func retry(roomID: String, id: UUID, onFavourite: @escaping () -> Void = { }) {
        guard let claim = claims[roomID], claim.status.id == id, claim.status.phase.canRetry, let room = claim.room else { return }
        claim.status.id = UUID()
        claim.status.phase = .writing
        subject.value[roomID] = claim.status
        write(claim, room: room, retry: true, onFavourite: onFavourite) { }
    }
    
    private func observe(_ room: JoinedRoomProxyProtocol, claim: Claim) {
        claim.room = room
        claim.status.name = room.infoPublisher.value.displayNameOrID
        room.subscribeToRoomInfoUpdates()
        // A replayed value, or an unrelated update to a matching snapshot, isn't an echo.
        claim.observation = room.infoPublisher
            .filter { $0.membership == .joined }
            .map { [change = claim.change] in change.matches($0) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self, weak claim] matches in
                guard let claim, matches else { return }
                self?.confirm(claim)
            }
        
        let index = client.staticRoomSummaryProvider.roomListPublisher
        claim.indexMatched = index.value.first { $0.id == room.id && $0.isJoined }.map { claim.change.matches($0) } ?? false
        if indexObservation == nil {
            indexObservation = index.dropFirst().sink { [weak self] rooms in
                guard let self else { return }
                for summary in rooms where summary.isJoined {
                    guard let pending = claims[summary.id], pending.room != nil else { continue }
                    let matched = pending.indexMatched
                    pending.indexMatched = pending.change.matches(summary)
                    if !matched, pending.indexMatched { confirm(pending) }
                }
            }
        }
    }
    
    private func write(_ claim: Claim, room: JoinedRoomProxyProtocol?, retry: Bool,
                       onFavourite: @escaping () -> Void, onFailure: @escaping () -> Void) {
        let roomID = claim.status.roomID
        claim.task = Task { [weak self, weak claim, change = claim.change, client] in
            guard !Task.isCancelled else { return }
            let target: JoinedRoomProxyProtocol
            if let room {
                target = room
            } else if case let .joined(joined) = await client.roomForIdentifier(roomID) {
                target = joined
            } else {
                guard !Task.isCancelled else { return }
                self?.remove(roomID)
                onFailure()
                return
            }
            
            guard !Task.isCancelled, let pending = self?.claims[roomID], pending === claim else { return }
            guard target.id == roomID, target.infoPublisher.value.membership == .joined else {
                self?.remove(roomID)
                onFailure()
                return
            }
            if pending.confirmed {
                self?.remove(roomID)
                return
            }
            if !retry { self?.observe(target, claim: pending) }
            let result = switch change {
            case .favourite(let value): await target.flagAsFavourite(value)
            case .lowPriority(let value): await target.setLowPriority(value)
            }
            self?.finish(pending, result: result, retry: retry, onFavourite: onFavourite, onFailure: onFailure)
        }
    }
    
    private func finish(_ claim: Claim, result: Result<Void, RoomProxyError>, retry: Bool, onFavourite: () -> Void, onFailure: () -> Void) {
        let roomID = claim.status.roomID
        guard claims[roomID] === claim else { return }
        switch result {
        case .success:
            if case .favourite = claim.change { onFavourite() }
            if claim.confirmed {
                remove(roomID)
                return
            }
            claim.status.phase = .waiting
            subject.value[roomID] = claim.status
            schedule { [weak self, id = claim.status.id] in
                guard let self, let current = claims[roomID], current.status.id == id, current.status.phase == .waiting else { return }
                current.status.phase = .overdue
                subject.value[roomID] = current.status
            }
        case .failure(let error):
            if retry, !claim.confirmed {
                claim.status.phase = .retryFailed
                subject.value[roomID] = claim.status
            } else {
                remove(roomID)
                if case .sdkError(let underlying) = error, underlying is CancellationError { return }
                if !retry { onFailure() }
            }
        }
    }
    
    private func confirm(_ claim: Claim) {
        guard claims[claim.status.roomID] === claim else { return }
        claim.confirmed = true
        if claim.status.phase != .writing { remove(claim.status.roomID) }
    }
    
    private func remove(_ roomID: String) {
        claims[roomID] = nil
        if claims.isEmpty { indexObservation = nil }
        subject.value[roomID] = nil
    }
}
