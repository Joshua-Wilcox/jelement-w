//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import DSWaveformImage
import DSWaveformImageViews
import SwiftUI

struct VoiceMessageRecordingView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var recorderState: AudioRecorderState
    @ScaledMetric private var waveformLineWidth = 2.0
    @ScaledMetric private var waveformLinePadding = 2.0
    @ScaledMetric private var recordingIndicatorSize = 8
    
    private static let elapsedTimeFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "mm:ss"
        return dateFormatter
    }()
    
    private var timeLabelContent: String {
        Self.elapsedTimeFormatter.string(from: Date(timeIntervalSinceReferenceDate: recorderState.duration))
    }
    
    private var configuration: Waveform.Configuration {
        .init(style: .striped(.init(color: .compound.iconSecondary, width: waveformLineWidth, spacing: waveformLinePadding)),
              verticalScalingFactor: 1.0)
    }
    
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        
        layout {
            HStack(spacing: 8) {
                VoiceMessageRecordingBadge()
                    .frame(width: recordingIndicatorSize, height: recordingIndicatorSize)
                    .accessibilityHidden(true)
                
                Text(timeLabelContent)
                    .lineLimit(1)
                    .font(.compound.bodySMSemibold)
                    .foregroundColor(.compound.textSecondary)
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
            }
            
            WaveformLiveCanvas(samples: recorderState.waveformSamples,
                               configuration: configuration)
                .frame(minHeight: 24)
                .accessibilityHidden(true)
        }
        .padding(.leading, 2)
        .padding(.trailing, 8)
    }
}

private struct VoiceMessageRecordingBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opacity: CGFloat = 0.4
    
    var body: some View {
        Circle()
            .foregroundColor(.red)
            .opacity(reduceMotion ? 1 : opacity)
            .onAppear {
                guard !reduceMotion else { return }
                withElementAnimation(.easeOut(duration: 1).repeatForever(autoreverses: true)) {
                    opacity = 1
                }
            }
    }
}

struct VoiceMessageRecordingView_Previews: PreviewProvider, TestablePreview {
    static let recorderState = AudioRecorderState()
    
    static var previews: some View {
        VoiceMessageRecordingView(recorderState: recorderState)
            .fixedSize(horizontal: false, vertical: true)
        VoiceMessageRecordingView(recorderState: recorderState)
            .frame(width: 180)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.dynamicTypeSize, .accessibility5)
            .preferredColorScheme(.dark)
    }
}
