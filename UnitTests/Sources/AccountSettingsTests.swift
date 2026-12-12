//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct AccountSettingsTests {
    @Test("Without a typing choice the existing presence setting determines whether typing is sent", arguments: [true, false])
    func legacyPresence(_ shared: Bool) {
        let settings = AppSettings.volatile()
        let account = settings.userSettings(for: "@alice:example.com").account
        #expect(!account.hideMyTyping)
        account.sharePresence = shared
        let reopened = settings.userSettings(for: "@alice:example.com").account
        #expect(reopened.canSendTyping == shared)
    }
    
    @Test("Hiding typing survives presence changes without modifying presence or another account")
    func hideMyTyping() {
        let settings = AppSettings.volatile()
        let alice = settings.userSettings(for: "@alice:example.com")
        let bob = settings.userSettings(for: "@bob:example.com")
        var bindings = ModerationAndSafetySettingsScreenViewStateBindings(userSettings: alice)
        #expect(alice.account.canSendTyping)
        #expect(bob.account.canSendTyping)
        bindings.hideMyTyping = true
        #expect(bindings.sharePresence)
        #expect(!alice.account.canSendTyping)
        bindings.sharePresence = false
        bindings.sharePresence = true
        #expect(!settings.userSettings(for: "@alice:example.com").account.canSendTyping)
        #expect(bob.account.canSendTyping)
        
        bob.account.hideMyTyping = true
        alice.account.reset()
        #expect(!alice.account.hideMyTyping)
        #expect(bob.account.hideMyTyping)
    }
}
