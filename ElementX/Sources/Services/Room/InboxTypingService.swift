//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import MatrixRustSDK
import OrderedCollections
import SwiftUI

final class InboxTypingService: InboxTypingServiceProtocol {
    typealias Subscribe = @MainActor (String, @escaping @MainActor (Bool) -> Void) -> TaskHandle?
    typealias Schedule = @MainActor (Duration, @escaping @MainActor () -> Void) -> AnyCancellable
    
    private var subscribe: Subscribe?
    private let now: () -> ContinuousClock.Instant
    private let schedule: Schedule
    private var observers = Set<AnyCancellable>()
    private var isActive: Bool
    private var viewports = OrderedDictionary<UUID, [String]>()
    private var visible = Set<String>()
    private var subscriptions: [String: (id: UUID, handle: TaskHandle)] = [:]
    private var pendingAdditions: AnyCancellable?
    private var deadlines: [String: ContinuousClock.Instant] = [:]
    private var expiry: AnyCancellable?
    private let typingSubject = CurrentValueSubject<Set<String>, Never>([])
    var typingRoomIDs: CurrentValuePublisher<Set<String>, Never> { typingSubject.asCurrentValuePublisher() }
    
    convenience init(client: ClientProtocol) {
        self.init(subscribe: Self.subscription(for: client),
                  notificationCenter: .default,
                  isActive: UIApplication.shared.applicationState == .active,
                  now: { .now },
                  schedule: Self.scheduleAction)
    }
    
    init(subscribe: @escaping Subscribe,
         notificationCenter: NotificationCenter,
         isActive: Bool,
         now: @escaping () -> ContinuousClock.Instant,
         schedule: @escaping Schedule) {
        self.subscribe = subscribe
        self.isActive = isActive
        self.now = now
        self.schedule = schedule
        
        notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.setActive(false) }
            .store(in: &observers)
        notificationCenter.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.setActive(true) }
            .store(in: &observers)
    }
    
    isolated deinit {
        stop()
    }
    
    func setVisibleRoomIDs(_ roomIDs: [String], for owner: UUID) {
        guard subscribe != nil else { return }
        let limit = SlidingSyncConstants.maximumVisibleRangeSize
        var unique = OrderedSet<String>()
        for roomID in roomIDs where !roomID.isEmpty {
            unique.append(roomID)
            if unique.count == limit { break }
        }
        viewports[owner] = unique.isEmpty ? nil : Array(unique)
        updateSubscriptions()
    }
    
    func stop() {
        subscribe = nil
        observers.removeAll()
        viewports.removeAll()
        updateSubscriptions()
    }
    
    func didReceiveSync() {
        guard pendingAdditions == nil, subscriptions.count < visible.count else { return }
        subscribeToMissingRooms()
    }
    
    static func subscription(for client: ClientProtocol) -> Subscribe {
        { roomID, update in
            guard let room = try? client.getRoom(roomId: roomID), room.membership() == .joined else { return nil }
            return room.subscribeToTypingNotifications(listener: SDKListener<[String]>.onMainActor { userIDs in
                update(!userIDs.isEmpty)
            })
        }
    }
    
    private static func scheduleAction(after delay: Duration, action: @escaping @MainActor () -> Void) -> AnyCancellable {
        let task = Task {
            try await Task.sleep(for: delay)
            try Task.checkCancellation()
            action()
        }
        return AnyCancellable { task.cancel() }
    }
    
    private func setActive(_ active: Bool) {
        isActive = active
        updateSubscriptions()
    }
    
    private func updateSubscriptions() {
        let target = isActive ? selectedRoomIDs() : []
        guard target != visible else { return }
        pendingAdditions = nil
        for roomID in visible.subtracting(target) {
            subscriptions.removeValue(forKey: roomID)?.handle.cancel()
            deadlines[roomID] = nil
        }
        visible = target
        if subscriptions.count < target.count {
            pendingAdditions = schedule(.milliseconds(300)) { [weak self] in
                self?.pendingAdditions = nil
                self?.subscribeToMissingRooms()
            }
        }
        publishTyping()
    }
    
    private func selectedRoomIDs() -> Set<String> {
        // Interleave scenes so a full viewport cannot crowd out a second window.
        var result = Set<String>()
        for index in 0..<(viewports.values.map(\.count).max() ?? 0) {
            for rooms in viewports.values where index < rooms.count {
                result.insert(rooms[index])
                if result.count == SlidingSyncConstants.maximumVisibleRangeSize { return result }
            }
        }
        return result
    }
    
    private func subscribeToMissingRooms() {
        guard let subscribe else { return }
        for roomID in visible where subscriptions[roomID] == nil {
            let id = UUID()
            let handle = subscribe(roomID) { [weak self] typing in
                guard let self, subscriptions[roomID]?.id == id else { return }
                deadlines[roomID] = typing ? now().advanced(by: .seconds(30)) : nil
                publishTyping()
            }
            if let handle {
                subscriptions[roomID] = (id, handle)
            }
        }
    }
    
    private func publishTyping() {
        let instant = now()
        deadlines = deadlines.filter { $0.value > instant }
        expiry = deadlines.values.min().map { deadline in
            schedule(instant.duration(to: deadline)) { [weak self] in self?.publishTyping() }
        }
        let typing = Set(deadlines.keys)
        if typing != typingSubject.value { typingSubject.send(typing) }
    }
}
