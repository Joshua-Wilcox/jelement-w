//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import Testing

struct JelementStyleTests {
    @Test("Dynamic inbox and conversation colours resolve in both appearances off the main actor")
    func backgroundColours() async {
        let colours = [JelementStyle.accent, JelementStyle.accentFill, JelementStyle.Inbox.filterSurface,
                       JelementStyle.Conversation.outgoing, JelementStyle.Conversation.incoming,
                       JelementStyle.Conversation.selectedReaction, JelementStyle.Conversation.secondaryText]
        let adaptive = await Task.detached {
            let light = UITraitCollection(userInterfaceStyle: .light)
            let dark = UITraitCollection(userInterfaceStyle: .dark)
            return colours.allSatisfy { colour in
                let value = UIColor(colour)
                return value.resolvedColor(with: light) != value.resolvedColor(with: dark)
            }
        }.value
        #expect(adaptive)
    }
}
