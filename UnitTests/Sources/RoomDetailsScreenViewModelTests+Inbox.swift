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

extension RoomDetailsScreenViewModelTests {
    struct Inbox {
        private let room = JoinedRoomProxyMock(.init(id: "chat"))
        private let settings = UserSettings.mock()
        private let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat")))
        private let membersSubject = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([])
        private let summaryList = CurrentValueSubject<[RoomSummary], Never>([])
        private let timeout = Timeout()
        private let notifications = NotificationSettingsProxyMock(with: .init())
        private var client: ClientProxyMock!
        private var viewModel: RoomDetailsScreenViewModel!
        private var context: RoomDetailsScreenViewModel.Context { viewModel.context }
        
        @Test("Archive and priority actions follow account capabilities and the room network comes from its summary")
        mutating func capabilities() {
            var chat = RoomSummary.mock(id: "chat", name: "Group")
            chat.network = .init(id: "network", name: "Relay")
            setupViewModel(summaries: [chat], lowPriorityEnabled: false)
            #expect(context.viewState.network == chat.network)
            #expect(context.viewState.isArchived == nil)
            #expect(context.viewState.actionCount == 2)
            context.send(viewAction: .archive(restore: false))
            context.send(viewAction: .setLowPriority(true))
            #expect(!context.viewState.inboxBusy)
            settings.app.lowPriorityFilterEnabled = true
            #expect(context.viewState.actionCount == 3)
        }
        
        @Test("Search requires a joined conversation when the shortcut is tapped")
        mutating func searchMembership() {
            setupViewModel()
            var actions = [RoomDetailsScreenViewModelAction]()
            let subscription = viewModel.actions.sink { actions.append($0) }
            defer { subscription.cancel() }
            #expect(actions.isEmpty)
            #expect(context.alertInfo == nil)
            context.send(viewAction: .searchChat)
            #expect(actions == [.displayRoomSearch])
            var left = JoinedRoomProxyMockConfiguration(id: "chat")
            left.membership = .left
            info.send(RoomInfoProxyMock(left))
            context.send(viewAction: .searchChat)
            #expect(actions == [.displayRoomSearch])
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomSearchErrorIos)
        }
        
