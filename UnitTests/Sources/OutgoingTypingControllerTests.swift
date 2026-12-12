//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing

struct OutgoingTypingControllerTests {
    private let account = UserSettings.mock().account
    private let visible = CurrentValueSubject<Bool, Never>(true)
    private let updates = CurrentValueSubject<[Bool], Never>([])
    private let release = CurrentValueSubject<Bool, Never>(true)
    private let controller: OutgoingTypingController
    
    init() {
        controller = OutgoingTypingController(account: account, mainContentVisible: visible.asCurrentValuePublisher()) { [updates, release] typing in
            updates.value.append(typing)
            if typing, !release.value {
                let resumed = deferFulfillment(release) { $0 }
                _ = try? await resumed.fulfill()
            }
        }
        controller.setActive(true)
    }
    
    @Test("A queued start is discarded if typing is hidden before delivery")
    func queuedStart() async throws {
        #expect(updates.value.isEmpty)
        let unexpected = deferFailure(updates.dropFirst(), timeout: .milliseconds(300)) { _ in true }
        controller.update(isTyping: true)
        account.hideMyTyping = true
        controller.update(isTyping: true)
        account.hideMyTyping = false
        try await unexpected.fulfill()
        #expect(updates.value.isEmpty)
    }
    
    @Test("Privacy changes stop an active indicator and require a fresh edit to restart", arguments: Change.allCases)
    func privacyChange(_ change: Change) async throws {
        #expect(updates.value.isEmpty)
        let started = deferFulfillment(updates) { $0 == [true] }
        controller.update(isTyping: true)
        try await started.fulfill()
        
        let stopped = deferFulfillment(updates) { $0 == [true, false] }
        change.apply(true, to: self)
        controller.update(isTyping: true)
        change.apply(false, to: self)
        try await stopped.fulfill()
        #expect(updates.value == [true, false])
        
        let restarted = deferFulfillment(updates) { $0 == [true, false, true] }
        controller.update(isTyping: true)
        try await restarted.fulfill()
    }
    
    @Test("An in-flight start finishes before a stop and at most one fresh start", arguments: [false, true])
    func inFlightStart(freshEdit: Bool) async throws {
        #expect(updates.value.isEmpty)
        release.send(false)
        let started = deferFulfillment(updates) { $0 == [true] }
        controller.update(isTyping: true)
        try await started.fulfill()
        
        controller.update(isTyping: true)
        account.hideMyTyping = true
        account.hideMyTyping = false
        if freshEdit {
            controller.update(isTyping: true)
            controller.update(isTyping: true)
        }
        #expect(updates.value == [true])
        
        let expected = freshEdit ? [true, false, true] : [true, false]
        let completed = deferFulfillment(updates) { $0 == expected }
        release.send(true)
        try await completed.fulfill()
        #expect(updates.value == expected)
    }
    
    enum Change: CaseIterable {
        case hideTyping
        case disablePresence
        case lock
        case deactivate
        
        func apply(_ value: Bool, to suite: OutgoingTypingControllerTests) {
            switch self {
            case .hideTyping: suite.account.hideMyTyping = value
            case .disablePresence: suite.account.sharePresence = !value
            case .lock: suite.visible.send(!value)
            case .deactivate: suite.controller.setActive(!value)
            }
        }
    }
}
