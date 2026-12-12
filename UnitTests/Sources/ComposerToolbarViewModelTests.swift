//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing
import WysiwygComposer

final class ComposerToolbarViewModelTests {
    private var wysiwygViewModel: WysiwygComposerViewModel!
    private var viewModel: ComposerToolbarViewModel!
    private var completionSuggestionServiceMock: CompletionSuggestionServiceMock!
    private var draftServiceMock: ComposerDraftServiceMock!
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        setupViewModel()
    }
    
    @Test("Editing focuses the composer")
    func editFocus() {
        viewModel.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)))
        #expect(viewModel.state.bindings.composerFocused)
        viewModel.process(timelineAction: .removeFocus)
        #expect(!viewModel.state.bindings.composerFocused)
    }
    
    @Test("Clearing the composer resets its mode")
    func clearComposerMode() {
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        #expect(viewModel.state.composerMode == mode)
        viewModel.process(timelineAction: .clear)
        #expect(viewModel.state.composerMode == .default)
    }
    
    @Test("The composer publishes mode changes")
    func composerModeChanges() async throws {
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        let deferred = deferFulfillment(viewModel.context.$viewState.map(\.composerMode).removeDuplicates().dropFirst()) { $0 == mode }
        viewModel.process(timelineAction: .setMode(mode: mode))
        try await deferred.fulfill()
    }
    
    @Test("The composer offers an enter key command")
    func keyCommands() {
        #expect(viewModel.context.viewState.keyCommands.count == 1)
    }
    
    @Test("Enabling rich text formatting focuses the composer")
    func enableFormatting() {
        viewModel.process(viewAction: .enableTextFormatting)
        #expect(viewModel.state.bindings.composerFocused)
    }
    
    @Test("Submitting a message keeps rich text formatting enabled")
    func sendRichText() {
        viewModel.process(viewAction: .enableTextFormatting)
        #expect(viewModel.state.bindings.composerFocused)
        viewModel.state.composerEmpty = false
        viewModel.process(viewAction: .sendMessage)
        #expect(viewModel.state.bindings.composerFormattingEnabled)
    }
    
    @Test("The link action presents a link editing alert")
    func linkAction() {
        #expect(viewModel.state.bindings.alertInfo == nil)
        viewModel.process(viewAction: .enableTextFormatting)
        viewModel.process(viewAction: .composerAction(action: .link))
        #expect(viewModel.state.bindings.alertInfo != nil)
    }
    
    @Test("The composer presents suggestions from its suggestion service")
    func initialSuggestions() {
        let suggestions: [SuggestionItem] = [.init(suggestionType: .user(.init(id: "@user_mention_1:matrix.org", displayName: "User 1", avatarURL: nil)), range: .init(), rawSuggestionText: ""),
                                             .init(suggestionType: .user(.init(id: "@user_mention_2:matrix.org", displayName: "User 2", avatarURL: nil)), range: .init(), rawSuggestionText: "")]
        let mockCompletionSuggestionService = CompletionSuggestionServiceMock(configuration: .init(suggestions: suggestions))
        
        let userSettings = UserSettings.mock()
        
        viewModel = ComposerToolbarViewModel(roomProxy: JoinedRoomProxyMock(.init()),
                                             wysiwygViewModel: wysiwygViewModel,
                                             completionSuggestionService: mockCompletionSuggestionService,
                                             mediaProvider: MediaProviderMock(.init()),
                                             mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                             userSettings: userSettings,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             composerDraftService: draftServiceMock)
        
        #expect(viewModel.state.suggestions == suggestions)
    }
    
    @Test("The composer forwards typed mention patterns")
    func suggestionPatterns() async throws {
        let deferred = deferFulfillment(wysiwygViewModel.$attributedContent) { $0.plainText == "#room-alias-test" }
        wysiwygViewModel.setMarkdownContent("@user-test")
        wysiwygViewModel.setMarkdownContent("#room-alias-test")
        try await deferred.fulfill()
        
        // The first one is nil because when initialised the view model is empty
        #expect(completionSuggestionServiceMock.setSuggestionTriggerReceivedInvocations == [nil,
                                                                                            .init(type: .user, text: "user-test", range: .init(location: 0, length: 10)),
                                                                                            .init(type: .room, text: "room-alias-test",
                                                                                                  range: .init(location: 0, length: 16))])
    }
    
    @Test("Selecting a user inserts a user mention")
    func selectUser() {
        let suggestion = SuggestionItem(suggestionType: .user(.init(id: "@test:matrix.org", displayName: "Test", avatarURL: nil)), range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        // The display name can be used for HTML injection in the rich text editor and it's useless anyway as the clients don't use it when resolving display names
        #expect(wysiwygViewModel.content.html == "<a href=\"https://matrix.to/#/@test:matrix.org\">@test:matrix.org</a> ")
    }
    
    @Test("Selecting a room inserts a room mention")
    func selectRoom() {
        let suggestion = SuggestionItem(suggestionType: .room(.init(id: "!room:matrix.org",
                                                                    canonicalAlias: "#room-alias:matrix.org",
                                                                    name: "Room",
                                                                    avatar: .room(id: "!room:matrix.org",
                                                                                  name: "Room",
                                                                                  avatarURL: nil))),
                                        range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        // The display name can be used for HTML injection in the rich text editor and it's useless anyway as the clients don't use it when resolving display names
        
        #expect(wysiwygViewModel.content.html == "<a href=\"https://matrix.to/#/%23room-alias:matrix.org\">#room-alias:matrix.org</a> ")
    }
    
    @Test("Selecting all users inserts an @room mention")
    func selectAllUsers() throws {
        let suggestion = SuggestionItem(suggestionType: .allUsers(.room(id: "", name: nil, avatarURL: nil)), range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        var string = "@room"
        try string.unicodeScalars.append(#require(UnicodeScalar(String.nbsp)))
        #expect(wysiwygViewModel.content.html == string)
    }
    
    @Test("Rich text renders a user mention as a pill")
    func richUserMention() {
        viewModel.context.send(viewAction: .composerAppeared)
        let userID = "@test:matrix.org"
        let suggestion = SuggestionItem(suggestionType: .user(.init(id: userID, displayName: "Test", avatarURL: nil)), range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        let attachment = wysiwygViewModel.textView.attributedText.attribute(.attachment, at: 0, effectiveRange: nil) as? PillTextAttachment
        #expect(attachment?.pillData?.type == .user(userID: userID))
    }
    
    @Test("Rich text renders a room mention as a pill")
    func richRoomMention() {
        viewModel.context.send(viewAction: .composerAppeared)
        let roomAlias = "#test:matrix.org"
        let suggestion = SuggestionItem(suggestionType: .room(.init(id: "room-id", canonicalAlias: roomAlias, name: "Room", avatar: .room(id: "room-id", name: "Room", avatarURL: nil))), range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        let attachment = wysiwygViewModel.textView.attributedText.attribute(.attachment, at: 0, effectiveRange: nil) as? PillTextAttachment
        #expect(attachment?.pillData?.type == .roomAlias(roomAlias))
    }
    
    @Test("Rich text renders an @room mention as a pill")
    func richAllUsersMention() {
        viewModel.context.send(viewAction: .composerAppeared)
        let suggestion = SuggestionItem(suggestionType: .allUsers(.room(id: "", name: nil, avatarURL: nil)), range: .init(), rawSuggestionText: "")
        viewModel.context.send(viewAction: .selectedSuggestion(suggestion))
        
        let attachment = wysiwygViewModel.textView.attributedText.attribute(.attachment, at: 0, effectiveRange: nil) as? PillTextAttachment
        #expect(attachment?.pillData?.type == .allUsers)
    }
    
    @Test("Sending rich text preserves intentional mentions")
    func richIntentionalMentions() async throws {
        wysiwygViewModel.setHtmlContent("""
        <p>Hello @room \
        and especially hello to <a href=\"https://matrix.to/#/@test:matrix.org\">Test</a></p>
        """)
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case let .sendMessage(_, _, _, intentionalMentions, _):
                return intentionalMentions == IntentionalMentions(userIDs: ["@test:matrix.org"], atRoom: true)
            default:
                return false
            }
        }
        viewModel.context.send(viewAction: .sendMessage)
        
        try await deferred.fulfill()
    }
    
    // MARK: - Voice messages
    
    @Test("Recording a voice message shows the send button")
    func voiceSendButton() {
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        
        #expect(viewModel.state.showSendButton)
        // Nothing has been recorded yet, so there's nothing to send.
        #expect(viewModel.state.sendButtonDisabled)
    }
    
    @Test("Sending during recording submits the voice message")
    func sendWhileRecording() async throws {
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        viewModel.state.voiceMessageHasAudio = true
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case .voiceMessage(.send):
                return true
            default:
                return false
            }
        }
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    // MARK: - Draft
    
    @Test("Saving plain text preserves the draft body")
    func savePlainDraft() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.plainText == "Hello world!")
        #expect(draft.htmlText == nil)
        #expect(draft.draftType == .newMessage)
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("Saving rich text preserves both Markdown and HTML")
    func saveRichDraft() throws {
        viewModel.context.composerFormattingEnabled = true
        wysiwygViewModel.setHtmlContent("<strong>Hello</strong> world!")
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.plainText == "__Hello__ world!")
        #expect(draft.htmlText == "<strong>Hello</strong> world!")
        #expect(draft.draftType == .newMessage)
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("Saving an edit preserves its target event")
    func saveEditDraft() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID("testID"), type: .default)))
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.plainText == "Hello world!")
        #expect(draft.htmlText == nil)
        #expect(draft.draftType == .edit(eventID: "testID"))
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("Saving a reply preserves its target event")
    func saveReplyDraft() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.process(timelineAction: .setMode(mode: .reply(eventID: "testID",
                                                                replyDetails: .loaded(sender: .init(id: ""),
                                                                                      eventID: "testID",
                                                                                      eventContent: .message(.text(.init(body: "reply text")))),
                                                                isThread: false)))
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.plainText == "Hello world!")
        #expect(draft.htmlText == nil)
        #expect(draft.draftType == .reply(eventID: "testID"))
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("An empty reply still preserves its target event")
    func saveEmptyReplyDraft() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.process(timelineAction: .setMode(mode: .reply(eventID: "testID",
                                                                replyDetails: .loaded(sender: .init(id: ""),
                                                                                      eventID: "testID",
                                                                                      eventContent: .message(.text(.init(body: "reply text")))),
                                                                isThread: false)))
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.plainText == "")
        #expect(draft.htmlText == nil)
        #expect(draft.draftType == .reply(eventID: "testID"))
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("Leaving an untouched empty composer skips the SDK write")
    func saveEmptyComposer() {
        viewModel.context.composerFormattingEnabled = false
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        #expect(!draftServiceMock.persistDraftCalled)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("A voice preview without a reply skips text-only persistence")
    func saveVoicePreviewDraft() {
        viewModel.context.composerFormattingEnabled = false
        let waveformData: [Float] = Array(repeating: 1.0, count: 1000)
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        viewModel.process(timelineAction: .setMode(mode: .previewVoiceMessage(state: AudioPlayerState(id: .recorderPreview, title: "", duration: 10.0),
                                                                              waveform: .data(waveformData),
                                                                              isUploading: false)))
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        #expect(!draftServiceMock.persistDraftCalled)
        #expect(!draftServiceMock.loadDraftCalled)
    }
    
    @Test("A missing draft leaves the composer empty")
    func missingDraft() async {
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            .success(nil)
        }
        
        await viewModel.loadDraft()
        #expect(!viewModel.context.composerFormattingEnabled)
        #expect(viewModel.state.composerEmpty)
        #expect(viewModel.state.composerMode == .default)
    }
    
    @Test("Restoring a plain draft fills the default composer")
    func restorePlainDraft() async {
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            .success(.init(plainText: "Hello world!",
                           htmlText: nil,
                           draftType: .newMessage))
        }
        await viewModel.loadDraft()
        
        #expect(!viewModel.context.composerFormattingEnabled)
        #expect(viewModel.state.composerMode == .default)
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: "Hello world!"))
    }
    
    @Test("A slow load cannot overwrite text typed after opening the composer")
    func typingDuringLoad() async throws {
        let loadGate = DraftTestGate()
        defer { loadGate.open() }
        let loadStarted = PassthroughSubject<Void, Never>()
        let deferredLoadStarted = deferFulfillment(loadStarted, timeout: .seconds(5)) { _ in true }
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            loadStarted.send(())
            _ = try? await loadGate.wait()
            return .success(.init(plainText: "Previously stored", htmlText: nil, draftType: .newMessage))
        }
        
        let load = Task { await viewModel.loadDraft() }
        try await deferredLoadStarted.fulfill()
        #expect(viewModel.context.plainComposerText.string.isEmpty)
        viewModel.context.plainComposerText = .init(string: "Newly typed")
        loadGate.open()
        await load.value
        
        #expect(viewModel.context.plainComposerText.string == "Newly typed")
    }
    
    @Test("Leaving an untouched composer during a load keeps the stored draft")
    func leaveDuringLoad() async throws {
        let loadGate = DraftTestGate()
        defer { loadGate.open() }
        let loadStarted = PassthroughSubject<Void, Never>()
        let deferredLoadStarted = deferFulfillment(loadStarted, timeout: .seconds(5)) { _ in true }
        draftServiceMock.loadDraftClosure = {
            loadStarted.send(())
            _ = try? await loadGate.wait()
            return .success(.init(plainText: "Previously stored", htmlText: nil, draftType: .newMessage))
        }
        
        viewModel.start()
        try await deferredLoadStarted.fulfill()
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.stop()
        #expect(!draftServiceMock.persistDraftCalled)
    }
    
    @Test("Only an accepted send clears the draft saved when leaving the room", arguments: [true, false])
    func leaveDuringSend(accepted: Bool) throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.context.plainComposerText = .init(string: "Waiting to send")
        let messages = collectSentMessages()
        #expect(!draftServiceMock.persistDraftCalled)
        
        viewModel.process(viewAction: .sendMessage)
        let send = try #require(messages.value.first)
        guard case .sendMessage(_, _, _, _, let complete) = send else {
            Issue.record("Expected a text send")
            return
        }
        viewModel.stop()
        #expect(draftServiceMock.persistDraftReceivedDraft?.plainText == "Waiting to send")
        
        complete(accepted)
        complete(!accepted)
        #expect(draftServiceMock.persistDraftCallsCount == 1)
        #expect(draftServiceMock.finishSendIdRestoringCallsCount == (accepted ? 1 : 0))
        #expect(viewModel.context.plainComposerText.string == (accepted ? "" : "Waiting to send"))
        if accepted {
            #expect(draftServiceMock.finishSendIdRestoringReceivedArguments?.draft == nil)
        }
    }
    
    @Test("An accepted send keeps text entered after submitting the previous message")
    func typeDuringSend() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.context.plainComposerText = .init(string: "Waiting to send")
        let messages = collectSentMessages()
        #expect(!draftServiceMock.persistDraftCalled)
        
        viewModel.process(viewAction: .sendMessage)
        let send = try #require(messages.value.first)
        guard case .sendMessage(_, _, _, _, let complete) = send else {
            Issue.record("Expected a text send")
            return
        }
        viewModel.context.plainComposerText = .init(string: "Next message")
        complete(true)
        
        #expect(viewModel.context.plainComposerText.string == "Next message")
        #expect(draftServiceMock.persistDraftReceivedDraft?.plainText == "Next message")
    }
    
    @Test("Restoring a rich draft enables formatting and restores the content")
    func restoreRichDraft() async throws {
        viewModel.context.composerFormattingEnabled = false
        #expect(wysiwygViewModel.isContentEmpty)
        
        try await confirmation { confirmation in
            draftServiceMock.loadDraftClosure = {
                defer { confirmation() }
                return .success(.init(plainText: "__Hello__ world!",
                                      htmlText: "<strong>Hello</strong> world!",
                                      draftType: .newMessage))
            }
            
            let deferred = deferFulfillment(wysiwygViewModel.$isContentEmpty) { !$0 }
            await viewModel.loadDraft()
            try await deferred.fulfill()
        }
        
        #expect(viewModel.context.composerFormattingEnabled)
        #expect(viewModel.state.composerMode == .default)
        #expect(wysiwygViewModel.content.html == "<strong>Hello</strong> world!")
        #expect(wysiwygViewModel.content.markdown == "__Hello__ world!")
        
        viewModel.process(viewAction: .composerAppeared)
        #expect(wysiwygViewModel.content.html == "<strong>Hello</strong> world!")
    }
    
    @Test("Restoring an edit draft restores its target event")
    func restoreEditDraft() async {
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            .success(.init(plainText: "Hello world!",
                           htmlText: nil,
                           draftType: .edit(eventID: "testID")))
        }
        await viewModel.loadDraft()
        
        #expect(!viewModel.context.composerFormattingEnabled)
        #expect(viewModel.state.composerMode == .edit(originalEventOrTransactionID: .eventID("testID"), type: .default))
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: "Hello world!"))
    }
    
    @Test("Restoring a reply draft resolves its target event")
    func restoreReplyDraft() async throws {
        let testEventID = "testID"
        let text = "Hello world!"
        let loadedReply = TimelineItemReplyDetails.loaded(sender: .init(id: "userID",
                                                                        displayName: "Username"),
                                                          eventID: testEventID,
                                                          eventContent: .message(.text(.init(body: "Reply text"))))
        
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            .success(.init(plainText: text,
                           htmlText: nil,
                           draftType: .reply(eventID: testEventID)))
        }
        
        let deferredReplyLoaded = deferFulfillment(viewModel.context.$viewState) {
            $0.composerMode == .reply(eventID: testEventID, replyDetails: loadedReply, isThread: true)
        }
        let replyGate = DraftTestGate()
        defer { replyGate.open() }
        draftServiceMock.getReplyEventIDClosure = { eventID in
            #expect(eventID == testEventID)
            guard await (try? replyGate.wait()) != nil else { return .failure(.failedToLoadReply) }
            return .success(.init(details: loadedReply,
                                  isThreaded: true))
        }
        await viewModel.loadDraft()
        
        #expect(!viewModel.context.composerFormattingEnabled)
        // Testing the loading state first
        #expect(viewModel.state.composerMode == .reply(eventID: testEventID,
                                                       replyDetails: .loading(eventID: testEventID),
                                                       isThread: false))
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: text))
        
        replyGate.open()
        try await deferredReplyLoaded.fulfill()
        #expect(viewModel.state.composerMode == .reply(eventID: testEventID,
                                                       replyDetails: loadedReply,
                                                       isThread: true))
    }
    
    @Test("Cancelling a reply discards the pending reply details")
    func cancelRestoredReply() async throws {
        let testEventID = "testID"
        let text = "Hello world!"
        let loadedReply = TimelineItemReplyDetails.loaded(sender: .init(id: "userID", displayName: "Username"),
                                                          eventID: testEventID,
                                                          eventContent: .message(.text(.init(body: "Reply text"))))
        
        viewModel.context.composerFormattingEnabled = false
        draftServiceMock.loadDraftClosure = {
            .success(.init(plainText: text,
                           htmlText: nil,
                           draftType: .reply(eventID: testEventID)))
        }
        
        let replyLoadedSubject = PassthroughSubject<Void, Never>()
        let deferredReplyLoaded = deferFulfillment(replyLoadedSubject) { _ in true }
        let replyGate = DraftTestGate()
        defer { replyGate.open() }
        draftServiceMock.getReplyEventIDClosure = { eventID in
            defer { replyLoadedSubject.send(()) }
            #expect(eventID == testEventID)
            guard await (try? replyGate.wait()) != nil else { return .failure(.failedToLoadReply) }
            return .success(.init(details: loadedReply,
                                  isThreaded: true))
        }
        await viewModel.loadDraft()
        
        #expect(!viewModel.context.composerFormattingEnabled)
        // Testing the loading state first
        #expect(viewModel.state.composerMode == .reply(eventID: testEventID,
                                                       replyDetails: .loading(eventID: testEventID),
                                                       isThread: false))
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: text))
        
        // Now we change the state to cancel the reply mode update
        viewModel.process(viewAction: .cancelReply)
        replyGate.open()
        try await deferredReplyLoaded.fulfill()
        #expect(viewModel.state.composerMode == .default)
    }
    
    @Test("Editing temporarily saves the current unsent message")
    func startEdit() {
        viewModel.context.composerFormattingEnabled = false
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        viewModel.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID(UUID().uuidString), type: .default)))
        
        let draft = draftServiceMock.saveVolatileDraftReceivedDraft
        #expect(draft != nil)
        #expect(draft?.plainText == "Hello world!")
        #expect(draft?.htmlText == nil)
        #expect(draft?.draftType == .newMessage)
    }
    
    @Test("Cancelling an edit restores the temporary draft")
    func cancelEdit() async {
        await waitForConfirmation("Volatile draft loaded", timeout: .seconds(5)) { confirmation in
            draftServiceMock.loadVolatileDraftClosure = {
                defer { confirmation() }
                return .init(plainText: "Hello world",
                             htmlText: nil,
                             draftType: .newMessage)
            }
            DispatchQueue.main.async {
                self.viewModel.process(viewAction: .cancelEdit)
            }
        }
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: "Hello world"))
    }
    
    @Test("Submitting an unchanged plain text edit cancels it")
    func submitUnchangedPlainEdit() {
        viewModel.context.composerFormattingEnabled = false
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "Hello world!", htmlText: nil))
        
        let sentMessages = collectSentMessages()
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentMessages.value.isEmpty)
        #expect(viewModel.state.composerMode == .default)
        #expect(viewModel.context.plainComposerText.string.isEmpty)
    }
    
    @Test("Submitting an unchanged rich text edit cancels it")
    func submitUnchangedRichEdit() {
        viewModel.context.composerFormattingEnabled = true
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "Hello **world**!", htmlText: "Hello <strong>world</strong>!"))
        viewModel.state.composerEmpty = false
        
        let sentMessages = collectSentMessages()
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentMessages.value.isEmpty)
        #expect(viewModel.state.composerMode == .default)
        #expect(wysiwygViewModel.content.markdown.isEmpty)
    }
    
    @Test("Submitting an unchanged edit restores the temporary draft")
    func submitUnchangedEditWithDraft() {
        viewModel.context.composerFormattingEnabled = false
        viewModel.context.plainComposerText = .init(string: "Work in progress")
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "Hello world!", htmlText: nil))
        draftServiceMock.loadVolatileDraftReturnValue = .init(plainText: "Work in progress", htmlText: nil, draftType: .newMessage)
        
        let sentMessages = collectSentMessages()
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentMessages.value.isEmpty)
        #expect(viewModel.state.composerMode == .default)
        #expect(viewModel.context.plainComposerText.string == "Work in progress")
        #expect(draftServiceMock.clearVolatileDraftCallsCount == 1)
    }
    
    @Test("Submitting an unchanged caption cancels the edit")
    func submitUnchangedCaption() {
        viewModel.context.composerFormattingEnabled = false
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .editCaption)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "A caption", htmlText: nil))
        
        let sentMessages = collectSentMessages()
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentMessages.value.isEmpty)
        #expect(viewModel.state.composerMode == .default)
    }
    
    @Test("Submitting a changed edit sends the new body")
    func submitChangedEdit() async throws {
        viewModel.context.composerFormattingEnabled = false
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("mock"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "Hello world!", htmlText: nil))
        viewModel.context.plainComposerText = .init(string: "Hello world, edited!")
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            guard case let .sendMessage(plainText, _, sentMode, _, _) = action else { return false }
            return plainText == "Hello world, edited!" && sentMode == mode
        }
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("Editing another message resets the original body used for comparison")
    func submitAfterChangingTarget() async throws {
        // Editing a different message must reset the remembered original content.
        viewModel.context.composerFormattingEnabled = false
        viewModel.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID("first"), type: .default)))
        viewModel.process(timelineAction: .setText(plainText: "Hello world!", htmlText: nil))
        viewModel.process(viewAction: .cancelEdit)
        
        let mode: ComposerMode = .edit(originalEventOrTransactionID: .eventID("second"), type: .default)
        viewModel.process(timelineAction: .setMode(mode: mode))
        viewModel.process(timelineAction: .setText(plainText: "Something else", htmlText: nil))
        viewModel.context.plainComposerText = .init(string: "Hello world!")
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            guard case let .sendMessage(plainText, _, sentMode, _, _) = action else { return false }
            return plainText == "Hello world!" && sentMode == mode
        }
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("Clearing the edit restores the temporary draft")
    func clearEdit() async {
        await waitForConfirmation("Volatile draft loaded and cleared", expectedCount: 2, timeout: .seconds(5)) { confirmation in
            draftServiceMock.loadVolatileDraftClosure = {
                defer { confirmation() }
                return .init(plainText: "Hello world",
                             htmlText: nil,
                             draftType: .newMessage)
            }
            draftServiceMock.clearVolatileDraftClosure = {
                confirmation()
            }
            DispatchQueue.main.async {
                self.viewModel.process(timelineAction: .clear)
            }
        }
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: "Hello world"))
    }
    
    @Test("Clearing the composer consumes its temporary draft")
    func clearWithVolatileDraft() async {
        await waitForConfirmation("Volatile draft loaded and cleared", expectedCount: 2, timeout: .seconds(5)) { confirmation in
            draftServiceMock.loadVolatileDraftClosure = {
                defer { confirmation() }
                return .init(plainText: "Hello world",
                             htmlText: nil,
                             draftType: .newMessage)
            }
            draftServiceMock.clearVolatileDraftClosure = {
                confirmation()
            }
            DispatchQueue.main.async {
                self.viewModel.process(timelineAction: .clear)
            }
        }
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: "Hello world"))
    }
    
    @Test("Restoring plain text preserves its intentional user mention")
    func plainUserMention() async throws {
        viewModel.context.composerFormattingEnabled = false
        let text = "Hello [TestName](https://matrix.to/#/@test:matrix.org)!"
        viewModel.process(timelineAction: .setText(plainText: text, htmlText: nil))
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case let .sendMessage(plainText, _, _, intentionalMentions, _):
                // As of right now the markdown loses the display name when restored
                return plainText == "Hello [@test:matrix.org](https://matrix.to/#/@test:matrix.org)!" &&
                    intentionalMentions == IntentionalMentions(userIDs: ["@test:matrix.org"], atRoom: false)
            default:
                return false
            }
        }
        
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("Restoring plain text preserves its intentional @room mention")
    func plainAllUsersMention() async throws {
        viewModel.context.composerFormattingEnabled = false
        let text = "Hello @room"
        viewModel.process(timelineAction: .setText(plainText: text, htmlText: nil))
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case let .sendMessage(plainText, _, _, intentionalMentions, _):
                return plainText == "Hello @room" &&
                    intentionalMentions == IntentionalMentions(userIDs: [], atRoom: true)
            default:
                return false
            }
        }
        
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("Restoring plain text preserves mixed user and @room mentions")
    func plainMixedMentions() async throws {
        viewModel.context.composerFormattingEnabled = false
        let text = "Hello [User1](https://matrix.to/#/@user1:matrix.org), [User2](https://matrix.to/#/@user2:matrix.org) and @room"
        viewModel.process(timelineAction: .setText(plainText: text, htmlText: nil))
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case let .sendMessage(plainText, _, _, intentionalMentions, _):
                // As of right now the markdown loses the display name when restored
                return plainText == "Hello [@user1:matrix.org](https://matrix.to/#/@user1:matrix.org), [@user2:matrix.org](https://matrix.to/#/@user2:matrix.org) and @room" &&
                    intentionalMentions == IntentionalMentions(userIDs: ["@user1:matrix.org", "@user2:matrix.org"], atRoom: true)
            default:
                return false
            }
        }
        
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("A user ID containing room stays a user mention")
    func userIDContainingRoom() async throws {
        viewModel.context.composerFormattingEnabled = false
        let text = "Hello [User1](https://matrix.to/#/@roomuser:matrix.org)"
        viewModel.process(timelineAction: .setText(plainText: text, htmlText: nil))
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            switch action {
            case let .sendMessage(plainText, _, _, intentionalMentions, _):
                // As of right now the markdown loses the display name when restored
                return plainText == "Hello [@roomuser:matrix.org](https://matrix.to/#/@roomuser:matrix.org)" &&
                    intentionalMentions == IntentionalMentions(userIDs: ["@roomuser:matrix.org"], atRoom: false)
            default:
                return false
            }
        }
        
        viewModel.process(viewAction: .sendMessage)
        try await deferred.fulfill()
    }
    
    @Test("Shared text takes precedence over the stored draft")
    func sharedText() async {
        let sharedText = "Some shared text"
        var draftLoadCalled = false
        setupViewModel(initialText: sharedText) {
            draftLoadCalled = true
            return .success(.init(plainText: "Hello world!",
                                  htmlText: nil,
                                  draftType: .newMessage))
        }
        viewModel.context.composerFormattingEnabled = false
        await viewModel.loadDraft()
        
        #expect(draftLoadCalled)
        #expect(!viewModel.context.composerFormattingEnabled)
        #expect(viewModel.state.composerMode == .default)
        #expect(viewModel.context.plainComposerText == NSAttributedString(string: sharedText))
    }
    
    // MARK: - Identity Violation
    
    @Test("A verification violation disables sending")
    func verificationViolation() async throws {
        let mockCompletionSuggestionService = CompletionSuggestionServiceMock(configuration: .init())
        
        let roomProxyMock = JoinedRoomProxyMock(.init(name: "Test"))
        
        let roomMemberProxyMock = RoomMemberProxyMock(with: .init(userID: "@alice:localhost", membership: .join))
        roomProxyMock.getMemberUserIDClosure = { _ in
            .success(roomMemberProxyMock)
        }
        
        let mockSubject = CurrentValueSubject<[IdentityStatusChange], Never>([])
        roomProxyMock.identityStatusChangesPublisher = mockSubject.asCurrentValuePublisher()
        
        let userSettings = UserSettings.mock()
        
        viewModel = ComposerToolbarViewModel(roomProxy: roomProxyMock,
                                             wysiwygViewModel: wysiwygViewModel,
                                             completionSuggestionService: mockCompletionSuggestionService,
                                             mediaProvider: MediaProviderMock(.init()),
                                             mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                             userSettings: userSettings,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             composerDraftService: draftServiceMock)
        
        var fulfillment = deferFulfillment(viewModel.context.$viewState, message: "Composer is disabled") { $0.canSend == false }
        mockSubject.send([IdentityStatusChange(userId: "@alice:localhost", changedTo: .verificationViolation)])
        try await fulfillment.fulfill()
        
        fulfillment = deferFulfillment(viewModel.context.$viewState, message: "Composer is enabled") { $0.canSend == true }
        mockSubject.send([IdentityStatusChange(userId: "@alice:localhost", changedTo: .pinned)])
        try await fulfillment.fulfill()
    }
    
    @Test("The composer tracks multiple verification violations")
    func multipleViolations() async throws {
        let mockCompletionSuggestionService = CompletionSuggestionServiceMock(configuration: .init())
        
        let roomProxyMock = JoinedRoomProxyMock(.init(name: "Test"))
        
        let aliceRoomMemberProxyMock = RoomMemberProxyMock(with: .init(userID: "@alice:localhost", membership: .join))
        let bobRoomMemberProxyMock = RoomMemberProxyMock(with: .init(userID: "@bob:localhost", membership: .join))
        
        roomProxyMock.getMemberUserIDClosure = { userId in
            if userId == "@alice:localhost" {
                return .success(aliceRoomMemberProxyMock)
            } else if userId == "@bob:localhost" {
                return .success(bobRoomMemberProxyMock)
            } else {
                return .failure(.sdkError(ClientProxyMockError.generic))
            }
        }
        
        let mockSubject = CurrentValueSubject<[IdentityStatusChange], Never>([])
        
        roomProxyMock.identityStatusChangesPublisher = mockSubject.asCurrentValuePublisher()
        
        let userSettings = UserSettings.mock()
        
        viewModel = ComposerToolbarViewModel(roomProxy: roomProxyMock,
                                             wysiwygViewModel: wysiwygViewModel,
                                             completionSuggestionService: mockCompletionSuggestionService,
                                             mediaProvider: MediaProviderMock(.init()),
                                             mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                             userSettings: userSettings,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             composerDraftService: draftServiceMock)
        
        var fulfillment = deferFulfillment(viewModel.context.$viewState, message: "Composer is disabled") { $0.canSend == false }
        mockSubject.send([
            IdentityStatusChange(userId: "@alice:localhost", changedTo: .verificationViolation),
            IdentityStatusChange(userId: "@bob:localhost", changedTo: .verificationViolation)
        ])
        try await fulfillment.fulfill()
        
        // There are 2 violations, ensure that resolving the first one is not enough.
        let failure = deferFailure(viewModel.context.$viewState, timeout: .milliseconds(300), message: "Composer should still be disabled") { $0.canSend == true }
        mockSubject.send([IdentityStatusChange(userId: "@alice:localhost", changedTo: .pinned)])
        try await failure.fulfill()
        
        fulfillment = deferFulfillment(viewModel.context.$viewState, message: "Composer is now enabled") { $0.canSend == true }
        mockSubject.send([IdentityStatusChange(userId: "@bob:localhost", changedTo: .pinned)])
        try await fulfillment.fulfill()
    }
    
    @Test("An identity pin violation keeps the composer available")
    func pinViolation() async throws {
        let mockCompletionSuggestionService = CompletionSuggestionServiceMock(configuration: .init())
        
        let roomProxyMock = JoinedRoomProxyMock(.init(name: "Test"))
        let roomMemberProxyMock = RoomMemberProxyMock(with: .init(userID: "@alice:localhost", membership: .join))
        
        roomProxyMock.getMemberUserIDClosure = { _ in
            .success(roomMemberProxyMock)
        }
        
        roomProxyMock.identityStatusChangesPublisher = CurrentValueSubject([IdentityStatusChange(userId: "@alice:localhost", changedTo: .pinViolation)]).asCurrentValuePublisher()
        let userSettings = UserSettings.mock()
        
        viewModel = ComposerToolbarViewModel(roomProxy: roomProxyMock,
                                             wysiwygViewModel: wysiwygViewModel,
                                             completionSuggestionService: mockCompletionSuggestionService,
                                             mediaProvider: MediaProviderMock(.init()),
                                             mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                             userSettings: userSettings,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             composerDraftService: draftServiceMock)
        
        let deferred = deferFulfillment(viewModel.context.$viewState, message: "Composer should be enabled") { $0.canSend == true }
        try await deferred.fulfill()
    }
    
    // MARK: - Voice message replies
    
    @Test("A sent voice reply preserves its target event")
    func sendVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        viewModel.process(timelineAction: .setMode(mode: voicePreviewMode(isUploading: false)))
        
        var sentReplyEventID: String?
        viewModel.actions
            .sink { action in
                if case .voiceMessage(.send(let inReplyToEventID)) = action {
                    sentReplyEventID = inReplyToEventID
                }
            }
            .store(in: &cancellables)
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentReplyEventID == "testID")
    }
    
    @Test("Discarding a recording restores the text reply")
    func discardVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        #expect(viewModel.state.voiceMessageReply == replyMode.reply)
        
        viewModel.process(timelineAction: .setMode(mode: .default))
        #expect(viewModel.state.composerMode == replyMode)
        #expect(viewModel.state.voiceMessageReply == nil)
    }
    
    @Test("Clearing a sent voice reply resets the composer")
    func completeVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        viewModel.process(timelineAction: .setMode(mode: voicePreviewMode(isUploading: true)))
        
        viewModel.process(timelineAction: .setMode(mode: .default))
        #expect(viewModel.state.composerMode == .default)
        #expect(viewModel.state.voiceMessageReply == nil)
    }
    
    @Test("Cancelling the reply leaves the voice message intact")
    func cancelVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        let recordMode = ComposerMode.recordVoiceMessage(state: AudioRecorderState())
        viewModel.process(timelineAction: .setMode(mode: recordMode))
        
        viewModel.process(viewAction: .cancelReply)
        #expect(viewModel.state.composerMode == recordMode)
        #expect(viewModel.state.voiceMessageReply == nil)
    }
    
    @Test("Changing the reply target leaves the voice message intact")
    func changeVoiceReplyTarget() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        let previewMode = voicePreviewMode(isUploading: false)
        viewModel.process(timelineAction: .setMode(mode: previewMode))
        
        let otherReplyMode = ComposerMode.reply(eventID: "otherID", replyDetails: .loading(eventID: "otherID"), isThread: false)
        viewModel.process(timelineAction: .setMode(mode: otherReplyMode))
        #expect(viewModel.state.composerMode == previewMode)
        #expect(viewModel.state.voiceMessageReply == otherReplyMode.reply)
    }
    
    @Test("Editing during a voice reply drops the old reply target")
    func editDuringVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        
        viewModel.process(timelineAction: .setMode(mode: .edit(originalEventOrTransactionID: .eventID("editID"), type: .default)))
        #expect(viewModel.state.voiceMessageReply == nil)
    }
    
    @Test("Discarding a voice reply restores the reply without focusing the composer")
    func discardUnfocusedVoiceReply() {
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        viewModel.context.composerFocused = false
        
        viewModel.process(timelineAction: .setMode(mode: .default))
        #expect(viewModel.state.composerMode == replyMode)
        #expect(!viewModel.context.composerFocused)
    }
    
    @Test("Reply details can finish restoring during recording")
    func recordWhileRestoringReply() async throws {
        let loadedReply = TimelineItemReplyDetails.loaded(sender: .init(id: "userID"),
                                                          eventID: "testID",
                                                          eventContent: .message(.text(.init(body: "Reply text"))))
        draftServiceMock.loadDraftClosure = {
            .success(.init(plainText: "", htmlText: nil, draftType: .reply(eventID: "testID")))
        }
        let replyGate = DraftTestGate()
        defer { replyGate.open() }
        draftServiceMock.getReplyEventIDClosure = { _ in
            guard await (try? replyGate.wait()) != nil else { return .failure(.failedToLoadReply) }
            return .success(.init(details: loadedReply, isThreaded: false))
        }
        await viewModel.loadDraft()
        
        let recordMode = ComposerMode.recordVoiceMessage(state: AudioRecorderState())
        let deferredReplyLoaded = deferFulfillment(viewModel.context.$viewState) {
            $0.voiceMessageReply == .init(eventID: "testID", replyDetails: loadedReply, isThread: false)
        }
        viewModel.process(timelineAction: .setMode(mode: recordMode))
        
        replyGate.open()
        try await deferredReplyLoaded.fulfill()
        #expect(viewModel.state.composerMode == recordMode)
    }
    
    @Test("Saving while recording preserves the reply target")
    func saveVoiceReplyDraft() throws {
        viewModel.context.composerFormattingEnabled = false
        viewModel.process(timelineAction: .setMode(mode: replyMode))
        viewModel.process(timelineAction: .setMode(mode: .recordVoiceMessage(state: AudioRecorderState())))
        
        #expect(!draftServiceMock.persistDraftCalled)
        viewModel.saveDraft()
        
        let draft = try #require(draftServiceMock.persistDraftReceivedDraft)
        #expect(draft.draftType == .reply(eventID: "testID"))
    }
    
    // MARK: - Helpers
    
    private let replyMode = ComposerMode.reply(eventID: "testID",
                                               replyDetails: .loaded(sender: .init(id: ""),
                                                                     eventID: "testID",
                                                                     eventContent: .message(.text(.init(body: "reply text")))),
                                               isThread: false)
    
    private func voicePreviewMode(isUploading: Bool) -> ComposerMode {
        .previewVoiceMessage(state: AudioPlayerState(id: .recorderPreview, title: L10n.commonVoiceMessage, duration: 10.0),
                             waveform: .data([1.0]),
                             isUploading: isUploading)
    }
    
    private func collectSentMessages() -> CurrentValueSubject<[ComposerToolbarViewModelAction], Never> {
        let subject = CurrentValueSubject<[ComposerToolbarViewModelAction], Never>([])
        viewModel.actions
            .filter { action in
                guard case .sendMessage = action else { return false }
                return true
            }
            .sink { subject.value.append($0) }
            .store(in: &cancellables)
        return subject
    }
    
    private func setupViewModel(initialText: String? = nil, loadDraftClosure: (() async -> Result<ComposerDraftProxy?, ComposerDraftServiceError>)? = nil) {
        wysiwygViewModel = WysiwygComposerViewModel()
        completionSuggestionServiceMock = CompletionSuggestionServiceMock(configuration: .init())
        draftServiceMock = ComposerDraftServiceMock(.init())
        if let loadDraftClosure {
            draftServiceMock.loadDraftClosure = loadDraftClosure
        }
        
        let userSettings = UserSettings.mock()
        
        viewModel = ComposerToolbarViewModel(initialText: initialText,
                                             roomProxy: JoinedRoomProxyMock(.init()),
                                             wysiwygViewModel: wysiwygViewModel,
                                             completionSuggestionService: completionSuggestionServiceMock,
                                             mediaProvider: MediaProviderMock(.init()),
                                             mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                             userSettings: userSettings,
                                             analyticsService: AnalyticsServiceMock(.init()),
                                             composerDraftService: draftServiceMock)
        viewModel.context.composerFormattingEnabled = true
    }
}