        @Test("Chat Info reads the cached pin count, coalesces taps and recovers after a failed open")
        mutating func pinnedMessages() async throws {
            let updated = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", pinnedEventIDs: ["$one", "$two"]))
            info.send(updated)
            setupViewModel()
            #expect(context.viewState.pinnedEventCount == 2)
            #expect(!room.pinnedEventsTimelineCalled)
            let error = deferFulfillment(context.observe(\.alertInfo)) { $0 != nil }
            context.send(viewAction: .processTapPinnedEvents)
            context.send(viewAction: .processTapPinnedEvents)
            try await error.fulfill()
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomDetailsErrorPinsIos)
            #expect(room.pinnedEventsTimelineCallsCount == 1)
            #expect(!context.viewState.openingPins)
            context.alertInfo = nil
            room.pinnedEventsTimelineReturnValue = .success(TimelineProxyMock(.init()))
            let action = deferFulfillment(viewModel.actions) { $0 == .displayPinnedEventsTimeline }
            context.send(viewAction: .processTapPinnedEvents)
            try await action.fulfill()
            #expect(!context.viewState.openingPins)
            #expect(room.pinnedEventsTimelineCallsCount == 2)
            let cleared = deferFulfillment(context.observe(\.viewState.pinnedEventCount)) { $0 == 0 }
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat")))
            try await cleared.fulfill()
        }
        
        @Test("Chat Info label edits are idempotent and follow other windows")
        mutating func editLabels() throws {
            let store = InboxLabelStore.inMemory()
            let label = InboxLabel(name: "Weekend", roomIDs: ["another"])
            try store.save(label)
            setupViewModel(labels: store)
            #expect(context.viewState.selectedLabels.isEmpty)
            context.send(viewAction: .setLabel(label.id, included: true))
            context.send(viewAction: .setLabel(label.id, included: true))
            #expect(context.viewState.selectedLabels.map(\.id) == [label.id])
            #expect(store.labelsPublisher.value.first?.roomIDs == ["chat", "another"])
            try store.toggle(roomID: "chat", labelID: label.id)
            #expect(context.viewState.selectedLabels.isEmpty)
            context.send(viewAction: .setLabel(label.id, included: false))
            #expect(store.labelsPublisher.value.first?.roomIDs == ["another"])
        }
        
        @Test("A label removed while the edit menu is open cannot be resurrected")
        mutating func deletedLabel() throws {
            let store = InboxLabelStore.inMemory()
            let label = InboxLabel(name: "Outings", roomIDs: ["chat"])
            try store.save(label)
            setupViewModel(labels: store)
            try store.delete(label)
            context.send(viewAction: .setLabel(label.id, included: true))
            #expect(context.viewState.labels.isEmpty)
            #expect(context.viewState.bindings.alertInfo != nil)
        }
        
        @Test("Archive waits for the service snapshot and rejects duplicate or stale taps")
        mutating func archive() async throws {
            var writes = [String]()
            let service = BeeperInboxServiceMock(.init { action, id in
                #expect(action == .archive)
                writes.append(id)
                return .success(())
            })
            setupViewModel(service: service)
            #expect(context.viewState.actionCount == 4)
            #expect(context.viewState.isArchived == false)
            context.send(viewAction: .archive(restore: false))
            #expect(context.viewState.writingInbox)
            context.send(viewAction: .archive(restore: false))
            let finished = deferFulfillment(context.observe(\.viewState.writingInbox)) { !$0 }
            try await finished.fulfill()
            #expect(writes == ["chat"])
            #expect(context.viewState.isArchived == false)
            service.snapshots.send(.init(archivedRoomIDs: ["chat"]))
            #expect(context.viewState.isArchived == true)
            context.send(viewAction: .archive(restore: false))
            #expect(!context.viewState.writingInbox)
        }
        
        @Test("A failed restore preserves the archived state and explains the permission error")
        mutating func restoreFailure() async throws {
            let service = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["chat"])) { action, id in
                #expect(action == .restore)
                #expect(id == "chat")
                return .failure(.permissionDenied)
            })
            setupViewModel(service: service)
            #expect(context.viewState.isArchived == true)
            #expect(context.alertInfo == nil)
            let failure = deferFulfillment(context.observe(\.alertInfo)) { $0 != nil }
            context.send(viewAction: .archive(restore: true))
            try await failure.fulfill()
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistArchivePermissionIos)
            #expect(context.viewState.isArchived == true)
            #expect(!context.viewState.inboxBusy)
        }
        
        @Test("Priority blocks conflicting writes until both priority and favourite have synced")
        mutating func priorityEcho() async throws {
            let initial = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            initial.isFavourite = true
            info.send(initial)
            setupViewModel(service: BeeperInboxServiceMock(.init()))
            #expect(context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            let pending = deferFulfillment(context.observe(\.viewState.awaitingTagSync)) { $0 }
            context.send(viewAction: .setLowPriority(true))
            context.send(viewAction: .toggleFavourite(isFavourite: false))
            try await pending.fulfill()
            #expect(room.setLowPriorityReceivedInvocations == [true])
            #expect(!context.viewState.isLowPriority)
            
            let partial = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            partial.isFavourite = true
            partial.isLowPriority = true
            let received = deferFulfillment(context.observe(\.viewState.isLowPriority)) { $0 }
            info.send(partial)
            try await received.fulfill()
            #expect(context.viewState.awaitingTagSync)
            context.send(viewAction: .archive(restore: false))
            context.send(viewAction: .toggleFavourite(isFavourite: false))
            #expect(context.viewState.writingArchive)
            #expect(!context.viewState.writingTag)
            
            let confirmed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            confirmed.isLowPriority = true
            let finished = deferFulfillment(context.observe(\.viewState.inboxBusy)) { !$0 }
            info.send(confirmed)
            try await finished.fulfill()
            #expect(!context.isFavourite)
            #expect(room.flagAsFavouriteCallsCount == 0)
        }
        
        @Test("Favouriting a low priority chat waits for the server to clear low priority")
        mutating func favouriteEcho() async throws {
            let initial = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            initial.isLowPriority = true
            info.send(initial)
            setupViewModel()
            #expect(!context.isFavourite)
            #expect(context.viewState.isLowPriority)
            let pending = deferFulfillment(context.observe(\.viewState.awaitingTagSync)) { $0 }
            context.send(viewAction: .toggleFavourite(isFavourite: true))
            try await pending.fulfill()
            #expect(room.flagAsFavouriteReceivedInvocations == [true])
            #expect(!context.isFavourite)
            context.send(viewAction: .setLowPriority(false))
            #expect(!context.viewState.writingInbox)
            
            let confirmed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            confirmed.isFavourite = true
            let finished = deferFulfillment(context.observe(\.viewState.inboxBusy)) { !$0 }
            info.send(confirmed)
            try await finished.fulfill()
            #expect(context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(room.setLowPriorityCallsCount == 0)
        }
        
        @Test("Favourite and priority failures keep confirmed tags and allow another attempt", arguments: [true, false])
        mutating func tagFailure(favourite: Bool) async throws {
            setupViewModel()
            room.flagAsFavouriteReturnValue = .failure(.eventNotFound)
            room.setLowPriorityReturnValue = .failure(.eventNotFound)
            #expect(!context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(context.alertInfo == nil)
            let failure = deferFulfillment(context.observe(\.alertInfo)) { $0 != nil }
            context.send(viewAction: favourite ? .toggleFavourite(isFavourite: true) : .setLowPriority(true))
            try await failure.fulfill()
            #expect(context.alertInfo?.message == UntranslatedL10n.screenRoomlistErrorUpdateChat)
            #expect(!context.isFavourite)
            #expect(!context.viewState.isLowPriority)
            #expect(!context.viewState.inboxBusy)
        }
        
        @Test("Bridge actions use the joined peer even when the bot comes first", arguments: [true, false])
        mutating func bridgeRecipient(rawDM: Bool) async throws {
            let peer = RoomMemberProxyMock.mockDan
            let bot = RoomMemberProxyMock.mockBob
            let members: [RoomMemberProxyMock] = [.mockMe, bot, peer]
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: rawDM, members: members))
            initial.isDM = rawDM
            info.send(initial)
            let chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: 3)
            setupViewModel(summaries: [chat.applying(.direct(.init(userID: peer.userID, displayName: "Contact")))], members: members)
            #expect(context.viewState.contactName == "Contact")
            #expect(context.viewState.dmRecipientInfo?.member.id == peer.userID)
            #expect(context.viewState.dmRecipientInfo?.verificationState == nil)
            #expect(context.viewState.showsPeople)
            #expect(!context.viewState.hasMemberIdentityVerificationStateViolations)
            let botID = bot.userID
            client.userIdentityForFallBackToServerClosure = { id, _ in
                .success(UserIdentityProxyMock(.init(verificationState: id == botID ? .verificationViolation : .verified)))
            }
            try await deferFulfillment(context.observe(\.viewState.hasMemberIdentityVerificationStateViolations)) { $0 }.fulfill()
            #expect(context.viewState.dmRecipientInfo?.verificationState == .verified)
            let lookups = client.userIdentityForFallBackToServerReceivedInvocations.filter(\.fallBackToServer)
            #expect(!lookups.isEmpty)
            #expect(lookups.allSatisfy { $0.userID == peer.userID })
            let link = try #require(peer.permalink)
            #expect(context.viewState.shortcuts.contains(.share(link: link)))
            var actions = [RoomDetailsScreenViewModelAction]()
            let subscription = viewModel.actions.sink { actions.append($0) }
            defer { subscription.cancel() }
            context.send(viewAction: .processTapRecipientProfile)
            context.send(viewAction: .processTapInvite)
            #expect(actions == [.requestRecipientDetailsPresentation(userID: peer.userID),
                                .requestInviteToNewRoomPresentation(selectedInvitee: .init(member: peer))])
            #expect(client.ignoreUserReceivedUserID == nil)
            let ignored = deferFulfillment(context.observe(\.viewState.dmRecipientInfo?.member.isIgnored)) { $0 == true }
            context.send(viewAction: .ignoreConfirmed)
            try await ignored.fulfill()
            #expect(client.ignoreUserReceivedUserID == peer.userID)
            context.send(viewAction: .processTapUnignore)
            #expect(context.ignoreUserRoomAlertItem != nil)
            summaryList.send([chat.applying(.group)])
            #expect(context.viewState.dmRecipientInfo == nil)
            #expect(context.viewState.contactName == nil)
            #expect(context.ignoreUserRoomAlertItem == nil)
            #expect(!context.viewState.shortcuts.contains(.share(link: link)))
            context.send(viewAction: .processTapRecipientProfile)
            #expect(actions.count == 2)
        }
        
        @Test("Chat Info refreshes the photo and editor together and dismisses a superseded full-screen picture")
        mutating func liveContactPhoto() async throws {
            let members: [RoomMemberProxyMock] = [.mockMe, .mockBob, .mockAlice]
            let peer = try #require(members.last)
            let original = UserProfile(member: peer)
            let direct = BeeperRoomPresentation.direct(original, joinedIDs: Set(members.map(\.userID)))
            let chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: 3).applying(direct)
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", members: members)))
            peer.avatarURL = .mockMXCVideo
            setupViewModel(summaries: [chat], members: members)
            #expect(context.viewState.contactAvatar == .heroes([original.withAvatarURL(.mockMXCVideo)]))
            #expect(context.viewState.editableContact?.avatarURL == .mockMXCVideo)
            let loaded = deferFulfillment(context.observe(\.viewState.bindings.mediaPreviewItem)) { $0 != nil }
            context.send(viewAction: .displayAvatar(.mockMXCVideo))
            let preview = try await loaded.fulfill()
            #expect(preview?.previewItemTitle == peer.displayName)
            
            let updated = deferFulfillment(context.observe(\.viewState.editableContact?.avatarURL)) { $0 == .mockMXCImage }
            peer.avatarURL = .mockMXCImage
            membersSubject.send(members)
            try await updated.fulfill()
            #expect(context.viewState.contactAvatar == .heroes([original.withAvatarURL(.mockMXCImage)]))
            #expect(context.mediaPreviewItem == nil)
            let cleared = deferFulfillment(context.observe(\.viewState.contactAvatar)) { $0 == .heroes([original]) }
            peer.avatarURL = nil
            membersSubject.send(members)
            try await cleared.fulfill()
            #expect(context.viewState.editableContact?.avatarURL == nil)
        }
        
        @Test("Opening Chat Info after the conversation receives a photo removal never restores the stale summary photo")
        mutating func openingAfterRemoval() throws {
            let members: [RoomMemberProxyMock] = [.mockMe, .mockBob, .mockDan]
            let peer = try #require(members.last)
            let profile = UserProfile(member: peer)
            let direct = BeeperRoomPresentation.direct(profile, joinedIDs: Set(members.map(\.userID)))
            let chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: 3).applying(direct)
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", members: members)))
            setupViewModel(summaries: [chat], members: members)
            let session = UserSessionMock(.init(clientProxy: client, userSettings: settings))
            let conversation = RoomScreenViewModel(userSession: session, roomProxy: room,
                                                   initialSelectedPinnedEventID: nil, analyticsService: AnalyticsServiceMock(.init()),
                                                   userIndicatorController: UserIndicatorControllerMock())
            #expect(conversation.context.viewState.roomAvatar.hasURL)
            viewModel.stop()
            peer.avatarURL = nil
            membersSubject.send(members)
            #expect(!conversation.context.viewState.roomAvatar.hasURL)
            #expect(summaryList.value.first?.avatar.hasURL == true)
            let reopened = RoomDetailsScreenViewModel(roomProxy: room, userSession: session,
                                                      analyticsService: AnalyticsServiceMock(.init()),
                                                      userIndicatorController: UserIndicatorControllerMock(),
                                                      notificationSettingsProxy: notifications,
                                                      attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
            #expect(reopened.context.viewState.contactAvatar == .heroes([profile.withAvatarURL(nil)]))
            #expect(reopened.context.viewState.editableContact?.avatarURL == nil)
        }
        
        @Test("Chat Info drops a contact and any pending block action when the bridge member is replaced")
        mutating func changedBridgeMember() async throws {
            let members: [RoomMemberProxyMock] = [.mockMe, .mockBob, .mockDan]
            let peer = try #require(members.last)
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: true, members: members))
            initial.isDM = true
            info.send(initial)
            let chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: 3)
            let identity = BeeperRoomPresentation.direct(.init(member: peer), joinedIDs: Set(members.map(\.userID)))
            setupViewModel(summaries: [chat.applying(identity)], members: members)
            #expect(context.viewState.contactName == peer.displayName)
            #expect(context.viewState.dmRecipientInfo?.member.id == peer.userID)
            #expect(context.viewState.editableContact?.id == peer.userID)
            context.send(viewAction: .processTapIgnore)
            #expect(context.ignoreUserRoomAlertItem != nil)
            
            let updated = deferFulfillment(context.observe(\.viewState.dmRecipientInfo?.member.id)) { $0 == nil }
            membersSubject.send([RoomMemberProxyMock.mockMe, RoomMemberProxyMock.mockAlice, peer])
            try await updated.fulfill()
            #expect(context.viewState.contactName == nil)
            #expect(context.viewState.contactAvatar == nil)
            #expect(context.viewState.editableContact == nil)
            #expect(context.ignoreUserRoomAlertItem == nil)
            #expect(context.viewState.showsPeople)
        }
        
        @Test("The editor and actions cannot follow an old nickname to a new human peer", arguments: [false, true])
        mutating func contactBecameService(bridged: Bool) async throws {
            let peer = RoomMemberProxyMock.mockDan
            let second = RoomMemberProxyMock.mockBob
            let members: [RoomMemberProxyMock] = bridged ? [.mockMe, peer, second] : [.mockMe, peer]
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: true, members: members))
            initial.isDM = true
            info.send(initial)
            var chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: UInt(members.count))
            chat.isDM = true
            let profile = ElementX.UserProfile(member: peer)
            chat.heroes = [profile]
            if bridged {
                chat = chat.applying(.direct(profile, joinedIDs: Set(members.map(\.userID))))
            }
            setupViewModel(summaries: [chat.applying(.init(name: "Nickname"), to: profile)], members: members)
            #expect(context.viewState.contactName == "Nickname")
            #expect(context.viewState.dmRecipientInfo?.member.id == peer.userID)
            #expect(context.viewState.editableContact?.id == peer.userID)
            let updated = deferFulfillment(context.observe(\.viewState.editableContact?.id)) { $0 == nil }
            peer.isServiceMember = true
            membersSubject.send([RoomMemberProxyMock.mockMe, peer, second])
            try await updated.fulfill()
            #expect(context.viewState.contactName == nil)
            #expect(context.viewState.contactAvatar == nil)
            #expect(context.viewState.dmRecipientInfo == nil)
            #expect(context.viewState.showsPeople)
        }
        
        @Test("An unresolved bridge contact never falls back to the only other member")
        mutating func unresolvedBridge() {
            let members: [RoomMemberProxyMock] = [.mockMe, .mockBob]
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: true, members: members))
            initial.isDM = true
            info.send(initial)
            let chat = RoomSummary.mock(id: "chat", name: "Relay", activeMembersCount: 3)
            setupViewModel(summaries: [chat.applying(.direct(.init(member: RoomMemberProxyMock.mockDan)))], members: members)
            #expect(context.viewState.dmRecipientInfo == nil)
            #expect(context.viewState.contactName == "Dan")
            summaryList.send([])
            #expect(context.viewState.dmRecipientInfo == nil)
            #expect(context.viewState.showsPeople)
            #expect(context.viewState.contactName == nil)
            summaryList.send([chat.applying(.direct(.init(member: RoomMemberProxyMock.mockDan)))])
            #expect(context.viewState.contactName == "Dan")
            #expect(context.viewState.dmRecipientInfo == nil)
            summaryList.send([chat.applying(.group)])
            #expect(context.viewState.dmRecipientInfo == nil)
            #expect(context.viewState.contactName == nil)
        }
        
        @Test("Matrix DMs without a summary require one unambiguous peer", arguments: [true, false])
        mutating func matrixRecipient(ambiguous: Bool) {
            let members: [RoomMemberProxyMock] = ambiguous ? [.mockMe, .mockBob, .mockDan] : [.mockMe, .mockDan]
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: true, members: members))
            initial.isDM = true
            info.send(initial)
            setupViewModel(members: members)
            #expect(context.viewState.dmRecipientInfo?.member.id == (ambiguous ? nil : RoomMemberProxyMock.mockDan.userID))
        }
        
        @Test("A native Matrix direct chat with a service user keeps the human recipient and member access", arguments: [true, false])
        mutating func nativeServiceMember(serviceFirst: Bool) {
            let service = RoomMemberProxyMock.mockBob
            service.isServiceMember = true
            let peer = RoomMemberProxyMock.mockDan
            let members: [RoomMemberProxyMock] = serviceFirst ? [.mockMe, service, peer] : [.mockMe, peer, service]
            let initial = RoomInfoProxyMock(.init(id: "chat", isDirect: true, members: members))
            initial.isDM = true
            info.send(initial)
            var chat = RoomSummary.mock(id: "chat", name: "Native", activeMembersCount: 3)
            chat.isDM = true
            chat.heroes = [.init(member: service), .init(member: peer)]
            setupViewModel(summaries: [chat], members: members)
            #expect(context.viewState.dmRecipientInfo?.member.id == peer.userID)
            #expect(context.viewState.showsPeople)
        }
        
        @Test("A missing confirmation leaves Archive available and a failed retry can be retried until sync")
        mutating func missingConfirmation() async throws {
            let service = BeeperInboxServiceMock(.init())
            setupViewModel(service: service)
            #expect(context.viewState.tagSync == .idle)
            let waiting = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .waiting }
            context.send(viewAction: .toggleFavourite(isFavourite: true))
            try await waiting.fulfill()
            context.send(viewAction: .retryTag)
            #expect(!context.viewState.writingTag)
            timeout.fire?()
            #expect(context.viewState.tagSync == .overdue)
            #expect(context.alertInfo == nil)
            context.send(viewAction: .archive(restore: false))
            #expect(context.viewState.writingArchive)
            context.send(viewAction: .setLowPriority(true))
            #expect(!context.viewState.writingTag)
            
            room.flagAsFavouriteReturnValue = .failure(.eventNotFound)
            let failed = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .retryFailed }
            context.send(viewAction: .retryTag)
            context.send(viewAction: .retryTag)
            try await failed.fulfill()
            #expect(context.alertInfo == nil)
            #expect(context.viewState.tagSync.canRetry)
            #expect(!context.isFavourite)
            #expect(room.flagAsFavouriteReceivedInvocations == [true, true])
            
            room.flagAsFavouriteReturnValue = .success(())
            let retried = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .waiting }
            context.send(viewAction: .retryTag)
            try await retried.fulfill()
            #expect(room.flagAsFavouriteReceivedInvocations == [true, true, true])
            #expect(room.setLowPriorityCallsCount == 0)
            let confirmed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            confirmed.isFavourite = true
            let synced = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .idle }
            info.send(confirmed)
            try await synced.fulfill()
            timeout.fire?()
            #expect(!context.viewState.tagsBusy)
            #expect(context.isFavourite)
        }
        
        @Test("A tag timeout and failed retry preserve the last owner warning")
        mutating func competingWarning() async throws {
            let members: [RoomMemberProxyMock] = [.mockMeCreator, .mockDan]
            info.send(RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat", members: members)))
            setupViewModel(members: members)
            try await deferFulfillment(context.observe(\.viewState.accountOwner)) { $0?.role.isOwner == true }.fulfill()
            #expect(context.alertInfo == nil)
            let waiting = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .waiting }
            context.send(viewAction: .setLowPriority(true))
            try await waiting.fulfill()
            context.send(viewAction: .processTapLeave)
            #expect(context.alertInfo?.id == .lastOwner)
            timeout.fire?()
            #expect(context.viewState.tagSync == .overdue)
            #expect(context.alertInfo?.id == .lastOwner)
            room.setLowPriorityReturnValue = .failure(.eventNotFound)
            let failed = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .retryFailed }
            context.send(viewAction: .retryTag)
            try await failed.fulfill()
            #expect(context.alertInfo?.id == .lastOwner)
            context.alertInfo = nil
            #expect(context.viewState.tagSync.canRetry)
        }
        
        @Test("A pending tag neither replaces nor dismisses a mute error")
        mutating func competingMuteError() async throws {
            setupViewModel()
            try await deferFulfillment(context.observe(\.viewState.notificationSettingsState)) { $0.isLoaded }.fulfill()
            #expect(!context.viewState.areNotificationsMuted)
            #expect(context.alertInfo == nil)
            let waiting = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .waiting }
            context.send(viewAction: .toggleFavourite(isFavourite: true))
            try await waiting.fulfill()
            notifications.setNotificationModeRoomIdModeClosure = { _, _ in throw CancellationError() }
            let error = deferFulfillment(context.observe(\.alertInfo)) { $0?.message == L10n.screenRoomDetailsErrorMuting }
            context.send(viewAction: .processToggleMuteNotifications)
            try await error.fulfill()
            timeout.fire?()
            #expect(context.viewState.tagSync == .overdue)
            #expect(context.alertInfo?.message == L10n.screenRoomDetailsErrorMuting)
            let confirmed = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "chat"))
            confirmed.isFavourite = true
            let synced = deferFulfillment(context.observe(\.viewState.tagSync)) { $0 == .idle }
            info.send(confirmed)
            try await synced.fulfill()
            #expect(context.alertInfo?.message == L10n.screenRoomDetailsErrorMuting)
        }
        
        private final class Timeout {
            var fire: (@MainActor @Sendable () -> Void)?
        }
        
        private mutating func setupViewModel(service: BeeperInboxServiceMock? = nil, summaries: [RoomSummary] = [], labels: InboxLabelStore = .inMemory(),
                                             lowPriorityEnabled: Bool = true,
                                             members: [RoomMemberProxyMock] = []) {
            membersSubject.send(members)
            room.membersPublisher = membersSubject.asCurrentValuePublisher()
            room.infoPublisher = info.asCurrentValuePublisher()
            settings.app.lowPriorityFilterEnabled = lowPriorityEnabled
            client = ClientProxyMock(.init(beeperInbox: service))
            let provider = RoomSummaryProviderMock(.init(state: .loaded(summaries)))
            summaryList.send(summaries)
            provider.roomListPublisher = summaryList.asCurrentValuePublisher()
            client.staticRoomSummaryProvider = provider
            viewModel = RoomDetailsScreenViewModel(roomProxy: room,
                                                   userSession: UserSessionMock(.init(clientProxy: client, userSettings: settings, inboxLabels: labels)),
                                                   analyticsService: AnalyticsServiceMock(.init()),
                                                   userIndicatorController: UserIndicatorControllerMock(),
                                                   notificationSettingsProxy: notifications,
                                                   attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder())) { [timeout] in
                timeout.fire = $0
            }
        }
    }
}
