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
    enum Change: Equatable {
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
    }
    
    enum Phase: Equatable {
        case idle, writing, waiting, overdue, failed, retryFailed
        
        var canRetry: Bool { self == .overdue || self == .failed || self == .retryFailed }
    }
    
    struct Status: Equatable, Identifiable {
        let roomID: String
        let change: Change
        var id = UUID()
        var phase = Phase.writing
        var name: String?
        
        var title: String {
            switch change {
            case .favourite(let pin): pin ? L10n.actionPin : L10n.actionUnpin
            case .lowPriority(let quiet): quiet ? UntranslatedL10n.screenRoomlistMoveToLowPriority : UntranslatedL10n.screenRoomlistMoveToInbox
            }
        }
        
        var feedback: String {
            switch phase {
            case .failed: UntranslatedL10n.screenRoomlistErrorUpdateChat
            case .retryFailed: UntranslatedL10n.screenRoomDetailsErrorRetryTagIos
            default: UntranslatedL10n.screenRoomlistWaitingForSyncIos
            }
        }
    }
    
    private struct Tags: Equatable {
        let favourite: Bool
        let lowPriority: Bool
        
        func match(_ change: Change) -> Bool {
            change.matches(favourite: favourite, lowPriority: lowPriority)
        }
    }
    
    private final class Claim {
        let change: Change
        var status: Status
        var room: JoinedRoomProxyProtocol?
        var observation: AnyCancellable?
        var task: Task<Void, Never>?
        var indexTags: Tags?
        var indexMatched: Bool { indexTags?.match(change) == true }
        var confirmed = false
        var needsConfirmation = false
        
        init(roomID: String, change: Change) {
            status = Status(roomID: roomID, change: change)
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
        guard let claim = claims[roomID], claim.status.id == id, claim.status.phase.canRetry else { return }
        claim.status.id = UUID()
        claim.status.phase = .writing
        subject.value[roomID] = claim.status
        write(claim, room: claim.room, retry: true, onFavourite: onFavourite) { }
    }
    
    func dismissFailure(roomID: String, id: UUID) {
        guard let claim = claims[roomID], claim.status.id == id, claim.status.phase == .failed else { return }
        remove(roomID)
    }
    
    private func observe(_ room: JoinedRoomProxyProtocol, claim: Claim) {
        claim.room = room
        claim.status.name = room.infoPublisher.value.displayNameOrID
        room.subscribeToRoomInfoUpdates()
        // A replayed value, or an unrelated update to a matching snapshot, isn't an echo.
        claim.observation = room.infoPublisher
            .map { info -> Tags? in
                info.membership == .joined ? Tags(favourite: info.isFavourite, lowPriority: info.isLowPriority) : nil
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self, weak claim] tags in
                guard let claim else { return }
                guard let tags else {
                    self?.cancel(claim)
                    return
                }
                self?.observe(tags, claim: claim)
            }
        
        let index = client.staticRoomSummaryProvider.roomListPublisher
        claim.indexTags = index.value.first { $0.id == room.id && $0.isJoined }
            .map { Tags(favourite: $0.isFavourite, lowPriority: $0.isLowPriority) }
        if indexObservation == nil {
            indexObservation = index.dropFirst().sink { [weak self] rooms in
                guard let self else { return }
                for summary in rooms {
                    guard let pending = claims[summary.id], pending.room != nil else { continue }
                    guard summary.isJoined else {
                        cancel(pending)
                        continue
                    }
                    let tags = Tags(favourite: summary.isFavourite, lowPriority: summary.isLowPriority)
                    guard tags != pending.indexTags else { continue }
                    pending.indexTags = tags
                    observe(tags, claim: pending)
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
            } else {
                let result = await client.roomForIdentifier(roomID)
                guard !Task.isCancelled, let claim, self?.claims[roomID] === claim else { return }
                switch result {
                case .joined(let joined):
                    target = joined
                case .invited, .knocked, .banned, .left:
                    self?.remove(roomID)
                    onFailure()
                    return
                case nil:
                    self?.failed(claim, retry: retry, onFailure: onFailure)
                    return
                }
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
            if pending.room == nil { self?.observe(target, claim: pending) }
            // A different window can finish the same change during the room lookup.
            if change.matches(target.infoPublisher.value), pending.indexMatched {
                self?.remove(roomID)
                return
            }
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
            claim.needsConfirmation = true
            claim.status.phase = .waiting
            subject.value[roomID] = claim.status
            schedule { [weak self, id = claim.status.id] in
                guard let self, let current = claims[roomID], current.status.id == id, current.status.phase == .waiting else { return }
                current.status.phase = .overdue
                subject.value[roomID] = current.status
            }
        case .failure(let error):
            if case .sdkError(let underlying) = error, underlying is CancellationError, !retry {
                remove(roomID)
            } else if claim.indexMatched, let room = claim.room, claim.change.matches(room.infoPublisher.value) {
                remove(roomID)
            } else {
                failed(claim, retry: retry, onFailure: onFailure)
            }
        }
    }
    
    private func failed(_ claim: Claim, retry: Bool, onFailure: () -> Void) {
        let roomID = claim.status.roomID
        guard claims[roomID] === claim else { return }
        // The SDK can set the new tag and fail while removing its opposite.
        // Keep the original intent in the session even if its window disappeared.
        claim.confirmed = false
        claim.status.phase = claim.needsConfirmation ? .retryFailed : .failed
        subject.value[roomID] = claim.status
        if !retry { onFailure() }
    }
    
    private func observe(_ tags: Tags, claim: Claim) {
        guard claims[claim.status.roomID] === claim else { return }
        // An intermediate echo can be superseded before the setter returns.
        claim.confirmed = tags.match(claim.change)
        if claim.confirmed, claim.status.phase != .writing { remove(claim.status.roomID) }
    }
    
    private func cancel(_ claim: Claim) {
        guard claims[claim.status.roomID] === claim else { return }
        claim.task?.cancel()
        remove(claim.status.roomID)
    }
    
    private func remove(_ roomID: String) {
        claims[roomID] = nil
        if claims.isEmpty { indexObservation = nil }
        subject.value[roomID] = nil
    }
}
