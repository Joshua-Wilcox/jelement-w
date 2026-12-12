//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The transcription of a voice message shown under its playback controls: a button to start
/// transcribing, the progress whilst it runs, the transcript itself or an error that can be retried.
struct VoiceMessageTranscriptionView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var transcriptionState: VoiceMessageTranscriptionState
    /// Not observed here so that the progress of the playback, which is published many times a
    /// second, only updates the transcript itself.
    let playerState: AudioPlayerState
    let onTranscribe: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch transcriptionState.status {
            case .idle:
                transcribeButton(title: UntranslatedL10n.actionTranscribeIos)
            case .loading:
                VoiceMessageProgressView(title: UntranslatedL10n.commonTranscribingIos)
            case .completed(let transcript):
                if #available(iOS 26.0, *), !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VoiceMessageSummaryView(status: transcriptionState.summaryStatus,
                                            playerState: playerState,
                                            transcript: transcript,
                                            onSummarise: { transcriptionState.summarize() },
                                            onCancel: transcriptionState.cancelSummary)
                } else {
                    VoiceMessageTranscriptView(playerState: playerState, transcript: transcript)
                }
            case .failed(let error):
                Text(message(for: error))
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textCriticalPrimary)
                
                // Retrying can't help when the language isn't supported.
                if error != .unsupportedLanguage {
                    transcribeButton(title: L10n.actionRetry)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: transcriptionState.status)
    }
    
    private func transcribeButton(title: String) -> some View {
        VoiceMessageActionButton(title: title, action: onTranscribe)
    }
    
    private func message(for error: VoiceMessageTranscriptionError) -> String {
        switch error {
        case .unsupportedLanguage:
            UntranslatedL10n.errorVoiceMessageTranscriptionUnsupportedLanguageIos
        case .failedLoadingVoiceMessage, .failedTranscribing:
            UntranslatedL10n.errorVoiceMessageTranscriptionFailedIos
        }
    }
}

private struct VoiceMessageActionButton: View {
    let title: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Text(title)
                .multilineTextAlignment(.leading)
                .foregroundStyle(JelementStyle.accent)
                .frame(minWidth: JelementStyle.minimumHitSize, minHeight: JelementStyle.minimumHitSize, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.compound(.textLink, size: .small))
    }
}

private struct VoiceMessageProgressView: View {
    let title: String
    
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ProgressView()
                Text(title).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                ProgressView()
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }
        .font(.compound.bodySM)
        .foregroundStyle(JelementStyle.Conversation.secondaryText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

private struct VoiceMessageSummaryView: View {
    let status: VoiceMessageSummaryStatus
    let playerState: AudioPlayerState
    let transcript: AudioTranscript
    let onSummarise: () -> Void
    let onCancel: () -> Void
    
    private var hasSummary: Bool {
        if case .completed = status { return true }
        return false
    }
    
    private var messageID: TimelineItemIdentifier.UniqueID? {
        guard case .timelineItemIdentifier(let itemID) = playerState.id else { return nil }
        return itemID.uniqueID
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            
            switch status {
            case .idle:
                VoiceMessageActionButton(title: UntranslatedL10n.actionSummariseWithAppleIntelligenceIos, action: onSummarise)
            case .loading:
                VoiceMessageProgressView(title: UntranslatedL10n.commonSummarisingVoiceMessageIos)
                VoiceMessageActionButton(title: L10n.actionCancel, action: onCancel)
            case .completed(let points):
                VoiceMessageMainPointsView(points: points, playerState: playerState, transcript: transcript)
                    .id(messageID)
            case .failed(let error):
                Text(error == .unsupportedLanguage
                    ? UntranslatedL10n.errorVoiceMessageSummaryLanguageIos
                    : error == .unavailable
                    ? UntranslatedL10n.errorVoiceMessageSummaryUnavailableIos
                    : UntranslatedL10n.errorVoiceMessageSummaryFailedIos)
                if error != .unsupportedLanguage {
                    VoiceMessageActionButton(title: L10n.actionRetry, action: onSummarise)
                }
            }
            
            if !hasSummary {
                VoiceMessageTranscriptView(playerState: playerState, transcript: transcript)
            }
        }
        .font(.compound.bodySM)
        .foregroundStyle(JelementStyle.Conversation.secondaryText)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VoiceMessageMainPointsView: View {
    let points: [String]
    let playerState: AudioPlayerState
    let transcript: AudioTranscript
    @State var isExpanded = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(UntranslatedL10n.commonVoiceMessageMainPointsIos)
                .font(.compound.bodyMDSemibold)
                .accessibilityAddTraits(.isHeader)
            
            ForEach(points.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if points.count > 1 {
                        Text("•").accessibilityHidden(true)
                    }
                    Text(points[index])
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.compound.bodyMD)
            }
            
            Text(UntranslatedL10n.commonVoiceMessageSummaryAttributionIos)
                .font(.compound.bodySM)
                .foregroundStyle(JelementStyle.Conversation.secondaryText)
            
            transcriptButton
            if isExpanded {
                VoiceMessageTranscriptView(playerState: playerState, transcript: transcript)
            }
        }
        .foregroundStyle(.compound.textPrimary)
    }
    
    private var transcriptButton: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(isExpanded ? UntranslatedL10n.actionHideTranscriptIos : UntranslatedL10n.actionShowTranscriptIos)
                    .font(.compound.bodySMSemibold)
                CompoundIcon(isExpanded ? \.chevronUp : \.chevronDown, size: .xSmall, relativeTo: .compound.bodySM)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.compound.textActionAccent)
            .frame(maxWidth: .infinity, minHeight: JelementStyle.minimumHitSize, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("voiceMessageTranscriptToggle")
    }
}

