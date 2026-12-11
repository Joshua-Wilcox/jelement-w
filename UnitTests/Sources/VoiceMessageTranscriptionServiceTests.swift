//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct VoiceMessageTranscriptionServiceTests {
    private static let voiceMessageURL = URL("file:///voice-message.m4a")
    private static let transcript = AudioTranscript(text: "Hi Bob, I'll be there at 5pm.")
    
    private let voiceMessageMediaManager: VoiceMessageMediaManagerMock
    private let audioFileTranscriber: AudioFileTranscriberMock
    private let service: VoiceMessageTranscriptionService
    private let source: MediaSourceProxy
    
    init() throws {
        voiceMessageMediaManager = VoiceMessageMediaManagerMock()
        voiceMessageMediaManager.loadVoiceMessageFromSourceBodyReturnValue = Self.voiceMessageURL
        
        audioFileTranscriber = AudioFileTranscriberMock()
        audioFileTranscriber.transcribeFileURLReturnValue = .success(Self.transcript)
        
        service = VoiceMessageTranscriptionService(voiceMessageMediaManager: voiceMessageMediaManager,
                                                   audioFileTranscriber: audioFileTranscriber)
        source = try MediaSourceProxy(url: .mockMXCAudio, mimeType: "audio/ogg")
    }
    
    @Test("Every transcript word reaches summarization in order, including the final deadline")
    func longTranscriptCoverage() async throws {
        let ending = "The final deadline is Friday."
        let transcript = String(repeating: "Discussion about a project. ", count: 1000) + ending
        var receivedChunks: [String] = []
        let summarizer = VoiceMessageSummarizer { text, isCombining in
            if !isCombining {
                receivedChunks.append(text)
            }
            return text.contains(ending) ? [ending] : ["Discussed the project."]
        }
        
        let points = try await summarizer.summarize(transcript)
        #expect(receivedChunks.joined(separator: " ").split(whereSeparator: \.isWhitespace) == transcript.split(whereSeparator: \.isWhitespace))
        #expect(points.contains(ending))
    }
    
    @Test("Long summaries reserve a point for every section")
    func longTranscriptSections() async throws {
        let transcript = String(repeating: "Discussion about a project. ", count: 100)
        var calls = 0
        let summarizer = VoiceMessageSummarizer { _, _ in
            calls += 1
            return (1...5).map { "Section \(calls), point \($0)" }
        }
        let points = try await summarizer.summarize(transcript)
        #expect(points == (1...5).map { "Section \($0), point 1" })
    }
    
    @Test("Context-limit errors split the input again without losing the final point")
    func summaryContextLimit() async throws {
        let text = String(repeating: "🙂", count: 40) + "!"
        let summarizer = VoiceMessageSummarizer { input, isCombining in
            if !isCombining, input.count > 20 {
                throw VoiceMessageSummaryError.contextExceeded
            }
            return input.contains("!") || input.contains("Final point") ? ["Final point"] : ["Earlier point"]
        }
        
        #expect(try await summarizer.summarize(text) == ["Final point"])
    }
    
    @Test("A failed summary can be retried without transcribing again")
    func summaryRetry() async throws {
        await service.transcribeVoiceMessage(from: source)
        let state = service.transcriptionState(for: source)
        let unavailable = deferFulfillment(state.$summaryStatus) { $0 == .failed(.unavailable) }
        state.summarize(using: .init { _, _ in throw VoiceMessageSummaryError.unavailable })
        try await unavailable.fulfill()
        
        let points = ["Arrive at 5pm."]
        let completed = deferFulfillment(state.$summaryStatus) { $0 == .completed(points) }
        state.summarize(using: .init { _, _ in points })
        try await completed.fulfill()
        
        #expect(state.status == .completed(transcript: Self.transcript))
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyCallsCount == 1)
    }
    
    @Test("A cancelled summary cannot overwrite a successful retry")
    func cancelledSummaryRetry() async throws {
        let state = VoiceMessageTranscriptionState(status: .completed(transcript: Self.transcript))
        let (started, start) = AsyncStream<Void>.makeStream()
        let (release, finish) = AsyncStream<Void>.makeStream()
        defer {
            start.finish()
            finish.finish()
        }
        let hasStarted = deferFulfillment(started, timeout: .seconds(5)) { _ in true }
        let released = deferFulfillment(release, timeout: .seconds(5)) { _ in true }
        #expect(state.summaryStatus == .idle)
        state.summarize(using: .init { _, _ in
            start.yield()
            // Simulate generation that returns a result even after cancellation.
            try? await released.fulfill()
            return ["Discarded result"]
        })
        try await hasStarted.fulfill()
        state.cancelSummary()
        
        let points = ["Keep this result"]
        let completed = deferFulfillment(state.$summaryStatus) { $0 == .completed(points) }
        state.summarize(using: .init { _, _ in points })
        finish.finish()
        try await completed.fulfill()
        #expect(state.status == .completed(transcript: Self.transcript))
    }
    
    @Test("The same media source shares one transcription state")
    func sharedSourceState() throws {
        let otherSource = try MediaSourceProxy(url: URL("mxc://matrix.org/other-voice-message"), mimeType: "audio/ogg")
        
        #expect(service.transcriptionState(for: source).status == .idle)
        #expect(service.transcriptionState(for: source) === service.transcriptionState(for: source))
        #expect(service.transcriptionState(for: source) !== service.transcriptionState(for: otherSource))
    }
    
    @Test("Transcription receives the loaded voice message file")
    func loadedVoiceMessage() async {
        await service.transcribeVoiceMessage(from: source)
        
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyReceivedArguments?.source == source)
        #expect(audioFileTranscriber.transcribeFileURLReceivedFileURL == Self.voiceMessageURL)
        #expect(service.transcriptionState(for: source).status == .completed(transcript: Self.transcript))
    }
    
    @Test("A media load failure prevents transcription and reports an error")
    func mediaLoadFailure() async {
        voiceMessageMediaManager.loadVoiceMessageFromSourceBodyThrowableError = VoiceMessageMediaManagerError.missingURL
        
        await service.transcribeVoiceMessage(from: source)
        
        #expect(!audioFileTranscriber.transcribeFileURLCalled)
        #expect(service.transcriptionState(for: source).status == .failed(.failedLoadingVoiceMessage))
    }
    
    @Test("An unsupported transcription language reports the matching error")
    func unsupportedLanguage() async {
        audioFileTranscriber.transcribeFileURLReturnValue = .failure(.unsupportedLocale)
        
        await service.transcribeVoiceMessage(from: source)
        
        #expect(service.transcriptionState(for: source).status == .failed(.unsupportedLanguage))
    }
    
    @Test("A transcription failure reports the matching error")
    func transcriptionFailure() async {
        audioFileTranscriber.transcribeFileURLReturnValue = .failure(.failedTranscribing)
        
        await service.transcribeVoiceMessage(from: source)
        
        #expect(service.transcriptionState(for: source).status == .failed(.failedTranscribing))
    }
    
    @Test("A failed transcription can be retried")
    func transcriptionRetry() async {
        audioFileTranscriber.transcribeFileURLReturnValue = .failure(.failedTranscribing)
        await service.transcribeVoiceMessage(from: source)
        
        audioFileTranscriber.transcribeFileURLReturnValue = .success(Self.transcript)
        await service.transcribeVoiceMessage(from: source)
        
        #expect(audioFileTranscriber.transcribeFileURLCallsCount == 2)
        #expect(service.transcriptionState(for: source).status == .completed(transcript: Self.transcript))
    }
    
    @Test("Repeated requests reuse a completed transcript")
    func completedTranscript() async {
        await service.transcribeVoiceMessage(from: source)
        await service.transcribeVoiceMessage(from: source)
        
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyCallsCount == 1)
        #expect(audioFileTranscriber.transcribeFileURLCallsCount == 1)
        #expect(service.transcriptionState(for: source).status == .completed(transcript: Self.transcript))
    }
    
    @Test("Concurrent requests share an in-progress transcription")
    func concurrentTranscriptionRequests() async {
        // The task only starts once the direct call suspends, by which point it should find the transcription in flight.
        let duplicateRequest = Task { await service.transcribeVoiceMessage(from: source) }
        await service.transcribeVoiceMessage(from: source)
        await duplicateRequest.value
        
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyCallsCount == 1)
        #expect(audioFileTranscriber.transcribeFileURLCallsCount == 1)
        #expect(service.transcriptionState(for: source).status == .completed(transcript: Self.transcript))
    }
    
    @Test("Transcription publishes a loading state before completion")
    func transcriptionProgress() async throws {
        let transcriptionState = service.transcriptionState(for: source)
        let deferred = deferFulfillment(transcriptionState.$status) { $0 == .loading }
        
        let transcription = Task { await service.transcribeVoiceMessage(from: source) }
        try await deferred.fulfill()
        await transcription.value
        
        #expect(transcriptionState.status == .completed(transcript: Self.transcript))
    }
}
