//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI
import Testing

struct InboxTypingServiceTests {
    private let owner = UUID()
    private let other = UUID()
    private let center = NotificationCenter()
    private let clock = ManualClock()
    private let source = TypingSource()
    private var service: InboxTypingService!
    
    @Test("Overlapping windows share listeners and clear only their own rooms")
    mutating func overlappingWindows() throws {
        setupService()
        #expect(source.listeners.isEmpty)
        service.setVisibleRoomIDs(["a", "b", "a"], for: owner)
        service.setVisibleRoomIDs(["b", "c"], for: other)
        clock.advance(.milliseconds(300))
        #expect(source.listeners.count == 3)
        let shared = try #require(source.listeners["b"])
        shared.update(true)
        source.listeners["a"]?.update(true)
        #expect(service.typingRoomIDs.value == ["a", "b"])
        service.setVisibleRoomIDs([], for: owner)
        #expect(service.typingRoomIDs.value == ["b"])
        #expect(source.listeners["a"]?.handle.cancelCalled == true)
        #expect(!shared.handle.cancelCalled)
        service.setVisibleRoomIDs([], for: other)
        #expect(service.typingRoomIDs.value.isEmpty)
        #expect(shared.handle.cancelCalled)
        #expect(clock.jobs.isEmpty)
    }
    
    @Test("Rapid scrolling defers additions and divides the global limit across windows")
    mutating func scrolling() {
        setupService()
        service.setVisibleRoomIDs(["gone"], for: owner)
        clock.advance(.milliseconds(299))
        service.setVisibleRoomIDs((0..<100).map { "a\($0)" }, for: owner)
        service.setVisibleRoomIDs((0..<100).map { "b\($0)" }, for: other)
        service.didReceiveSync()
        clock.advance(.milliseconds(299))
        #expect(source.listeners.isEmpty)
        clock.advance(.milliseconds(1))
        #expect(source.listeners.count == 30)
        #expect(source.listeners.keys.filter { $0.hasPrefix("a") }.count == 15)
        #expect(source.listeners.keys.filter { $0.hasPrefix("b") }.count == 15)
    }
    
    @Test("A callback from a removed subscription cannot affect a replacement for the same room")
    mutating func replacedListener() throws {
        setupService()
        showRoom()
        let old = try #require(source.listeners["a"])
        #expect(!old.handle.cancelCalled)
        service.setVisibleRoomIDs([], for: owner)
        #expect(old.handle.cancelCalled)
        showRoom()
        old.update(true)
        #expect(service.typingRoomIDs.value.isEmpty)
        source.listeners["a"]?.update(true)
        old.update(false)
        #expect(service.typingRoomIDs.value == ["a"])
    }
    
    @Test("Empty updates clear immediately and each room expires 30 seconds after its last typing event")
    mutating func typingExpiry() {
        setupService()
        service.setVisibleRoomIDs(["a", "b"], for: owner)
        clock.advance(.milliseconds(300))
        #expect(service.typingRoomIDs.value.isEmpty)
        source.listeners["a"]?.update(true)
        source.listeners["b"]?.update(true)
        #expect(service.typingRoomIDs.value == ["a", "b"])
        source.listeners["a"]?.update(false)
        #expect(service.typingRoomIDs.value == ["b"])
        source.listeners["a"]?.update(true)
        clock.advance(.seconds(20))
        source.listeners["a"]?.update(true)
        #expect(clock.jobs.count == 1)
        clock.advance(.seconds(10))
        #expect(service.typingRoomIDs.value == ["a"])
        clock.advance(.seconds(20))
        #expect(service.typingRoomIDs.value.isEmpty)
        #expect(clock.jobs.isEmpty)
    }
    
