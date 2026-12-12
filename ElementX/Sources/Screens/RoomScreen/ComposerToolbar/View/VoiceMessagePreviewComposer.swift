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
import Foundation
import SwiftUI

struct VoiceMessagePreviewComposer: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var playerState: AudioPlayerState
    let waveform: WaveformSource
    @ScaledMetric private var waveformLineWidth = 2.0
    @ScaledMetric private var waveformLinePadding = 2.0
    @GestureState var isDragging = false
    
    let onPlay: () -> Void
    let onPause: () -> Void
    let onSeek: (Double) -> Void
    let onScrubbing: (Bool) -> Void
    
    var timeLabelContent: String {
        // Display the duration if progress is 0.0
        let percent = playerState.progress > 0.0 ? playerState.progress : 1.0
        // If the duration is greater or equal 10 minutes, use the long format
        let elapsed = Date(timeIntervalSinceReferenceDate: playerState.duration * percent)
        return DateFormatter.elapsedTimeFormatter.string(from: elapsed)
    }
    
    private var playbackLayout: AnyLayout {
        if dynamicTypeSize.isAccessibilitySize {
            AnyLayout(VStackLayout(spacing: 4))
        } else {
            AnyLayout(HStackLayout(spacing: 8))
        }
    }
    
    var body: some View {
        playbackLayout {
            HStack(spacing: 8) {
                VoiceMessageButton(state: .init(playerState.playerButtonPlaybackState),
                                   size: .small,
                                   action: onPlayPause)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Text(timeLabelContent)
                    .lineLimit(1)
                    .font(.compound.bodySMSemibold)
                    .foregroundColor(.compound.textSecondary)
                    .monospacedDigit()
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
            }
            
            waveformView
                .waveformInteraction(isDragging: $isDragging,
                                     progress: playerState.progress,
                                     showCursor: playerState.showProgressIndicator,
                                     onSeek: onSeek)
                .frame(minHeight: JelementStyle.minimumHitSize)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(UntranslatedL10n.a11yVoicePlaybackPositionIos)
                .accessibilityValue(Text(playerState.progress, format: .percent.precision(.fractionLength(0))))
                .accessibilityIdentifier(A11yIdentifiers.roomScreen.composerToolbar.voiceWaveform)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: onSeek(min(1, playerState.progress + 0.05))
                    case .decrement: onSeek(max(0, playerState.progress - 0.05))
                    @unknown default: break
                    }
                }
        }
        .onChange(of: isDragging) { _, newValue in
            onScrubbing(newValue)
        }
        .padding(.vertical, Compound.supportsGlass ? 7 : 4)
        .padding(.horizontal, Compound.supportsGlass ? 8 : 6)
        .padding(.trailing, Compound.supportsGlass ? 8 : 0)
    }
    
    @ViewBuilder
    private var waveformView: some View {
        let configuration: Waveform.Configuration = .init(style: .striped(.init(color: .black, width: waveformLineWidth, spacing: waveformLinePadding)),
                                                          verticalScalingFactor: 1.0)
        switch waveform {
        case .url(let url):
            WaveformView(audioURL: url,
                         configuration: configuration)
                .progressMask(progress: playerState.progress, trackColor: JelementStyle.accent, backgroundTrackColor: JelementStyle.Conversation.waveform)
        case .data(let array):
            WaveformLiveCanvas(samples: array,
                               configuration: configuration,
                               shouldDrawSilencePadding: true)
                .progressMask(progress: playerState.progress, trackColor: JelementStyle.accent, backgroundTrackColor: JelementStyle.Conversation.waveform)
        }
    }
    
    private func onPlayPause() {
        if playerState.playbackState == .playing {
            onPause()
        } else {
            onPlay()
        }
    }
}

private extension DateFormatter {
    static let elapsedTimeFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "mm:ss"
        return dateFormatter
    }()
}

// MARK: - Previews

struct VoiceMessagePreviewComposer_Previews: PreviewProvider, TestablePreview {
    static let playerState = AudioPlayerState(id: .recorderPreview,
                                              title: L10n.commonVoiceMessage,
                                              duration: 10.0,
                                              waveform: EstimatedWaveform.mockWaveform,
                                              progress: 0.4)
    
    static let waveformData: [Float] = Array(repeating: 1.0, count: 1000)
    
    static var previews: some View {
        VoiceMessagePreviewComposer(playerState: playerState, waveform: .data(waveformData), onPlay: { }, onPause: { }, onSeek: { _ in }, onScrubbing: { _ in })
            .messageComposerStyle(contentIncludesPadding: true)
            .fixedSize(horizontal: false, vertical: true)
    }
}