/// Follows the playback of the message to work out how much of its transcript has been spoken.
private struct VoiceMessageTranscriptView: View {
    @ObservedObject var playerState: AudioPlayerState
    let transcript: AudioTranscript
    
    /// The whole transcript is shown as spoken until playback begins, and whenever the words
    /// weren't timed, so that it can simply be read.
    private var spokenCharacterCount: Int {
        guard !transcript.words.isEmpty, playerState.duration > 0,
              playerState.playbackState == .playing || playerState.showProgressIndicator else {
            return transcript.text.count
        }
        return transcript.spokenCharacterCount(at: playerState.progress * playerState.duration)
    }
    
    var body: some View {
        VoiceMessageTranscriptText(text: transcript.text, spokenCharacterCount: spokenCharacterCount)
            // Redraws the transcript as each word is reached rather than on every frame of playback.
            .equatable()
    }
}

/// A transcript with the words that are still to be spoken dimmed.
private struct VoiceMessageTranscriptText: View, Equatable {
    let text: String
    let spokenCharacterCount: Int
    
    private var attributedText: AttributedString {
        let spokenEnd = text.index(text.startIndex, offsetBy: min(spokenCharacterCount, text.count))
        
        var spoken = AttributedString(text[..<spokenEnd])
        spoken.foregroundColor = .compound.textPrimary
        var unspoken = AttributedString(text[spokenEnd...])
        unspoken.foregroundColor = JelementStyle.Conversation.secondaryText
        
        return spoken + unspoken
    }
    
    var body: some View {
        Text(attributedText)
            .font(.compound.bodyLG)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }
}

nonisolated extension AudioTranscript {
    static let mockTranscript = {
        let spokenWords = [("Hi", 0.0), ("Bob,", 0.4), ("I'll", 1.0), ("be", 1.3), ("there", 1.5), ("at", 1.9),
                           ("5pm.", 2.1), ("Could", 3.2), ("you", 3.5), ("bring", 3.7), ("the", 4.1),
                           ("slides", 4.3), ("for", 4.8), ("tomorrow's", 5.0), ("meeting?", 5.7)]
        
        var text = ""
        var words: [Word] = []
        for (word, startTime) in spokenWords {
            text += text.isEmpty ? word : " \(word)"
            words.append(Word(endOffset: text.count, startTime: startTime))
        }
        
        return AudioTranscript(text: text, words: words)
    }()
}

// MARK: - Previews

struct VoiceMessageTranscriptionView_Previews: PreviewProvider, TestablePreview {
    static let transcriptionStates: [VoiceMessageTranscriptionState] = [
        .init(),
        .init(status: .loading),
        .init(status: .completed(transcript: .mockTranscript)),
        .init(status: .failed(.unsupportedLanguage)),
        .init(status: .failed(.failedTranscribing))
    ]
    
    static var previews: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(transcriptionStates.indices, id: \.self) { index in
                view(transcriptionState: transcriptionStates[index], playerState: playerState())
            }
        }
        .frame(width: 260)
        .padding()
        
        // Midway through playback, where the words still to be spoken are dimmed.
        view(transcriptionState: .init(status: .completed(transcript: .mockTranscript)),
             playerState: playerState(progress: 0.4))
            .frame(width: 260)
            .padding()
            .previewDisplayName("Playback")
    }
    
    static func view(transcriptionState: VoiceMessageTranscriptionState, playerState: AudioPlayerState) -> some View {
        VoiceMessageTranscriptionView(transcriptionState: transcriptionState,
                                      playerState: playerState) { }
    }
    
    static func playerState(progress: Double = 0) -> AudioPlayerState {
        AudioPlayerState(id: .timelineItemIdentifier(.randomEvent),
                         title: L10n.commonVoiceMessage,
                         duration: 10,
                         progress: progress)
    }
}

struct VoiceMessageSummaryView_Previews: PreviewProvider, TestablePreview {
    private static let paragraph = ["Arriving at 5pm. Please bring the slides for tomorrow’s meeting."]
    private static let points = ["Arriving at 5pm.", "Bring the slides for tomorrow’s meeting."]
    
    static var previews: some View {
        summary(.idle)
            .previewDisplayName("Summarise")
        
        summary(.loading)
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Summarising AX XL")
        
        summary(.completed(paragraph))
            .previewDisplayName("Main points")
        
        summary(.completed(points))
            .preferredColorScheme(.dark)
            .previewDisplayName("Main points dark")
        
        expanded
            .previewDisplayName("Expanded during playback")
        
        expanded
            .preferredColorScheme(.dark)
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Expanded dark AX XL")
        
        summary(.completed(paragraph))
            .dynamicTypeSize(.accessibility3)
            .previewDisplayName("Main points AX XL")
        
        summary(.failed(.unavailable))
            .previewDisplayName("Unavailable")
        
        summary(.failed(.unsupportedLanguage))
            .previewDisplayName("Unsupported language")
        
        summary(.failed(.generationFailed))
            .previewDisplayName("Generation failed")
    }
    
    private static var expanded: some View {
        VoiceMessageMainPointsView(points: paragraph,
                                   playerState: VoiceMessageTranscriptionView_Previews.playerState(progress: 0.4),
                                   transcript: .mockTranscript,
                                   isExpanded: true)
            .frame(width: 250)
            .padding()
    }
    
    private static func summary(_ status: VoiceMessageSummaryStatus) -> some View {
        VoiceMessageSummaryView(status: status,
                                playerState: VoiceMessageTranscriptionView_Previews.playerState(),
                                transcript: .mockTranscript,
                                onSummarise: { },
                                onCancel: { })
            .frame(width: 250)
            .padding()
    }
}
