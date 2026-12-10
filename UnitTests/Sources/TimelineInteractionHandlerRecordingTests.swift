//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct TimelineInteractionHandlerRecordingTests {
    private let handler: TimelineInteractionHandler
    private let recorderActions: PassthroughSubject<VoiceMessageRecorderAction, Never>
    private let appMediator: AppMediatorMock
    
    init() {
        let recorderActions = PassthroughSubject<VoiceMessageRecorderAction, Never>()
        let recorder = VoiceMessageRecorderMock()
        recorder.actions = recorderActions.eraseToAnyPublisher()
        recorder.isRecording = false
        let mediaPlayerProvider = MediaPlayerProviderMock()
        mediaPlayerProvider.detachAllStatesExceptClosure = { _ in }
        let appMediator = AppMediatorMock(.init())
        
        handler = TimelineInteractionHandler(roomProxy: JoinedRoomProxyMock(.init()),
                                             timelineController: TimelineControllerMock(.init()),
                                             userSession: UserSessionMock(.init()),
                                             mediaPlayerProvider: mediaPlayerProvider,
                                             voiceMessageRecorder: recorder,
                                             userIndicatorController: UserIndicatorControllerMock(),
                                             appMediator: appMediator,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             emojiProvider: EmojiProvider(userSettings: .mock()),
                                             linkMetadataProvider: LinkMetadataProvider(),
                                             timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        self.recorderActions = recorderActions
        self.appMediator = appMediator
    }
    
    @Test("Denied microphone permission releases the recording observer and restores the idle timer")
    func microphonePermissionDenied() async throws {
        #expect(!appMediator.setIdleTimerDisabledCalled)
        await handler.startRecordingVoiceMessage()
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == true)
        
        let permissionError = deferFulfillment(handler.actions) { $0.isRecordingPermissionError }
        recorderActions.send(.didFailWithError(error: .audioRecorderError(.recordPermissionNotGranted)))
        try await permissionError.fulfill()
        
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == false)
    }
    
    @Test("Recording after a failure starts with a fresh waveform and recorder state")
    func restartAfterRecordingFailure() async throws {
        let audioRecorder = AudioRecorderMock(.init())
        
        await handler.startRecordingVoiceMessage()
        let firstRecording = deferFulfillment(handler.actions.compactMap(\.recordingState)) { _ in true }
        recorderActions.send(.didStartRecording(audioRecorder: audioRecorder))
        let firstState = try await firstRecording.fulfill()
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == true)
        
        let failure = deferFulfillment(handler.actions) { $0.resetsRecordingComposer }
        recorderActions.send(.didFailWithError(error: .failedMergingSegments))
        try await failure.fulfill()
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == false)
        
        await handler.startRecordingVoiceMessage()
        let nextRecording = deferFulfillment(handler.actions.compactMap(\.recordingState)) { _ in true }
        recorderActions.send(.didStartRecording(audioRecorder: audioRecorder))
        let nextState = try await nextRecording.fulfill()
        
        #expect(nextState !== firstState)
        #expect(nextState.duration == 0)
        #expect(nextState.waveformSamples.isEmpty)
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == true)
        await handler.cancelRecordingVoiceMessage()
    }
    
    @Test("Retrying permission for a paused recording keeps its waveform and duration state")
    func resumeAfterPermissionDenied() async throws {
        let audioRecorder = AudioRecorderMock(.init())
        await handler.startRecordingVoiceMessage()
        let firstRecording = deferFulfillment(handler.actions.compactMap(\.recordingState)) { _ in true }
        recorderActions.send(.didStartRecording(audioRecorder: audioRecorder))
        let firstState = try await firstRecording.fulfill()
        
        let paused = deferFulfillment(handler.actions) { $0.previewsRecording }
        recorderActions.send(.didStopRecording(previewState: .init(id: .recorderPreview, title: "Voice message", duration: 4),
                                               url: URL("file:///synthetic-recording.m4a")))
        try await paused.fulfill()
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == false)
        
        await handler.resumeRecordingVoiceMessage()
        let permissionError = deferFulfillment(handler.actions) { $0.isRecordingPermissionError }
        recorderActions.send(.didFailWithError(error: .audioRecorderError(.recordPermissionNotGranted)))
        try await permissionError.fulfill()
        #expect(appMediator.setIdleTimerDisabledReceivedDisabled == false)
        
        await handler.resumeRecordingVoiceMessage()
        let resumed = deferFulfillment(handler.actions.compactMap(\.recordingState)) { _ in true }
        recorderActions.send(.didStartRecording(audioRecorder: audioRecorder))
        let resumedState = try await resumed.fulfill()
        #expect(resumedState === firstState)
        await handler.cancelRecordingVoiceMessage()
    }
}

// MARK: - Helpers

private extension TimelineInteractionHandlerAction {
    var recordingState: AudioRecorderState? {
        guard case .composer(action: .setMode(mode: .recordVoiceMessage(let state))) = self else { return nil }
        return state
    }
    
    var isRecordingPermissionError: Bool {
        switch self {
        case .displayAudioRecorderPermissionError:
            true
        default:
            false
        }
    }
    
    var resetsRecordingComposer: Bool {
        switch self {
        case .composer(action: .setMode(mode: .default)):
            true
        default:
            false
        }
    }
    
    var previewsRecording: Bool {
        switch self {
        case .composer(action: .setMode(mode: .previewVoiceMessage)):
            true
        default:
            false
        }
    }
}

private extension AudioRecorderMock {
    struct Configuration {
        var isRecording = false
    }
    
    convenience init(_ configuration: Configuration) {
        self.init()
        actions = Empty().eraseToAnyPublisher()
        isRecording = configuration.isRecording
    }
}
