//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Synchronization
import Testing

struct RoomScreenViewModelTests {
    @Test("A bridged DM room header uses the contact's name and avatar until it becomes a group")
    func bridgedDMHeader() {
        let roomProxy = JoinedRoomProxyMock(.init(id: "!bridge:test", name: "Contact and bridge bot"))
        let summaries = CurrentValueSubject<[RoomSummary], Never>([])
        let provider = RoomSummaryProviderMock(.init())
        provider.roomListPublisher = summaries.asCurrentValuePublisher()
        let clientProxy = ClientProxyMock(.init())
        clientProxy.staticRoomSummaryProvider = provider
        
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                            roomProxy: roomProxy,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        #expect(viewModel.context.viewState.roomTitle == "Contact and bridge bot")
        #expect(viewModel.context.viewState.roomAvatar == roomProxy.infoPublisher.value.avatar)
        
        let contact = UserProfile(userID: "@contact:test", displayName: "Contact", avatarURL: URL(string: "mxc://test/avatar"))
        let summary = RoomSummary.mock(id: roomProxy.id, name: "Contact and bridge bot", activeMembersCount: 3)
        summaries.send([summary.applying(.direct(contact))])
        #expect(viewModel.context.viewState.roomTitle == "Contact")
        #expect(viewModel.context.viewState.roomAvatar == .heroes([contact]))
        
        summaries.send([summary.applying(.group)])
        #expect(viewModel.context.viewState.roomTitle == "Contact and bridge bot")
        #expect(viewModel.context.viewState.roomAvatar == roomProxy.infoPublisher.value.avatar)
    }
    
    struct HeaderVerification {
        private let client = ClientProxyMock(.init())
        private let summaries = CurrentValueSubject<[RoomSummary], Never>([])
        private let members = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([])
        private let changes = CurrentValueSubject<[IdentityStatusChange], Never>([])
        private let chat = RoomSummary.mock(id: "!chat:test", name: "Relay", activeMembersCount: 3)
        private let bot = RoomMemberProxyMock.mockBob
        private let peer = RoomMemberProxyMock.mockAlice
        private var viewModel: RoomScreenViewModel!
        private var context: RoomScreenViewModel.Context { viewModel.context }
        
        @Test("Only the joined bridge peer supplies the badge, even when the SDK lists the bot first", arguments: [true, false])
        mutating func bridgeMembership(rawDM: Bool) async throws {
            let contact = UserProfile(member: peer)
            summaries.send([chat.applying(.direct(contact))])
            setupViewModel(rawDM: rawDM)
            #expect(context.viewState.roomTitle == contact.displayName)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            
            let verified = deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }
            members.send([RoomMemberProxyMock.mockMe, bot, peer])
            try await verified.fulfill()
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
            #expect(client.userIdentityForFallBackToServerReceivedArguments?.fallBackToServer == rawDM)
            #expect(context.viewState.isDM == rawDM)
            