    @Test("Backgrounding clears typing, activation reconnects without replay and logout prevents restart")
    mutating func applicationLifecycle() throws {
        setupService()
        showRoom()
        let original = try #require(source.listeners["a"])
        original.update(true)
        #expect(service.typingRoomIDs.value == ["a"])
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(original.handle.cancelCalled)
        #expect(service.typingRoomIDs.value.isEmpty)
        service.didReceiveSync()
        #expect(clock.jobs.isEmpty)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        clock.advance(.milliseconds(300))
        let replacement = try #require(source.listeners["a"])
        #expect(!replacement.handle.cancelCalled)
        #expect(service.typingRoomIDs.value.isEmpty)
        replacement.update(true)
        service.stop()
        #expect(replacement.handle.cancelCalled)
        #expect(service.typingRoomIDs.value.isEmpty)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        showRoom()
        #expect(source.listeners["a"]?.handle.cancelCalled == true)
    }
    
    @Test("A missing local room retries on sync without starting sync, loading members or opening a timeline")
    mutating func missingRoom() async throws {
        let client = ClientSDKMock(.init())
        let room = RoomSDKMock(.init())
        let handle = TaskHandleSDKMock()
        room.subscribeToTypingNotificationsListenerReturnValue = handle
        client.getRoomRoomIdReturnValue = nil
        setupService(subscribe: InboxTypingService.subscription(for: client))
        showRoom()
        #expect(client.getRoomRoomIdReceivedInvocations == ["a"])
        #expect(!room.subscribeToTypingNotificationsListenerCalled)
        client.getRoomRoomIdReturnValue = room
        service.didReceiveSync()
        service.didReceiveSync()
        #expect(client.getRoomRoomIdReceivedInvocations == ["a", "a"])
        let listener = try #require(room.subscribeToTypingNotificationsListenerReceivedListener)
        let typing = deferFulfillment(service.typingRoomIDs) { $0 == ["a"] }
        listener.call(typingUserIds: ["@other:example.org"])
        try await typing.fulfill()
        let cleared = deferFulfillment(service.typingRoomIDs) { $0.isEmpty }
        listener.call(typingUserIds: [])
        try await cleared.fulfill()
        service.stop()
        #expect(handle.cancelCalled)
        #expect(!client.syncServiceCalled && !client.syncV2SettingsListenerCalled)
        #expect(!room.timelineCalled && !room.timelineWithConfigurationConfigurationCalled)
        #expect(!room.membersCalled && !room.typingNoticeIsTypingCalled)
    }
    
    private mutating func setupService(subscribe: InboxTypingService.Subscribe? = nil) {
        service = InboxTypingService(subscribe: subscribe ?? source.subscribe,
                                     notificationCenter: center,
                                     isActive: true,
                                     now: { [clock] in clock.now },
                                     schedule: clock.schedule)
    }
    
    private func showRoom() {
        service.setVisibleRoomIDs(["a"], for: owner)
        clock.advance(.milliseconds(300))
    }
    
    private final class TypingSource {
        var listeners: [String: (handle: TaskHandleSDKMock, update: @MainActor (Bool) -> Void)] = [:]
        
        func subscribe(_ roomID: String, update: @escaping @MainActor (Bool) -> Void) -> TaskHandle? {
            let handle = TaskHandleSDKMock()
            listeners[roomID] = (handle, update)
            return handle
        }
    }
    
    private final class ManualClock {
        var now = ContinuousClock.now
        var jobs: [UUID: (deadline: ContinuousClock.Instant, action: @MainActor () -> Void)] = [:]
        
        func schedule(_ delay: Duration, action: @escaping @MainActor () -> Void) -> AnyCancellable {
            let id = UUID()
            jobs[id] = (now.advanced(by: delay), action)
            return AnyCancellable { [weak self] in self?.jobs[id] = nil }
        }
        
        func advance(_ duration: Duration) {
            now = now.advanced(by: duration)
            while let job = jobs.first(where: { $0.value.deadline <= now }) {
                jobs[job.key] = nil
                job.value.action()
            }
        }
    }
}
