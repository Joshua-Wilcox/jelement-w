//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct InboxTypingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false
    
    var body: some View {
        Group {
            if compact {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .bold))
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion && !ProcessInfo.isRunningTests)
            } else {
                Text(UntranslatedL10n.screenHomeTypingIos)
                    .font(.compound.bodyMD)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(JelementStyle.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UntranslatedL10n.screenHomeTypingIos)
    }
}

struct InboxTypingIndicator_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        VStack(spacing: 12) {
            InboxTypingIndicator(compact: true)
            InboxTypingIndicator()
        }
        .padding()
    }
}
