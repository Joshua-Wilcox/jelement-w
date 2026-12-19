//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct RoomMemberDetailsViewModelTests {
    private var viewModel: RoomMemberDetailsScreenViewModelProtocol!
    private var roomMemberProxyMock: RoomMemberProxyMock!
    private let roomProxyMock = JoinedRoomProxyMock(.init(name: "", avatarURL: .mockMXCAvatar, members: []))
    private let members = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([])
    private let clientProxy = ClientProxyMock(.init())
    private let mediaProvider = MediaProviderMock(.init())
    private let indicators = UserIndicatorControllerMock()
    private var context: RoomMemberDetailsScreenViewModelType.Context {
        viewModel.context
    }
    
    @Test("The profile shows the requested room member")
    mutating func initialState() async throws {
        setupViewModel(roomMemberProxyMock: .mockAlice)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: roomMemberProxyMock))
        #expect(context.ignoreUserAlert == nil)
        #expect(context.alertInfo == nil)
    }
    
    @Test("A newer room portrait wins over a delayed initial member lookup")
    mutating func delayedMemberLookup() async throws {
        let original = RoomMemberProxyMock.mockAlice
        original.avatarURL = .mockMXCImage
        let started = CurrentValueSubject<Bool, Never>(false)
        let release = CurrentValueSubject<Bool, Never>(false)
        let gate = Task { try await deferFulfillment(release) { $0 }.fulfill() }
        defer { release.send(true) }
        roomProxyMock.getMemberUserIDClosure = { _ in
            started.send(true)
            _ = await gate.result
            return .success(original)
        }
        setupViewModel(roomMemberProxyMock: original)
        try await deferFulfillment(started) { $0 }.fulfill()
        #expect(context.viewState.memberDetails == nil)
        
        let updated = RoomMemberProxyMock.mockAlice
        updated.avatarURL = .mockMXCUserAvatar
        members.send([RoomMemberProxyMock.mockMe, updated])
        #expect(context.viewState.memberDetails?.avatarURL == .mockMXCUserAvatar)
        
        release.send(true)
        try await deferFulfillment(context.$viewState) { $0.verificationState != nil }.fulfill()
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: updated))
        #expect(roomProxyMock.getMemberUserIDCallsCount == 1)
    }
    
    @Test("Only the selected member can add, replace or clear the profile portrait without further lookups")
    mutating func memberUpdates() async throws {
        let bot = RoomMemberProxyMock.mockBob
        bot.isServiceMember = true
        bot.avatarURL = .mockMXCFile
        let own = RoomMemberProxyMock.mockMe
        clientProxy.directRoomForUserIDReturnValue = .success("direct")
        clientProxy.userIdentityForFallBackToServerReturnValue = .success(UserIdentityProxyMock(.init(verificationState: .verified)))
        setupViewModel(roomMemberProxyMock: .mockAlice)
        try await deferFulfillment(context.$viewState) { $0.verificationState == .verified }.fulfill()
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: roomMemberProxyMock))
        #expect(context.viewState.memberDetails?.avatarURL == nil)
        
        let added = RoomMemberProxyMock.mockAlice
        added.avatarURL = .mockMXCImage
        members.send([bot, own, added])
        #expect(context.viewState.memberDetails?.avatarURL == .mockMXCImage)
        members.send([bot, own, RoomMemberProxyMock.mockDan])
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: added))
        
        let changed = RoomMemberProxyMock.mockAlice
        changed.avatarURL = "mxc://matrix.org/replacement"
        members.send([bot, changed, own])
        #expect(context.viewState.memberDetails?.avatarURL == changed.avatarURL)
        members.send([bot, own, roomMemberProxyMock])
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: roomMemberProxyMock))
        #expect(context.viewState.verificationState == .verified)
        #expect(context.viewState.dmRoomID == "direct")
        #expect(!context.viewState.isOwnMemberDetails)
        #expect(roomProxyMock.getMemberUserIDReceivedInvocations == [added.userID])
        #expect(!roomProxyMock.updateMembersCalled)
        #expect(clientProxy.userIdentityForFallBackToServerCallsCount == 1)
        #expect(clientProxy.directRoomForUserIDReceivedInvocations == [added.userID])
        #expect(!clientProxy.roomForIdentifierCalled)
        #expect(!clientProxy.profileForCalled)
        #expect(!clientProxy.loadUserProfileIfNeededCalled)
        #expect(!mediaProvider.loadFileFromSourceFilenameCalled)
    }
    
    @Test("A lookup returning someone else falls back to the requested user’s profile")
    mutating func mismatchedMember() async throws {
        roomProxyMock.getMemberUserIDClosure = { _ in .success(RoomMemberProxyMock.mockMe) }
        setupViewModel(roomMemberProxyMock: .mockAlice)
        #expect(context.viewState.memberDetails == nil)
        let action = try await deferFulfillment(viewModel.actions) { _ in true }.fulfill()
        guard case .openUserProfile = action else {
            Issue.record("Expected the generic profile")
            return
        }
        #expect(context.viewState.memberDetails == nil)
        #expect(!clientProxy.directRoomForUserIDCalled)
    }
    
    @Test("Profile opens an exact SDK hero photo when the member is sparse and honours a later bridge clear")
    mutating func originalPicture() async throws {
        let member = RoomMemberProxyMock.mockAlice
        let source = UserProfile(member: member)
        var room = RoomSummary.mock(id: roomProxyMock.id, name: "Portal", activeMembersCount: 3)
        room.heroes = [UserProfile(member: RoomMemberProxyMock.mockMe), source.withAvatarURL(.mockMXCVideo)]
        var bridge = BeeperRoomPresentation.direct(source)
        let index = CurrentValueSubject<[RoomSummary], Never>([room.applying(bridge)])
        let provider = RoomSummaryProviderMock(.init())
        provider.roomListPublisher = index.asCurrentValuePublisher()
        clientProxy.staticRoomSummaryProvider = provider
        setupViewModel(roomMemberProxyMock: member)
        try await deferFulfillment(context.$viewState) { $0.memberDetails != nil }.fulfill()
        #expect(member.avatarURL == nil)
        #expect(context.viewState.memberDetails?.avatarURL == .mockMXCVideo)
        mediaProvider.loadFileFromSourceFilenameClosure = { _, _ in .success(.unmanaged(url: URL(filePath: "/portrait.jpg"))) }
        let preview = deferFulfillment(context.$viewState) { $0.bindings.mediaPreviewItem != nil }
        context.send(viewAction: .displayAvatar(.mockMXCVideo))
        try await preview.fulfill()
        #expect(mediaProvider.loadFileFromSourceFilenameReceivedArguments?.source.url == .mockMXCVideo)
        
        member.avatarURL = .mockMXCVideo
        members.send([member])
        bridge.avatarWasCleared = true
        index.send([room.applying(bridge)])
        #expect(context.mediaPreviewItem == nil)
        #expect(context.viewState.memberDetails?.avatarURL == nil)
    }
    
    @Test("Tapping the refreshed portrait opens that file and clearing it dismisses the preview")
    mutating func portraitPreview() async throws {
        setupViewModel(roomMemberProxyMock: .mockAlice)
        try await deferFulfillment(context.$viewState) { $0.memberDetails != nil }.fulfill()
        #expect(context.mediaPreviewItem == nil)
        let updated = RoomMemberProxyMock.mockAlice
        updated.avatarURL = .mockMXCImage
        updated.displayName = "Updated"
        members.send([updated])
        mediaProvider.loadFileFromSourceFilenameClosure = { _, _ in .success(.unmanaged(url: URL(filePath: "/portrait.jpg"))) }
        let preview = deferFulfillment(context.$viewState) { $0.bindings.mediaPreviewItem != nil }
        context.send(viewAction: .displayAvatar(.mockMXCImage))
        try await preview.fulfill()
        #expect(mediaProvider.loadFileFromSourceFilenameReceivedArguments?.source.url == .mockMXCImage)
        #expect(context.mediaPreviewItem?.previewItemTitle == updated.displayName)
        
        members.send([roomMemberProxyMock])
        #expect(context.mediaPreviewItem == nil)
    }
    
    @Test("A delayed preview cannot reopen after the portrait clears or the screen stops", arguments: [false, true])
    mutating func delayedPreview(stop: Bool) async throws {
        setupViewModel(roomMemberProxyMock: .mockDan)
        try await deferFulfillment(context.$viewState) { $0.verificationState != nil }.fulfill()
        #expect(context.viewState.memberDetails?.avatarURL == .mockMXCUserAvatar)
        let started = CurrentValueSubject<Bool, Never>(false)
        let release = CurrentValueSubject<Bool, Never>(false)
        let gate = Task { try await deferFulfillment(release) { $0 }.fulfill() }
        defer { release.send(true) }
        mediaProvider.loadFileFromSourceFilenameClosure = { _, _ in
            started.send(true)
            _ = await gate.result
            return .success(.unmanaged(url: URL(filePath: "/portrait.jpg")))
        }
        context.send(viewAction: .displayAvatar(.mockMXCUserAvatar))
        try await deferFulfillment(started) { $0 }.fulfill()
        #expect(context.mediaPreviewItem == nil)
        
        if stop { viewModel.stop() }
        let cleared = RoomMemberProxyMock.mockDan
        cleared.avatarURL = nil
        members.send([cleared])
        #expect(context.viewState.memberDetails?.avatarURL == (stop ? .mockMXCUserAvatar : nil))
        await waitForConfirmation(timeout: .seconds(5)) { [indicators] confirmation in
            indicators.retractIndicatorWithIdClosure = { _ in confirmation() }
            release.send(true)
        }
        #expect(context.mediaPreviewItem == nil)
    }
    
    @Test("Blocking a member updates the profile and refreshes membership")
    mutating func ignoreSuccess() async throws {
        setupViewModel(roomMemberProxyMock: .mockAlice)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        context.send(viewAction: .showIgnoreAlert)
        #expect(context.ignoreUserAlert == .init(action: .ignore))
        await waitForConfirmation(timeout: .seconds(5)) { [roomProxyMock, context] confirmation in
            roomProxyMock.updateMembersClosure = { confirmation() }
            context.send(viewAction: .ignoreConfirmed)
        }
        let deferred = deferFulfillment(context.$viewState) { state in
            state.memberDetails?.isIgnored == true
        }
        try await deferred.fulfill()
        
        let memberDetails = try #require(context.viewState.memberDetails,
                                         "Member details should be loaded at this point")
        #expect(memberDetails.isIgnored)
        #expect(!context.viewState.isProcessingIgnoreRequest)
        #expect(roomProxyMock.updateMembersCalled)
    }
    
    @Test("A failed block leaves the member unblocked and shows an error")
    mutating func ignoreFailure() async throws {
        clientProxy.ignoreUserReturnValue = .failure(.sdkError(ClientProxyMockError.generic))
        setupViewModel(roomMemberProxyMock: .mockAlice)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        context.send(viewAction: .showIgnoreAlert)
        #expect(context.ignoreUserAlert == .init(action: .ignore))
        context.send(viewAction: .ignoreConfirmed)
        let deferred = deferFulfillment(context.$viewState) { state in
            state.bindings.alertInfo != nil
        }
        try await deferred.fulfill()
        
        let memberDetails = try #require(context.viewState.memberDetails,
                                         "Member details should be loaded at this point")
        #expect(!memberDetails.isIgnored)
        #expect(context.alertInfo != nil)
        
        #expect(!roomProxyMock.updateMembersCalled)
    }
    
    @Test("Unblocking a member updates the profile and refreshes membership")
    mutating func unignoreSuccess() async throws {
        setupViewModel(roomMemberProxyMock: .mockIgnored)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        context.send(viewAction: .showUnignoreAlert)
        #expect(context.ignoreUserAlert == .init(action: .unignore))
        await waitForConfirmation(timeout: .seconds(5)) { [roomProxyMock, context] confirmation in
            roomProxyMock.updateMembersClosure = { confirmation() }
            context.send(viewAction: .unignoreConfirmed)
        }
        let deferred = deferFulfillment(context.$viewState) { state in
            state.memberDetails?.isIgnored == false
        }
        try await deferred.fulfill()
        
        let memberDetails = try #require(context.viewState.memberDetails,
                                         "Member details should be loaded at this point")
        #expect(!memberDetails.isIgnored)
        
        #expect(roomProxyMock.updateMembersCalled)
    }
    
    @Test("A failed unblock leaves the member blocked and shows an error")
    mutating func unignoreFailure() async throws {
        clientProxy.unignoreUserReturnValue = .failure(.sdkError(ClientProxyMockError.generic))
        setupViewModel(roomMemberProxyMock: .mockIgnored)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        context.send(viewAction: .showUnignoreAlert)
        #expect(context.ignoreUserAlert == .init(action: .unignore))
        context.send(viewAction: .unignoreConfirmed)
        let deferred = deferFulfillment(context.$viewState) { state in
            state.bindings.alertInfo != nil
        }
        try await deferred.fulfill()
        
        let memberDetails = try #require(context.viewState.memberDetails,
                                         "Member details should be loaded at this point")
        #expect(memberDetails.isIgnored)
        #expect(context.alertInfo != nil)
        
        #expect(!roomProxyMock.updateMembersCalled)
    }
    
    @Test("The account owner sees their own member details")
    mutating func accountOwner() async throws {
        setupViewModel(roomMemberProxyMock: .mockMe)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: roomMemberProxyMock))
        #expect(context.viewState.isOwnMemberDetails)
        #expect(context.ignoreUserAlert == nil)
        #expect(context.alertInfo == nil)
    }
    
    @Test("The profile reflects an existing block")
    mutating func ignoredUser() async throws {
        setupViewModel(roomMemberProxyMock: .mockIgnored)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        #expect(context.viewState.memberDetails == RoomMemberDetails(withProxy: roomMemberProxyMock))
        #expect(context.ignoreUserAlert == nil)
        #expect(context.alertInfo == nil)
    }
    
    // MARK: - History Sharing
    
    @Test("The invite confirmation recognises a known identity")
    mutating func inviteConfirmation() async throws {
        setupViewModel(roomMemberProxyMock: .mockBob)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        clientProxy.directRoomForUserIDReturnValue = .success(nil)
        clientProxy.userIdentityForFallBackToServerReturnValue = .success(UserIdentityProxyMock(.init(verificationState: .notVerified)))
        
        // The user identity becomes known, i.e. not unknown.
        let deferred = deferFulfillment(viewModel.context.$viewState.compactMap(\.bindings.inviteConfirmationUser)) {
            !$0.isUnknown
        }
        context.send(viewAction: .openDirectChat)
        try await deferred.fulfill()
        
        #expect(clientProxy.userIdentityForFallBackToServerCalled)
    }
    
    @Test("The invite confirmation treats a failed identity lookup as unknown")
    mutating func inviteIdentityFailure() async throws {
        setupViewModel(roomMemberProxyMock: .mockBob)
        
        let waitForMemberToLoad = deferFulfillment(context.$viewState) { $0.memberDetails != nil }
        try await waitForMemberToLoad.fulfill()
        
        clientProxy.directRoomForUserIDReturnValue = .success(nil)
        clientProxy.userIdentityForFallBackToServerReturnValue = .failure(.forbiddenAccess)
        
        let deferred = deferFulfillment(viewModel.context.$viewState.compactMap(\.bindings.inviteConfirmationUser)) {
            $0.isUnknown
        }
        context.send(viewAction: .openDirectChat)
        try await deferred.fulfill()
        
        #expect(clientProxy.userIdentityForFallBackToServerCalled)
    }
    
    // MARK: - Helpers
    
    private mutating func setupViewModel(roomMemberProxyMock: RoomMemberProxyMock) {
        self.roomMemberProxyMock = roomMemberProxyMock
        members.send([roomMemberProxyMock])
        roomProxyMock.membersPublisher = members.asCurrentValuePublisher()
        let userSession = UserSessionMock(.init(clientProxy: clientProxy))
        userSession.mediaProvider = mediaProvider
        viewModel = RoomMemberDetailsScreenViewModel(userID: roomMemberProxyMock.userID,
                                                     roomProxy: roomProxyMock,
                                                     userSession: userSession,
                                                     analytics: AnalyticsServiceMock(.init()),
                                                     userIndicatorController: indicators)
    }
}