            let renamed = UserProfile(userID: peer.userID, displayName: "New name", status: .mockCall)
            summaries.send([chat.applying(.direct(renamed))])
            #expect(context.viewState.roomTitle == "New name")
            #expect(context.viewState.dmRecipientDetails.statusEmoji == renamed.status.displayed?.emoji)
            #expect(context.viewState.dmRecipientDetails.verification == .verified)
            members.send([RoomMemberProxyMock.mockMe, bot, RoomMemberProxyMock.mockInvitedAlice])
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            
            let rejoined = deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }
            members.send([RoomMemberProxyMock.mockMe, bot, peer])
            try await rejoined.fulfill()
            #expect(client.userIdentityForFallBackToServerCallsCount == 2)
            members.send([])
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
        }
        
        @Test("The conversation uses the current joined recipient’s picture and respects changes and removals")
        mutating func livePhoto() {
            let contact = UserProfile(member: peer)
            let own = RoomMemberProxyMock.mockMe
            let roster = [own, bot, peer]
            let identity = BeeperRoomPresentation.direct(contact, joinedIDs: Set(roster.map(\.userID)))
            let direct = chat.applying(identity)
            members.send(roster)
            summaries.send([direct])
            setupViewModel(rawDM: false)
            #expect(context.viewState.roomAvatar == .heroes([contact]))
            peer.avatarURL = .mockMXCVideo
            members.send(roster)
            #expect(context.viewState.roomAvatar == .heroes([contact.withAvatarURL(.mockMXCVideo)]))
            let name = LocalContactOverride(name: "P")
            summaries.send([direct.applying(name, to: contact)])
            #expect(context.viewState.roomAvatar == .heroes([name.applying(to: contact.withAvatarURL(.mockMXCVideo))]))
            peer.avatarURL = nil
            members.send(roster)
            #expect(context.viewState.roomAvatar == .heroes([name.applying(to: contact)]))
            let photo = LocalContactOverride(photo: Data([1]))
            summaries.send([direct.applying(photo, to: contact)])
            peer.avatarURL = .mockMXCImage
            members.send(roster)
            let original = contact.withAvatarURL(.mockMXCImage)
            #expect(context.viewState.roomAvatar == .heroes([photo.applying(to: original)]))
            summaries.send([direct])
            #expect(context.viewState.roomAvatar == .heroes([original]))
        }
        
        enum SummaryChange: CaseIterable {
            case group, network, missing
        }
        
        @Test("A group, unresolved bridge or missing summary clears the badge while preserving identity warnings", arguments: SummaryChange.allCases)
        mutating func lostBridgeRecipient(reason: SummaryChange) async throws {
            summaries.send([chat.applying(.direct(.init(member: peer)))])
            members.send([RoomMemberProxyMock.mockMe, peer])
            setupViewModel()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            #expect(context.viewState.footerDetails == nil)
            
            var updated = RoomSummary.mock(id: chat.id, name: chat.name, activeMembersCount: 2)
            switch reason {
            case .group:
                summaries.send([updated.applying(.group)])
            case .network:
                updated.isDM = true
                updated.network = .init(id: "bridge", name: "Relay")
                summaries.send([updated])
            case .missing:
                summaries.send([])
            }
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(context.viewState.roomTitle == chat.name)
            members.send([RoomMemberProxyMock.mockMe, bot])
            let warning = deferFulfillment(context.$viewState) { $0.footerDetails != nil }
            changes.send([.init(userId: bot.userID, changedTo: .verificationViolation)])
            let state = try await warning.fulfill()
            guard case .verificationViolation(let member, _) = state.footerDetails else {
                Issue.record("Missing verification warning")
                return
            }
            #expect(member.userID == bot.userID)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
        }
        
        @Test("A new person or an extra member removes the old bridge title and badge before the next summary", arguments: [false, true])
        mutating func changedRoster(additional: Bool) async throws {
            let own = RoomMemberProxyMock.mockMe
            let replacement = RoomMemberProxyMock.mockDan
            let ids: Set<String> = [own.userID, bot.userID, peer.userID]
            summaries.send([chat.applying(.direct(.init(member: peer), joinedIDs: ids))])
            members.send([own, bot, peer])
            setupViewModel()
            #expect(context.viewState.roomTitle == peer.displayName)
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            members.send(additional ? [own, bot, peer, replacement] : [own, replacement, peer])
            #expect(context.viewState.roomTitle == chat.name)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            members.send([own, peer, peer])
            #expect(context.viewState.roomTitle == chat.name)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
        }
        
        @Test("A service role change invalidates the contact and badge before a new summary", arguments: [false, true])
        mutating func serviceChange(bridged: Bool) async throws {
            let own = RoomMemberProxyMock.mockMe
            var summary = chat
            summary.isDM = true
            summary.isDirect = true
            summary.heroes = [.init(member: peer)]
            let profile = ElementX.UserProfile(member: peer)
            if bridged {
                summary = summary.applying(.direct(profile, joinedIDs: [own.userID, peer.userID, bot.userID]))
            }
            summaries.send([summary.applying(.init(name: "Nickname"), to: profile)])
            members.send(bridged ? [own, bot, peer] : [own, peer])
            setupViewModel()
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            #expect(context.viewState.roomTitle == "Nickname")
            peer.isServiceMember = true
            members.send([own, peer, bot])
            #expect(context.viewState.roomTitle == chat.name)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
        }
        
        @Test("An unresolved legacy portal cannot promote the remaining bot even if the SDK still treats it as a DM")
        mutating func remainingBot() async throws {
            let own = RoomMemberProxyMock.mockMe
            let ids: Set<String> = [own.userID, bot.userID, peer.userID]
            let json = """
            {"next_batch":"A","rooms":{"join":{"\(chat.id)":{"state":{"events":[
              {"type":"m.bridge","state_key":"","content":{"bridgebot":"\(bot.userID)","creator":"\(peer.userID)"}},
              {"type":"m.room.member","state_key":"\(own.userID)","content":{"membership":"join"}},
              {"type":"m.room.member","state_key":"\(bot.userID)","content":{"membership":"join"}},
              {"type":"m.room.member","state_key":"\(peer.userID)","content":{"membership":"join","displayname":"Alice"}}
            ]}}}}}
            """
            var metadata = BeeperRoomMetadata()
            let first = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
            let direct = try #require(metadata.apply(first, ownUserID: own.userID)[chat.id])
            #expect(direct.roster?.joinedIDs == ids)
            summaries.send([chat.applying(direct)])
            members.send([own, bot, peer])
            setupViewModel()
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            
            let leave = """
            {"next_batch":"B","rooms":{"join":{"\(chat.id)":{"timeline":{"events":[
              {"type":"m.room.member","state_key":"\(peer.userID)","content":{"membership":"leave"}}
            ]}}}}}
            """
            let second = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(leave.utf8))
            let unresolved = try #require(metadata.apply(second, ownUserID: own.userID)[chat.id])
            #expect(unresolved.kind == nil)
            var stale = RoomSummary.mock(id: chat.id, name: chat.name, activeMembersCount: 2)
            stale.isDirect = true
            stale.isDM = true
            stale.heroes = [.init(member: bot)]
            let updated = stale.applying(unresolved)
            #expect(!updated.isDirect && updated.isDM == false)
            members.send([own, bot])
            summaries.send([updated])
            #expect(context.viewState.roomTitle == chat.name)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
        }
        
        @Test("Ordinary Matrix DMs use the sole human peer when a functional member is present", arguments: [false, true])
        mutating func functionalMember(botFirst: Bool) async throws {
            let own = RoomMemberProxyMock.mockMe
            bot.isServiceMember = true
            var direct = chat
            direct.isDM = true
            direct.isDirect = true
            direct.heroes = [.init(member: peer)]
            summaries.send([direct])
            members.send(botFirst ? [own, bot, peer] : [own, peer, bot])
            setupViewModel()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID])
        }
        
        @Test("A verified bot loses its badge before the bridge contact's name is published")
        mutating func delayedBridgeSummary() async throws {
            members.send([RoomMemberProxyMock.mockMe, bot])
            setupViewModel()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            #expect(client.userIdentityForFallBackToServerReceivedArguments?.userID == bot.userID)
            
            let name = peer.displayName
            let updated = deferFulfillment(context.$viewState) { $0.roomTitle == name }
            summaries.send([chat.applying(.direct(.init(member: peer)))])
            let firstHeader = try await updated.fulfill()
            #expect(firstHeader.dmRecipientDetails.verification == .notVerified)
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerCallsCount == 1)
        }
        
        @Test("Switching contacts discards the previous identity result even if it arrives last")
        mutating func pendingIdentitySwitch() async throws {
            let next = RoomMemberProxyMock.mockDan
            let firstID = peer.userID
            let started = CurrentValueSubject<Bool, Never>(false)
            let release = CurrentValueSubject<Bool, Never>(false)
            let gate = Task { try await deferFulfillment(release) { $0 }.fulfill() }
            defer { release.send(true) }
            let (discarded, completion) = AsyncStream.makeStream(of: Bool.self)
            client.userIdentityForFallBackToServerClosure = { userID, _ in
                guard userID == firstID else { return .success(UserIdentityProxyMock(.init(verificationState: .verificationViolation))) }
                started.send(true)
                _ = await gate.result
                return .success(DelayedIdentity(completion: completion))
            }
            summaries.send([chat.applying(.direct(.init(member: peer)))])
            members.send([RoomMemberProxyMock.mockMe, bot, peer])
            setupViewModel()
            try await deferFulfillment(started) { $0 }.fulfill()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            
            let changed = deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verificationViolation }
            members.send([RoomMemberProxyMock.mockMe, bot, next])
            summaries.send([chat.applying(.direct(.init(member: next)))])
            try await changed.fulfill()
            #expect(context.viewState.roomTitle == next.displayName)
            let finished = deferFulfillment(discarded) { $0 }
            release.send(true)
            try await finished.fulfill()
            #expect(context.viewState.dmRecipientDetails.verification == .verificationViolation)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [firstID, next.userID])
        }
        
        @Test("A Matrix DM keeps its peer's verification through local overrides and clears it on identity lookup failure")
        mutating func matrixContactOverride() async throws {
            members.send([RoomMemberProxyMock.mockMe, peer])
            setupViewModel()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            try await deferFulfillment(context.$viewState) { $0.dmRecipientDetails.verification == .verified }.fulfill()
            
            var direct = RoomSummary.mock(id: chat.id, name: "Alice", activeMembersCount: 2)
            direct.isDM = true
            direct.isDirect = true
            direct.heroes = [.init(member: peer)]
            summaries.send([direct.applying(.init(name: "Nickname"), to: .init(member: peer))])
            #expect(context.viewState.roomTitle == "Nickname")
            #expect(context.viewState.dmRecipientDetails.verification == .verified)
            
            let warning = deferFulfillment(context.$viewState) { $0.footerDetails != nil }
            await waitForConfirmation(timeout: .seconds(5)) { [client, changes, peer] confirmation in
                client.userIdentityForFallBackToServerClosure = { _, _ in
                    confirmation()
                    return .failure(.failedRetrievingUserIdentity)
                }
                changes.send([.init(userId: peer.userID, changedTo: .pinViolation)])
            }
            try await warning.fulfill()
            #expect(context.viewState.dmRecipientDetails.verification == .notVerified)
            #expect(client.userIdentityForFallBackToServerReceivedInvocations.map { $0.userID } == [peer.userID, peer.userID])
        }
        
        private mutating func setupViewModel(rawDM: Bool = true) {
            let configuration = JoinedRoomProxyMockConfiguration(id: chat.id, name: chat.name, isDirect: rawDM, members: members.value.compactMap { $0 as? RoomMemberProxyMock })
            let room = JoinedRoomProxyMock(configuration)
            let info = RoomInfoProxyMock(configuration)
            info.isDM = rawDM
            room.infoPublisher = CurrentValueSubject(info).asCurrentValuePublisher()
            room.membersPublisher = members.asCurrentValuePublisher()
            room.identityStatusChangesPublisher = changes.asCurrentValuePublisher()
            let provider = RoomSummaryProviderMock(.init())
            provider.roomListPublisher = summaries.asCurrentValuePublisher()
            client.staticRoomSummaryProvider = provider
            client.userIdentityForFallBackToServerReturnValue = .success(UserIdentityProxyMock(.init(verificationState: .verified)))
            viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init(clientProxy: client)),
                                            roomProxy: room,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        }
        
        private final nonisolated class DelayedIdentity: UserIdentityProxyProtocol {
            let verificationState = UserIdentityVerificationState.verified
            let completion: AsyncStream<Bool>.Continuation
            
            init(completion: AsyncStream<Bool>.Continuation) {
                self.completion = completion
            }
            
            deinit {
                completion.yield(true)
                completion.finish()
            }
        }
    }
    
    @Test("The pinned events banner loads, counts pins and follows timeline updates and scrolling")
    func pinnedEventsBanner() async throws {
        var configuration = JoinedRoomProxyMockConfiguration()
        let (stream, continuation) = AsyncStream.makeStream(of: TimelineProxyProtocol.self)
        let infoSubject = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(configuration))
        let roomProxyMock = JoinedRoomProxyMock(configuration)
        // setup a way to inject the mock of the pinned events timeline
        roomProxyMock.pinnedEventsTimelineClosure = {
            guard let timeline = await stream.first() else {
                fatalError()
            }
            
            return .success(timeline)
        }
        // setup the room proxy actions publisher
        roomProxyMock.infoPublisher = infoSubject.asCurrentValuePublisher()
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        // check if in the default state is not showing but is indeed loading
        var deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.isEmpty
        }
        try await deferred.fulfill()
        #expect(viewModel.context.viewState.pinnedEventsBannerState.isLoading)
        #expect(!viewModel.context.viewState.shouldShowPinnedEventsBanner)
        
        // check if if after the pinned event ids are set the banner is still in a loading state, but is both loading and showing with a counter
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.count == 2
        }
        configuration.pinnedEventIDs = ["test1", "test2"]
        infoSubject.send(RoomInfoProxyMock(configuration))
        try await deferred.fulfill()
        #expect(viewModel.context.viewState.pinnedEventsBannerState.isLoading)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
        #expect(viewModel.context.viewState.pinnedEventsBannerState.selectedPinnedIndex == 1)
        
        // setup the loaded pinned events injection in the timeline
        let pinnedTimelineMock = TimelineProxyMock()
        let pinnedTimelineItemProviderMock = TimelineItemProviderMock()
        let providerUpdateSubject = PassthroughSubject<([TimelineItemProxy], TimelinePaginationState), Never>()
        pinnedTimelineItemProviderMock.updatePublisher = providerUpdateSubject.eraseToAnyPublisher()
        pinnedTimelineMock.timelineItemProvider = pinnedTimelineItemProviderMock
        pinnedTimelineItemProviderMock.itemProxies = [.event(.init(item: EventTimelineItem(configuration: .init(eventID: "test1")), uniqueID: .init("1"))),
                                                      .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test2")), uniqueID: .init("2")))]
        
        // check if the banner is now in a loaded state and is showing the counter
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            !viewState.pinnedEventsBannerState.isLoading
        }
        continuation.yield(pinnedTimelineMock)
        try await deferred.fulfill()
        #expect(viewModel.context.viewState.pinnedEventsBannerState.count == 2)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
        #expect(viewModel.context.viewState.pinnedEventsBannerState.selectedPinnedIndex == 1)
        
        // check if the banner is updating alongside the timeline
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.count == 3
        }
        providerUpdateSubject.send(([.event(.init(item: EventTimelineItem(configuration: .init(eventID: "test1")), uniqueID: .init("1"))),
                                     .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test2")), uniqueID: .init("2"))),
                                     .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test3")), uniqueID: .init("3")))], .initial))
        try await deferred.fulfill()
        #expect(!viewModel.context.viewState.pinnedEventsBannerState.isLoading)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
        #expect(viewModel.context.viewState.pinnedEventsBannerState.selectedPinnedIndex == 1)
        
        // check how the scrolling changes the banner visibility
        viewModel.timelineHasScrolled(direction: .top)
        #expect(!viewModel.context.viewState.shouldShowPinnedEventsBanner)
        
        viewModel.timelineHasScrolled(direction: .bottom)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
    }
    
    @Test("Tapping the pinned events banner focuses the shown pin and moves to the previous one")
    func pinnedEventsBannerSelection() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init())
        roomProxyMock.loadOrFetchEventDetailsForReturnValue = .success(TimelineEventSDKMock())
        // setup a way to inject the mock of the pinned events timeline
        let pinnedTimelineMock = TimelineProxyMock()
        let pinnedTimelineItemProviderMock = TimelineItemProviderMock()
        pinnedTimelineMock.timelineItemProvider = pinnedTimelineItemProviderMock
        pinnedTimelineItemProviderMock.updatePublisher = Empty<([TimelineItemProxy], TimelinePaginationState), Never>().eraseToAnyPublisher()
        pinnedTimelineItemProviderMock.itemProxies = [.event(.init(item: EventTimelineItem(configuration: .init(eventID: "test1")), uniqueID: .init("1"))),
                                                      .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test2")), uniqueID: .init("2"))),
                                                      .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test3")), uniqueID: .init("3")))]
        roomProxyMock.pinnedEventsTimelineReturnValue = .success(pinnedTimelineMock)
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: "test1",
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        // check if the banner is now in a loaded state and is showing the counter
        var deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            !viewState.pinnedEventsBannerState.isLoading
        }
        try await deferred.fulfill()
        #expect(viewModel.context.viewState.pinnedEventsBannerState.count == 3)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
        // And that is actually displaying the `initialSelectedPinEventID` which is gthe first one in the list
        #expect(viewModel.context.viewState.pinnedEventsBannerState.selectedPinnedIndex == 0)
        
        // check if the banner scrolls when tapping the previous pin
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.selectedPinnedIndex == 2
        }
        let deferredAction = deferFulfillment(viewModel.actions) { action in
            if case let .focusEvent(eventID) = action {
                return eventID == "test1"
            }
            return false
        }
        viewModel.context.send(viewAction: .tappedPinnedEventsBanner)
        try await deferred.fulfill()
        try await deferredAction.fulfill()
        
        // check if the banner scrolls to the specific selected pin
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.selectedPinnedIndex == 1
        }
        viewModel.setSelectedPinnedEventID("test2")
        try await deferred.fulfill()
    }
    
    @Test("Tapping a pin from a thread focuses the thread root and opens the thread on that pin")
    func pinnedEventsBannerThreadedSelection() async throws {
        let userSettings = UserSettings.mock()
        userSettings.app.threadsEnabled = true
        let userSession = UserSessionMock(.init(userSettings: userSettings))
        
        let roomProxyMock = JoinedRoomProxyMock(.init())
        let eventMock = TimelineEventSDKMock()
        eventMock.threadRootEventIdReturnValue = "thread"
        roomProxyMock.loadOrFetchEventDetailsForReturnValue = .success(eventMock)
        
        // setup a way to inject the mock of the pinned events timeline
        let pinnedTimelineMock = TimelineProxyMock()
        let pinnedTimelineItemProviderMock = TimelineItemProviderMock()
        pinnedTimelineMock.timelineItemProvider = pinnedTimelineItemProviderMock
        pinnedTimelineItemProviderMock.updatePublisher = Empty<([TimelineItemProxy], TimelinePaginationState), Never>().eraseToAnyPublisher()
        pinnedTimelineItemProviderMock.itemProxies = [.event(.init(item: EventTimelineItem(configuration: .init(eventID: "test1")), uniqueID: .init("1"))),
                                                      .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test2")), uniqueID: .init("2"))),
                                                      .event(.init(item: EventTimelineItem(configuration: .init(eventID: "test3")), uniqueID: .init("3")))]
        roomProxyMock.pinnedEventsTimelineReturnValue = .success(pinnedTimelineMock)
        
        let viewModel = RoomScreenViewModel(userSession: userSession,
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: "test1",
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        // check if the banner is now in a loaded state and is showing the counter
        var deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            !viewState.pinnedEventsBannerState.isLoading
        }
        try await deferred.fulfill()
        #expect(viewModel.context.viewState.pinnedEventsBannerState.count == 3)
        #expect(viewModel.context.viewState.shouldShowPinnedEventsBanner)
        // And that is actually displaying the `initialSelectedPinEventID` which is gthe first one in the list
        #expect(viewModel.context.viewState.pinnedEventsBannerState.selectedPinnedIndex == 0)
        
        // check if the banner scrolls when tapping the previous pin
        deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.pinnedEventsBannerState.selectedPinnedIndex == 2
        }
        let deferredAction1 = deferFulfillment(viewModel.actions) { action in
            if case let .focusEvent(threadRootEventID) = action {
                return threadRootEventID == "thread"
            }
            return false
        }
        let deferredAction2 = deferFulfillment(viewModel.actions) { action in
            if case let .displayThread(threadRootEventID, focussedEventID) = action {
                return threadRootEventID == "thread" && focussedEventID == "test1"
            }
            return false
        }
        
        viewModel.context.send(viewAction: .tappedPinnedEventsBanner)
        try await deferred.fulfill()
        try await deferredAction1.fulfill()
        try await deferredAction2.fulfill()
    }
    
    @Test("The room title, avatar and call state follow room info updates")
    func roomInfoUpdate() async throws {
        var configuration = JoinedRoomProxyMockConfiguration(id: "TestID", name: "StartingName", avatarURL: nil, hasOngoingCall: false)
        let roomProxyMock = JoinedRoomProxyMock(configuration)
        
        let powerLevelsMock = RoomPowerLevelsProxyMock(.init())
        powerLevelsMock.canOwnUserJoinCallReturnValue = false
        
        let roomInfoProxyMock = RoomInfoProxyMock(configuration)
        roomInfoProxyMock.powerLevels = powerLevelsMock
        
        let infoSubject = CurrentValueSubject<RoomInfoProxyProtocol, Never>(roomInfoProxyMock)
        roomProxyMock.infoPublisher = infoSubject.asCurrentValuePublisher()
        
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        #expect(viewModel.state.roomTitle == "StartingName")
        #expect(viewModel.state.roomAvatar == .room(id: "TestID", name: "StartingName", avatarURL: nil))
        #expect(!viewModel.state.canJoinCall)
        #expect(!viewModel.state.hasOngoingCall)
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { viewState in
            viewState.roomTitle == "NewName" &&
                viewState.roomAvatar == .room(id: "TestID", name: "NewName", avatarURL: .mockMXCAvatar) &&
                viewState.canJoinCall &&
                viewState.hasOngoingCall
        }
        
        configuration.name = "NewName"
        configuration.avatarURL = .mockMXCAvatar
        configuration.hasOngoingCall = true
        
        infoSubject.send(RoomInfoProxyMock(configuration))
        
        try await deferred.fulfill()
    }
    
    @Test("The call button hides only while a call is ongoing in this room")
    func callButtonVisibility() async throws {
        // Given a room screen with no ongoing call.
        let elementCallService = ElementCallServiceMock(.init())
        let roomProxyMock = JoinedRoomProxyMock(.init(id: "MyRoomID"))
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init(elementCallService: elementCallService)),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        #expect(viewModel.state.shouldShowCallButton)
        
        // When a call starts in this room.
        var deferred = deferFulfillment(viewModel.context.$viewState) { !$0.shouldShowCallButton }
        elementCallService.ongoingCallChanged(roomID: "MyRoomID")
        try await deferred.fulfill()
        
        // Then the call button should be hidden.
        #expect(!viewModel.state.shouldShowCallButton)
        
        // When a call starts in a different room.
        deferred = deferFulfillment(viewModel.context.$viewState) { $0.shouldShowCallButton }
        elementCallService.ongoingCallChanged(roomID: "OtherRoomID")
        try await deferred.fulfill()
        
        // Then the call button should be shown again.
        #expect(viewModel.state.shouldShowCallButton)
        
        // When the call from the other room finishes.
        let deferredFailure = deferFailure(viewModel.context.$viewState, timeout: .milliseconds(300)) { !$0.shouldShowCallButton }
        elementCallService.ongoingCallChanged(roomID: nil)
        try await deferredFailure.fulfill()
        
        // Then the call button should remain visible shown.
        #expect(viewModel.state.shouldShowCallButton)
    }
    
    @Test("Stopping the room marks it as read and fully read")
    func roomFullyRead() async {
        let expectedReceipts: [ReceiptType] = [.read, .fullyRead]
        let receivedReceipts = Mutex<[ReceiptType]>([])
        
        await waitForConfirmation("Wait for fully read", expectedCount: expectedReceipts.count) { confirm in
            let roomProxyMock = JoinedRoomProxyMock(.init(id: "MyRoomID"))
            roomProxyMock.markAsReadReceiptTypeClosure = { readReceiptType in
                receivedReceipts.withLock { $0.append(readReceiptType) }
                confirm()
                return .success(())
            }
            let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                                roomProxy: roomProxyMock,
                                                initialSelectedPinnedEventID: nil,
                                                analyticsService: AnalyticsServiceMock(.init()),
                                                userIndicatorController: UserIndicatorControllerMock())
            viewModel.stop()
        }
        
        #expect(receivedReceipts.withLock { $0 } == expectedReceipts)
    }
    
    @Test("Stopping the room closes its open media preview at once")
    func stop() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init(id: "MyRoomID"))
        roomProxyMock.markAsReadReceiptTypeReturnValue = .success(())
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        let item = FileRoomTimelineItem(id: .randomEvent,
                                        timestamp: .mock,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: .init(id: ""),
                                        content: .init(filename: "Important file.pdf",
                                                       source: try? .init(url: .mockMXCFile, mimeType: "document/pdf"),
                                                       fileSize: 2453,
                                                       thumbnailSource: nil,
                                                       contentType: .pdf))
        let timelineController = TimelineControllerMock(.init(timelineKind: .media(.mediaFilesScreen), timelineItems: [item]))
        let mediaPreviewViewModel = TimelineMediaPreviewViewModel(initialItem: item,
                                                                  timelineViewModel: TimelineViewModel.mock(timelineKind: timelineController.timelineKind,
                                                                                                            timelineController: timelineController),
                                                                  mediaProvider: MediaProviderMock(.init()),
                                                                  photoLibraryManager: PhotoLibraryManagerMock(.init()),
                                                                  userIndicatorController: UserIndicatorControllerMock(),
                                                                  appMediator: AppMediatorMock())
        viewModel.displayMediaPreview(mediaPreviewViewModel)
        
        let deferred = deferFulfillment(mediaPreviewViewModel.state.previewControllerDriver) { action in
            guard case .dismissPreview = action else { return false }
            return true
        }
        viewModel.stop()
        try await deferred.fulfill()
        
        #expect(viewModel.context.mediaPreviewViewModel == nil)
    }
    
    // MARK: - Knock Requests
    
    @Test("The knock requests banner shows unseen requests and hides once they are handled")
    func knockRequestBanner() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init(knockRequestsState: .loaded([KnockRequestProxyMock(.init(eventID: "1", userID: "@alice:matrix.org", displayName: "Alice", reason: "Hello World!")),
                                                                                   // This one should be filtered
                                                                                   KnockRequestProxyMock(.init(eventID: "2", userID: "@bob:matrix.org", isSeen: true))]),
                                                      joinRule: .knock))
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        var deferred = deferFulfillment(viewModel.context.$viewState) { state in
            state.shouldSeeKnockRequests &&
                state.unseenKnockRequests == [.init(displayName: "Alice", avatarURL: nil, userID: "@alice:matrix.org", reason: "Hello World!", eventID: "1")]
        }
        try await deferred.fulfill()
        
        let deferredAction = deferFulfillment(viewModel.actions) { $0 == .displayKnockRequests }
        viewModel.context.send(viewAction: .viewKnockRequests)
        try await deferredAction.fulfill()
        
        deferred = deferFulfillment(viewModel.context.$viewState) { state in
            state.handledEventIDs == ["1"] &&
                !state.shouldSeeKnockRequests
        }
        viewModel.context.send(viewAction: .acceptKnock(eventID: "1"))
        try await deferred.fulfill()
    }
    
    @Test("Dismissing the knock requests banner marks all its requests as seen")
    func knockRequestBannerMarkAsSeen() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init(knockRequestsState: .loaded([KnockRequestProxyMock(.init(eventID: "1", userID: "@alice:matrix.org", displayName: "Alice", reason: "Hello World!")),
                                                                                   // This one should be filtered
                                                                                   KnockRequestProxyMock(.init(eventID: "2", userID: "@bob:matrix.org"))]),
                                                      joinRule: .knock))
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        var deferred = deferFulfillment(viewModel.context.$viewState) { state in
            state.shouldSeeKnockRequests &&
                state.unseenKnockRequests == [.init(displayName: "Alice", avatarURL: nil, userID: "@alice:matrix.org", reason: "Hello World!", eventID: "1"),
                                              .init(displayName: nil, avatarURL: nil, userID: "@bob:matrix.org", reason: nil, eventID: "2")]
        }
        try await deferred.fulfill()
        
        deferred = deferFulfillment(viewModel.context.$viewState) { state in
            state.handledEventIDs == ["1", "2"] &&
                !state.shouldSeeKnockRequests
        }
        viewModel.context.send(viewAction: .dismissKnockRequests)
        try await deferred.fulfill()
    }
    
    @Test("The knock requests banner stays hidden while the requests are loading")
    func loadingKnockRequests() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init(knockRequestsState: .loading,
                                                      joinRule: .knock))
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        // Loading state just does not appear at all
        let deferred = deferFulfillment(viewModel.context.$viewState) { !$0.shouldSeeKnockRequests }
        try await deferred.fulfill()
    }
    
    @Test("The knock requests banner stays hidden when the user can't invite")
    func knockRequestsBannerWithoutInvitePermission() async throws {
        let roomProxyMock = JoinedRoomProxyMock(.init(knockRequestsState: .loaded([KnockRequestProxyMock(.init(eventID: "1", userID: "@alice:matrix.org", displayName: "Alice", reason: "Hello World!"))]),
                                                      joinRule: .knock,
                                                      powerLevelsConfiguration: .init(canUserInvite: false)))
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { state in
            state.unseenKnockRequests == [.init(displayName: "Alice", avatarURL: nil, userID: "@alice:matrix.org", reason: "Hello World!", eventID: "1")] &&
                !state.shouldSeeKnockRequests
        }
        try await deferred.fulfill()
    }
    
    @Test("The permission to send messages checks the encrypted event type in encrypted rooms", arguments: [true, false])
    func canSendMessage(isEncrypted: Bool) {
        let roomProxyMock = JoinedRoomProxyMock(.init(isEncrypted: isEncrypted))
        let powerLevelsMock = RoomPowerLevelsProxyMock(.init())
        // Matches the issue: m.room.message restricted, m.room.encrypted allowed.
        powerLevelsMock.canOwnUserSendMessageClosure = { $0 == .roomEncrypted }
        let roomInfoMock = RoomInfoProxyMock(.init(isEncrypted: isEncrypted))
        roomInfoMock.powerLevels = powerLevelsMock
        roomProxyMock.infoPublisher = CurrentValueSubject(roomInfoMock).asCurrentValuePublisher()
        
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        #expect(viewModel.context.viewState.canSendMessage == isEncrypted)
    }
    
    // MARK: - History Sharing
    
    @Test("The shared history badge shows only in encrypted rooms with shared or world readable history")
    func sharedHistoryBadge() async throws {
        var configuration = JoinedRoomProxyMockConfiguration(isEncrypted: false, historyVisibility: .joined)
        let infoSubject = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(configuration))
        let roomProxyMock = JoinedRoomProxyMock(configuration)
        
        // setup the room proxy actions publisher
        roomProxyMock.infoPublisher = infoSubject.asCurrentValuePublisher()
        let viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init()),
                                            roomProxy: roomProxyMock,
                                            initialSelectedPinnedEventID: nil,
                                            analyticsService: AnalyticsServiceMock(.init()),
                                            userIndicatorController: UserIndicatorControllerMock())
        
        let deferredInvisible = deferFailure(viewModel.context.$viewState,
                                             timeout: .milliseconds(300),
                                             message: "The icon should be hidden when the room history visibility is not .shared or .worldReadable") { viewState in
            viewState.roomHistorySharingState != nil
        }
        try await deferredInvisible.fulfill()
        
        configuration.historyVisibility = .shared
        infoSubject.send(RoomInfoProxyMock(configuration))
        let deferredInvisibleUnencrypted = deferFailure(viewModel.context.$viewState,
                                                        timeout: .milliseconds(300),
                                                        message: "The icon should not be shown when the room is unencrypted") { viewState in
            viewState.roomHistorySharingState != nil
        }
        try await deferredInvisibleUnencrypted.fulfill()
        
        configuration.isEncrypted = true
        infoSubject.send(RoomInfoProxyMock(configuration))
        let deferredShared = deferFulfillment(viewModel.context.$viewState,
                                              message: "The icon should be shown when the room history visibility is .shared") { viewState in
            viewState.roomHistorySharingState == .shared
        }
        try await deferredShared.fulfill()
        
        configuration.historyVisibility = .worldReadable
        infoSubject.send(RoomInfoProxyMock(configuration))
        let deferredWorldReadable = deferFulfillment(viewModel.context.$viewState,
                                                     message: "The icon should be shown when the room history visibility is .worldReadable") { viewState in
            viewState.roomHistorySharingState == .worldReadable
        }
        try await deferredWorldReadable.fulfill()
    }
}
