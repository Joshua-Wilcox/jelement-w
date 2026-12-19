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
        let deadline = "Friday is the final deadline."
        let transcript = String(repeating: "Discussion about a project. ", count: 1000) + ending
        var receivedChunks: [String] = []
        let summarizer = VoiceMessageSummarizer { text, isCombining in
            if !isCombining {
                receivedChunks.append(text)
            }
            return text.contains(ending) || text.contains(deadline) ? [deadline] : ["Discussed the project."]
        }
        
        let points = try await summarizer.summarize(transcript)
        #expect(receivedChunks.joined(separator: " ").split(whereSeparator: \.isWhitespace) == transcript.split(whereSeparator: \.isWhitespace))
        #expect(points.contains(deadline))
    }
    
    @Test("An indivisible source passage reports context exhaustion without a fallback", arguments: ["Do not book flights until the venue is confirmed.", String(repeating: "🙂", count: 40) + "!"])
    func summaryContextLimit(text: String) async {
        let summarizer = VoiceMessageSummarizer { _, _ in
            throw VoiceMessageSummaryError.contextExceeded
        }
        
        await #expect(throws: VoiceMessageSummaryError.contextExceeded) { try await summarizer.summarize(text) }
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
    
    @Test("A bridged voice note can retry a failed reduction using the same complete transcript")
    func bridgedSummaryRetry() async throws {
        let bridge = try MediaSourceProxy(url: URL("mxc://bridge.example.org/voice-note"), mimeType: "audio/ogg; codecs=opus")
        let state = service.transcriptionState(for: bridge)
        let transcript = AudioTranscript(text: "The ferry is delayed. " + String(repeating: "We discussed the crossing. ", count: 80) + "Please notify Jo.")
        audioFileTranscriber.transcribeFileURLReturnValue = .success(transcript)
        #expect(state.status == .idle)
        state.summarize(using: .init { _, _ in
            Issue.record("Summarisation started before transcription.")
            return []
        })
        #expect(state.summaryStatus == .idle)
        await service.transcribeVoiceMessage(from: bridge)
        #expect(state.status == .completed(transcript: transcript))
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyReceivedArguments?.source == bridge)
        
        let failed = deferFulfillment(state.$summaryStatus) { $0 == .failed(.contextExceeded) }
        state.summarize(using: .init { text, combining in
            if combining { throw VoiceMessageSummaryError.contextExceeded }
            return text.contains("Jo") ? ["Contact Jo."] : ["Ferry running late."]
        })
        #expect(state.summaryStatus == .loading)
        #expect(state.status == .completed(transcript: transcript))
        try await failed.fulfill()
        #expect(state.status == .completed(transcript: transcript))
        
        let points = ["Let Jo know the ferry is running late."]
        let completed = deferFulfillment(state.$summaryStatus) { $0 == .completed(points) }
        state.summarize(using: .init { text, combining in
            if combining {
                #expect(text == "Ferry running late.\nContact Jo.")
                return points
            }
            return text.contains("Jo") ? ["Contact Jo."] : ["Ferry running late."]
        })
        try await completed.fulfill()
        #expect(state.status == .completed(transcript: transcript))
        #expect(voiceMessageMediaManager.loadVoiceMessageFromSourceBodyCallsCount == 1)
        #expect(audioFileTranscriber.transcribeFileURLCallsCount == 1)
    }
    
    @Test("A cancelled summary cannot overwrite a successful retry")
    func cancelledSummaryRetry() async throws {
        let state = VoiceMessageTranscriptionState(status: .completed(transcript: Self.transcript))
        let (started, start) = AsyncStream<Void>.makeStream()
        let (release, finish) = AsyncStream<Void>.makeStream()
        let (returned, stale) = AsyncStream<Void>.makeStream()
        defer {
            stale.finish()
            start.finish()
            finish.finish()
        }
        let hasStarted = deferFulfillment(started, timeout: .seconds(5)) { _ in true }
        let released = deferFulfillment(release, timeout: .seconds(5)) { _ in true }
        let staleResult = deferFulfillment(returned, timeout: .seconds(5)) { _ in true }
        let gate = Task { try await released.fulfill() }
        #expect(state.summaryStatus == .idle)
        state.summarize(using: .init { _, _ in
            start.yield()
            // Simulate generation that returns a result even after cancellation.
            try? await gate.value
            stale.yield()
            return ["Discarded result"]
        })
        try await hasStarted.fulfill()
        state.cancelSummary()
        
        let points = ["Keep this result"]
        let completed = deferFulfillment(state.$summaryStatus) { $0 == .completed(points) }
        state.summarize(using: .init { _, _ in points })
        try await completed.fulfill()
        finish.yield()
        try await staleResult.fulfill()
        #expect(state.summaryStatus == .completed(points))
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
