//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Lets a failed pin or priority change be retried from either chat surface.
struct RoomTagRecoveryButtons: View {
    let phase: RoomTagService.Phase
    let retry: () -> Void
    let dismiss: () -> Void
    
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actions }
                .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 4) { actions }
        }
        .buttonStyle(.compound(.tertiary, size: .small))
    }
    
    @ViewBuilder
    private var actions: some View {
        Button(action: retry) { Text(L10n.actionRetry).frame(minHeight: 36) }
            .accessibilityIdentifier("inboxTag.retry")
        if phase == .failed {
            Button(action: dismiss) { Text(L10n.actionDismiss).frame(minHeight: 36) }
                .accessibilityIdentifier("inboxTag.dismiss")
        }
    }
}
