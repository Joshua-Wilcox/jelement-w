//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine

/// Serialises typing updates for one composer. The SDK throttles repeated starts.
final class OutgoingTypingController {
    private let account: AccountSettings
    private let mainContentVisible: CurrentValuePublisher<Bool, Never>?
    private let send: (Bool) async -> Void
    private var subscription: AnyCancellable?
    private var isActive = false
    private var isSending = false
    private var hasStarted = false
    private var pendingStart = false
    private var pendingStop = false
    
    private var canStart: Bool {
        isActive && mainContentVisible?.value == true && account.canSendTyping
    }
    
    init(account: AccountSettings, mainContentVisible: CurrentValuePublisher<Bool, Never>?, send: @escaping (Bool) async -> Void) {
        self.account = account
        self.mainContentVisible = mainContentVisible
        self.send = send
        
        subscription = mainContentVisible?
            .combineLatest(account.sharePresencePublisher, account.hideMyTypingPublisher)
            .sink { [weak self] visible, sharePresence, hideMyTyping in
                if !visible || !sharePresence || hideMyTyping {
                    self?.update(isTyping: false)
                }
            }
    }
    
    func setActive(_ active: Bool) {
        isActive = active
        if !active { update(isTyping: false) }
    }
    
    func update(isTyping: Bool) {
        pendingStart = isTyping && canStart
        if !pendingStart, hasStarted { pendingStop = true }
        guard !isSending, pendingStart || pendingStop else { return }
        
        isSending = true
        Task {
            defer { isSending = false }
            // Preserve a stop across rapid re-enabling, even while the previous start is in flight.
            while pendingStop || pendingStart {
                if pendingStop {
                    pendingStop = false
                    hasStarted = false
                    await send(false)
                } else {
                    pendingStart = false
                    guard canStart else { continue }
                    hasStarted = true
                    await send(true)
                }
            }
        }
    }
}
