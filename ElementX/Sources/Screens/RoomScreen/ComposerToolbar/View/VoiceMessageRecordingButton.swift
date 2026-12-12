//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

enum VoiceMessageRecordingButtonMode {
    case record
    case resume
    case pause
}

struct VoiceMessageRecordingButton: View {
    let mode: VoiceMessageRecordingButtonMode
    let action: () -> Void
    
    private let impactFeedbackGenerator = UIImpactFeedbackGenerator()
    
    private var accessibilityLabel: String {
        switch mode {
        case .record: L10n.a11yVoiceMessageRecord
        case .resume: UntranslatedL10n.a11yVoiceMessageResumeRecordingIos
        case .pause: UntranslatedL10n.a11yVoiceMessagePauseRecordingIos
        }
    }
    
    var body: some View {
        Button {
            impactFeedbackGenerator.impactOccurred()
            action()
        } label: {
            CompoundIcon(mode == .pause ? \.pauseSolid : \.micOnSolid, size: .medium, relativeTo: .compound.headingLG)
        }
        .buttonStyle(ComposerToolbarButtonStyle(isProminent: mode == .pause))
        .accessibilityLabel(accessibilityLabel)
    }
}

struct VoiceMessageRecordingButton_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        HStack(spacing: 12) {
            VoiceMessageRecordingButton(mode: .record) { }
                .disabled(true)
            VoiceMessageRecordingButton(mode: .record) { }
            VoiceMessageRecordingButton(mode: .resume) { }
            VoiceMessageRecordingButton(mode: .pause) { }
        }
    }
}
