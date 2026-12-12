//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct EncryptionAuthenticityTests {
    @Test("A sender mismatch keeps the red warning and adds context only to the alert")
    func mismatchedSender() {
        let authenticity = EncryptionAuthenticity(shieldStateCode: .mismatchedSender, color: .red)
        #expect(authenticity.color == .red)
        #expect(authenticity.message == L10n.cryptoEventAuthenticityMismatchedSender)
        #expect(authenticity.alertExplanation == L10n.screenTimelineMismatchedSenderExplanationIos)
    }
    
    @Test("Other authenticity warnings have no supplementary alert text", arguments: [
        EncryptionAuthenticity.notGuaranteed(color: .gray),
        .unknownDevice(color: .red),
        .unsignedDevice(color: .gray),
        .unverifiedIdentity(color: .gray),
        .verificationViolation(color: .red),
        .sentInClear(color: .red)
    ])
    func otherWarnings(_ authenticity: EncryptionAuthenticity) {
        #expect(authenticity.alertExplanation == nil)
    }
}
