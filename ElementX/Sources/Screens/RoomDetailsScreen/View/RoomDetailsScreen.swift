//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import Flow
import MatrixRustSDK
import SwiftUI

struct RoomDetailsScreen: View {
    @Bindable var context: RoomDetailsScreenViewModel.Context
    
    var chatBackgroundStore: ChatBackgroundStore?
    var roomID: String?
    @State private var showsChatBackground = false
    var localContactClient: ClientProxyProtocol?
    var localContactRoomID: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isTopicExpanded = false
    
    var body: some View {
        Form {
            roomHeaderSection
            
            topicSection
            
            aboutSection
            
            labelsSection
            
            // The invitation flow is different for DMs
            if context.viewState.dmRecipientInfo != nil {
                inviteToNewRoomSection
                
                profileSection
            }
            if context.viewState.showsPeople {
                peopleSection
            }
            
            if chatBackgroundStore != nil, roomID != nil {
                Section {
                    ListRow(label: .plain(title: UntranslatedL10n.screenRoomDetailsChatBackgroundIos),
                            kind: .button { showsChatBackground = true })
                }
            }
            
            if let localContactClient, let localContactRoomID,
               let store = localContactClient.localContactStore {
                RoomLocalContactRow(store: store, roomID: localContactRoomID,
                                    ownUserID: localContactClient.userID,
                                    summaries: localContactClient.staticRoomSummaryProvider.roomListPublisher,
                                    mediaProvider: context.mediaProvider)
            }
            
            configurationSection
            
            securitySection
            
            if let recipient = context.viewState.dmRecipientInfo?.member {
                ignoreUserSection(user: recipient)
            } else if context.viewState.reportRoomEnabled {
                reportRoomSection
            }
            
            leaveRoomSection
        }
        .compoundList()
        .sheet(isPresented: $showsChatBackground) {
            if let chatBackgroundStore, let roomID {
                ChatBackgroundSettings(store: chatBackgroundStore, roomID: roomID)
            }
        }
        .alert(item: $context.alertInfo)
        .alert(item: $context.leaveRoomAlertItem,
               actions: leaveRoomAlertActions,
               message: leaveRoomAlertMessage)
        .alert(item: $context.ignoreUserRoomAlertItem,
               actions: blockUserAlertActions,
               message: blockUserAlertMessage)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if context.viewState.canEditBaseInfo {
                    Button(L10n.actionEdit) {
                        context.send(viewAction: .processTapEdit)
                    }
                }
            }
        }
        .navigationTitle(UntranslatedL10n.screenRoomDetailsChatInfoIos)
        .navigationBarTitleDisplayMode(.inline)
        .track(screen: .RoomDetails)
        .interactiveQuickLook(item: $context.mediaPreviewItem, allowEditing: false)
    }
    
    // MARK: - Private
    
    private var roomHeaderSection: some View {
        let state = context.viewState
        let details = state.details
        let avatar = state.contactAvatar ?? details.avatar
        return VStack(spacing: 8) {
            RoomAvatarImage(avatar: avatar, avatarSize: .custom(84), mediaProvider: context.mediaProvider) { url in
                context.send(viewAction: .displayAvatar(url))
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityLabel(avatar.hasURL ? L10n.a11yViewAvatar : L10n.a11yAvatar)
            .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.avatar)
            
            Text(state.contactName ?? details.name ?? details.id)
                .font(.compound.headingMDBold)
                .foregroundStyle(.compound.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .textSelection(.enabled)
            
            VStack(spacing: 3) {
                Text([state.network?.name, L10n.commonMemberCount(state.joinedMembersCount)].compactMap { $0 }.joined(separator: " · "))
                    .accessibilityIdentifier("roomDetails.summary")
                if let alias = details.canonicalAlias {
                    Text(alias).textSelection(.enabled)
                } else if let hero = state.dmRecipientInfo?.member {
                    if let status = hero.status.displayed {
                        Text(verbatim: "\(status.emoji) \(status.text)")
                    }
                    Text(hero.id).textSelection(.enabled)
                }
            }
            .font(.compound.bodySM)
            .foregroundStyle(JelementStyle.Conversation.secondaryText)
            
            roomBadges
            headerSectionShortcuts.padding(.top, 8)
            if let status = state.tagStatus, status.phase.canRetry {
                Text(state.tagSync == .retryFailed ? UntranslatedL10n.screenRoomDetailsErrorRetryTagIos : UntranslatedL10n.screenRoomlistWaitingForSyncIos)
                    .font(.compound.bodySM)
                Button(L10n.actionRetry) { context.send(viewAction: .retryTag(status.id)) }
                    .buttonStyle(.compound(.tertiary, size: .small))
                    .disabled(state.writingTag)
            } else if state.inboxBusy {
                ProgressView().accessibilityLabel(L10n.commonLoading)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
    }
    
    private var roomBadges: some View {
        let details = context.viewState.details
        return HFlow(horizontalAlignment: .center, verticalAlignment: .top, horizontalSpacing: 6, verticalSpacing: 6) {
            if details.isEncrypted {
                BadgeLabel(title: L10n.screenRoomDetailsBadgeEncrypted, icon: \.lockSolid, style: .accent)
            } else {
                BadgeLabel(title: L10n.screenRoomDetailsBadgeNotEncrypted, icon: \.lockOff, style: .info)
            }
            if details.isPublic {
                BadgeLabel(title: L10n.screenRoomDetailsBadgePublic, icon: \.public, style: .info)
            }
            switch details.historySharingState {
            case .hidden:
                BadgeLabel(title: L10n.cryptoHistorySharingRoomInfoHiddenBadgeContent, icon: \.visibilityOff, style: .info)
            case .shared:
                BadgeLabel(title: L10n.cryptoHistorySharingRoomInfoSharedBadgeContent, icon: \.history, style: .info)
            case .worldReadable:
                BadgeLabel(title: L10n.cryptoHistorySharingRoomInfoWorldReadableBadgeContent, icon: \.userProfileSolid, style: .info)
            case nil:
                EmptyView()
            }
        }
    }
    
    private var headerSectionShortcuts: some View {
        let state = context.viewState
        let count = dynamicTypeSize >= .accessibility4 ? 1 : dynamicTypeSize.isAccessibilitySize ? 2 : state.actionCount
        return Group(subviews: shortcutButtons) { buttons in
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: buttons.count, by: count)), id: \.self) { start in
                    GridRow {
                        ForEach(buttons[start..<min(start + count, buttons.count)]) { $0 }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
    
    @ViewBuilder
    private var shortcutButtons: some View {
        let state = context.viewState
        Group {
            Button {
                context.send(viewAction: .processTapMediaEvents)
            } label: {
                tile(L10n.screenMediaBrowserListModeMedia, symbol: "photo.on.rectangle")
            }
            .accessibilityIdentifier("roomDetails.media")
            
            if let archived = state.isArchived {
                Button {
                    context.send(viewAction: .archive(restore: archived))
                } label: {
                    tile(archived ? UntranslatedL10n.screenRoomlistRestoreIos : UntranslatedL10n.screenRoomlistArchiveIos,
                         symbol: archived ? "tray.and.arrow.up" : "archivebox")
                }
                .disabled(state.archiveBusy || state.writingArchive)
                .accessibilityIdentifier("roomDetails.archive")
            }
            
            if state.lowPriorityEnabled {
                Button {
                    context.send(viewAction: .setLowPriority(!state.isLowPriority))
                } label: {
                    tile(state.isLowPriority ? UntranslatedL10n.screenRoomDetailsNormalPriorityIos : L10n.screenRoomlistFilterLowPriority,
                         symbol: state.isLowPriority ? "chevron.up.2" : "chevron.down.2")
                }
                .disabled(state.tagsBusy)
                .accessibilityIdentifier("roomDetails.lowPriority")
            }
            
            Menu {
                moreActions
            } label: {
                tile(UntranslatedL10n.screenRoomDetailsMoreIos, symbol: "ellipsis")
            }
            .accessibilityIdentifier("roomDetails.more")
        }
    }
    
    private func tile(_ title: String, symbol: String) -> some View {
        let layout = dynamicTypeSize >= .accessibility4 ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        return layout {
            Image(systemName: symbol)
                .font(.body)
                .frame(minHeight: 22)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption)
                .lineLimit(nil)
                .frame(minHeight: 28)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.compound.textPrimary)
        .padding(.horizontal, 3)
        .padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: JelementStyle.minimumHitSize, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
    
    private var moreActions: some View {
        ForEach(context.viewState.shortcuts, id: \.self) { shortcut in
            switch shortcut {
            case .mute:
                Button {
                    context.send(viewAction: .processToggleMuteNotifications)
                } label: {
                    Label(context.viewState.notificationShortcutButtonTitle, icon: context.viewState.notificationShortcutButtonIcon)
                }
                .disabled(context.viewState.isProcessingMuteToggleAction || !context.viewState.notificationSettingsState.isLoaded)
                .accessibilityIdentifier("roomDetails.mute")
            case .share(let permalink):
                ShareLink(item: permalink) {
                    Label(L10n.actionShare, icon: \.shareIos)
                }
                .accessibilityIdentifier("roomDetails.share")
            case .voiceCall:
                Button { context.send(viewAction: .processTapCall(isVoiceCall: true)) } label: {
                    Label(L10n.a11yStartVoiceCall, icon: \.voiceCall)
                }
                .accessibilityIdentifier("roomDetails.voiceCall")
            case .videoCall:
                Button { context.send(viewAction: .processTapCall(isVoiceCall: false)) } label: {
                    Label(L10n.a11yStartVideoCall, icon: \.videoCall)
                }
                .accessibilityIdentifier("roomDetails.videoCall")
            case .invite:
                Button { context.send(viewAction: .processTapInvite) } label: {
                    Label(L10n.actionInvite, icon: \.userAdd)
                }
                .accessibilityIdentifier("roomDetails.invite")
            }
        }
    }
    
    @ViewBuilder
    private var topicSection: some View {
        if context.viewState.hasTopicSection, !context.viewState.canEditBaseInfo || context.viewState.topic?.characters.isEmpty == false {
            Section {
                if let topic = context.viewState.topic, !topic.characters.isEmpty, let topicSummary = context.viewState.topicSummary {
                    ListRow(kind: .custom {
                        Text(isTopicExpanded ? topic : topicSummary)
                            .font(.compound.bodySM)
                            .foregroundColor(.compound.textSecondary)
                            .lineLimit(isTopicExpanded ? nil : 3)
                            .accentColor(.compound.textLinkExternal)
                            .padding(ListRowPadding.insets)
                            .textSelection(.enabled)
                    })
                    .onTapGesture {
                        isTopicExpanded.toggle()
                    }
                } else {
                    ListRow(label: .plain(title: L10n.screenRoomDetailsAddTopicTitle),
                            kind: .button { context.send(viewAction: .processTapAddTopic) })
                        .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.addTopic)
                }
            } header: {
                Text(L10n.commonTopic)
                    .compoundListSectionHeader()
            }
        }
    }
    
    private var aboutSection: some View {
        Section {
            ListRow(label: .default(title: L10n.screenMediaBrowserTitle, icon: \.image),
                    kind: .navigationLink {
                        context.send(viewAction: .processTapMediaEvents)
                    })
            
            ListRow(label: .default(title: L10n.screenRoomDetailsPinnedEventsRowTitle, icon: \.pin),
                    details: context.viewState.openingPins ? .isWaiting(true) : .title(context.viewState.pinnedEventCount.formatted()),
                    kind: .navigationLink {
                        context.send(viewAction: .processTapPinnedEvents)
                    })
                    .disabled(context.viewState.openingPins)
                    .accessibilityIdentifier("roomDetails.pinnedMessages")
            
            ListRow(label: .default(title: L10n.screenPollsHistoryTitle, icon: \.polls),
                    kind: .navigationLink {
                        context.send(viewAction: .processTapPolls)
                    })
                    .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.pollsHistory)
            
            if context.viewState.hasImagePacks {
                ListRow(label: .default(title: L10n.screenRoomImagePacksTitle, icon: \.reaction),
                        kind: .navigationLink {
                            context.send(viewAction: .processTapImagePacks)
                        })
            }
        }
    }
    
    private var labelsSection: some View {
        let state = context.viewState
        return Section {
            if state.labelsUnavailable {
                Text(UntranslatedL10n.screenLabelReadFailedIos)
                Button(UntranslatedL10n.screenLabelRetryIos) { context.send(viewAction: .retryLabels) }
            } else {
                Menu {
                    ForEach(state.labels) { label in
                        Toggle(isOn: Binding(get: { label.roomIDs.contains(state.details.id) },
                                             set: { context.send(viewAction: .setLabel(label.id, included: $0)) })) {
                            Text(label.name)
                        }
                        .menuActionDismissBehavior(.disabled)
                    }
                    Divider()
                    Button {
                        context.send(viewAction: .createLabel)
                    } label: {
                        Label(UntranslatedL10n.screenLabelNewIos, systemImage: "plus")
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(UntranslatedL10n.screenInboxMenuLabelsIos)
                            .foregroundStyle(.compound.textPrimary)
                        Spacer()
                        Text(L10n.actionEdit)
                            .foregroundStyle(JelementStyle.accent)
                    }
                    .frame(minHeight: JelementStyle.minimumHitSize)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("roomDetails.labels")
                
                ForEach(state.selectedLabels) { label in
                    HStack(spacing: 12) {
                        InboxLabelIcon(label: label)
                            .accessibilityHidden(true)
                        Text(label.name)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("roomDetails.assignedLabel")
                }
            }
        } footer: {
            Text(UntranslatedL10n.screenLabelLocalIos)
        }
    }
    
    private var inviteToNewRoomSection: some View {
        Section {
            ListRow(label: .default(title: L10n.actionInvite, icon: \.userAdd),
                    kind: .navigationLink {
                        context.send(viewAction: .processTapInvite)
                    })
        }
    }
    
    private var profileSection: some View {
        Section {
            if context.viewState.dmRecipientInfo != nil {
                let details: ListRowDetails? = switch context.viewState.dmRecipientInfo?.verificationState {
                case .verified:
                    .icon(CompoundIcon(\.verified).foregroundStyle(.compound.iconSuccessPrimary))
                case .verificationViolation:
                    .icon(CompoundIcon(\.infoSolid).foregroundStyle(.compound.iconCriticalPrimary))
                case .notVerified, .none:
                    nil
                }
                
                ListRow(label: .default(title: L10n.screenRoomDetailsProfileRowTitle, icon: \.userProfile),
                        details: details,
                        kind: .navigationLink {
                            context.send(viewAction: .processTapRecipientProfile)
                        })
            }
        }
    }
    
    private var configurationSection: some View {
        Section {
            ListRow(label: .default(title: L10n.screenRoomDetailsNotificationTitle, icon: \.notifications),
                    details: context.viewState.notificationSettingsState.isLoading ? .isWaiting(true)
                        : context.viewState.notificationSettingsState.isError ? .systemIcon(.exclamationmarkCircle)
                        : .title(context.viewState.notificationSettingsState.label),
                    kind: .navigationLink {
                        context.send(viewAction: .processTapNotifications)
                    })
                    .disabled(context.viewState.notificationSettingsState.isLoading)
                    .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.notifications)
            
            ListRow(label: .default(title: L10n.commonFavourite, icon: \.favourite),
                    kind: .toggle(Binding(get: { context.isFavourite }, set: { value in
                        context.send(viewAction: .toggleFavourite(isFavourite: value))
                    })))
                    .disabled(context.viewState.tagsBusy)
                    .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.favourite)
            
            if context.viewState.canSeeSecurityAndPrivacy {
                ListRow(label: .default(title: L10n.screenRoomDetailsSecurityAndPrivacyTitle, icon: \.lock),
                        kind: .navigationLink {
                            context.send(viewAction: .processTapSecurityAndPrivacy)
                        })
            }
        }
    }
    
    private var peopleSection: some View {
        Section {
            if context.viewState.hasMemberIdentityVerificationStateViolations {
                ListRow(label: .default(title: L10n.commonPeople, icon: \.user),
                        details: .icon(CompoundIcon(\.infoSolid).foregroundStyle(.compound.iconCriticalPrimary)),
                        kind: .navigationLink {
                            context.send(viewAction: .processTapPeople)
                        })
                        .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.people)
                
            } else {
                ListRow(label: .default(title: L10n.commonPeople, icon: \.user),
                        details: .title(String(context.viewState.joinedMembersCount)),
                        kind: .navigationLink {
                            context.send(viewAction: .processTapPeople)
                        })
                        .accessibilityIdentifier(A11yIdentifiers.roomDetailsScreen.people)
            }
            
            if context.viewState.canSeeKnockingRequests {
                ListRow(label: .default(title: L10n.screenRoomDetailsRequestsToJoinTitle, icon: \.askToJoin),
                        details: context.viewState.knockRequestsCount > 0 ? .counter(context.viewState.knockRequestsCount) : nil,
                        kind: .navigationLink {
                            context.send(viewAction: .processTapRequestsToJoin)
                        })
            }
            
            if context.viewState.canEditRolesOrPermissions, context.viewState.dmRecipientInfo == nil {
                ListRow(label: .default(title: L10n.screenRoomDetailsRolesAndPermissions, icon: \.admin),
                        kind: .navigationLink {
                            context.send(viewAction: .processTapRolesAndPermissions)
                        })
            }
        }
    }
    
    @ViewBuilder
    private var securitySection: some View {
        if context.viewState.isEncrypted {
            Section {
                ListRow(label: .default(title: L10n.screenRoomDetailsEncryptionEnabledTitle,
                                        description: L10n.screenRoomDetailsEncryptionEnabledSubtitle,
                                        icon: \.lock),
                        kind: .label)
                    .accessibilityAddTraits(.isHeader)
            } header: {
                Text(L10n.commonSecurity)
                    .compoundListSectionHeader()
            }
        }
    }
    
    private func ignoreUserSection(user: RoomMemberDetails) -> some View {
        Section {
            ListRow(label: .default(title: user.isIgnored ? L10n.screenDmDetailsUnblockUser : L10n.screenDmDetailsBlockUser,
                                    icon: \.block,
                                    role: user.isIgnored ? nil : .destructive),
                    details: .isWaiting(context.viewState.isProcessingIgnoreRequest),
                    kind: .button {
                        context.send(viewAction: user.isIgnored ? .processTapUnignore : .processTapIgnore)
                    })
                    .disabled(context.viewState.isProcessingIgnoreRequest)
        }
    }
    
    private var reportRoomSection: some View {
        Section {
            if context.viewState.reportRoomEnabled {
                ListRow(label: .action(title: L10n.actionReportRoom,
                                       icon: \.chatProblem,
                                       role: .destructive),
                        kind: .button { context.send(viewAction: .processTapReport) })
            }
        }
    }
    
    private var leaveRoomSection: some View {
        Section {
            ListRow(label: .action(title: L10n.screenRoomDetailsLeaveRoomTitle,
                                   icon: \.leave,
                                   role: .destructive),
                    kind: .button { context.send(viewAction: .processTapLeave) })
        }
    }
    
    @ViewBuilder
    private func leaveRoomAlertActions(_ item: LeaveRoomAlertItem) -> some View {
        Button(item.cancelTitle, role: .cancel) { }
        Button(item.confirmationTitle, role: .destructive) {
            context.send(viewAction: .confirmLeave)
        }
    }
    
    private func leaveRoomAlertMessage(_ item: LeaveRoomAlertItem) -> some View {
        Text(item.subtitle)
    }
    
    @ViewBuilder
    private func blockUserAlertActions(_ item: RoomDetailsScreenViewStateBindings.IgnoreUserAlertItem) -> some View {
        Button(item.cancelTitle, role: .cancel) { }
        Button(item.confirmationTitle,
               role: item.action == .ignore ? .destructive : nil) {
            guard context.viewState.dmRecipientInfo?.member.id == item.userID else { return }
            context.send(viewAction: item.viewAction)
        }
    }
    
    private func blockUserAlertMessage(_ item: RoomDetailsScreenViewStateBindings.IgnoreUserAlertItem) -> some View {
        Text(item.description)
    }
}

// MARK: - Previews

@available(iOS 26.0, *)
struct RoomDetailsScreen_Previews: PreviewProvider, TestablePreview {
    static let genericWorldReadableRoomViewModel = makeGenericRoomViewModel(historyVisibility: .worldReadable)
    static let genericJoinedRoomViewModel = makeGenericRoomViewModel(historyVisibility: .joined)
    static let archivedViewModel = makeSimpleRoomViewModel(archived: true)
    static let simpleRoomViewModel = makeSimpleRoomViewModel()
    static let dmRoomViewModel = makeDMViewModel(verificationState: .notVerified)
    static let dmRoomVerifiedViewModel = makeDMViewModel(verificationState: .verified)
    static let dmRoomVerificationViolationViewModel = makeDMViewModel(verificationState: .verificationViolation)
    
    static var previews: some View {
        RoomDetailsScreen(context: genericJoinedRoomViewModel.context)
            .snapshotPreferences(expect: genericJoinedRoomViewModel.context.observe(\.viewState.permalink).map { $0 != nil })
            .previewDisplayName("Generic Room - Joined History Visibility")
            .previewLayout(.sizeThatFits)
            .frame(height: 1400)
        
        RoomDetailsScreen(context: genericWorldReadableRoomViewModel.context)
            .snapshotPreferences(expect: genericWorldReadableRoomViewModel.context.observe(\.viewState.permalink).map { $0 != nil })
            .previewDisplayName("Generic Room - World Readable History Visibility")
            .previewLayout(.sizeThatFits)
            .frame(height: 1400)
        
        RoomDetailsScreen(context: archivedViewModel.context)
            .dynamicTypeSize(.accessibility1)
            .previewDisplayName("Archived chat - large text")
            .previewLayout(.sizeThatFits)
            .frame(height: 1700)
        
        RoomDetailsScreen(context: simpleRoomViewModel.context)
            .snapshotPreferences(expect: simpleRoomViewModel.context.observe(\.viewState.permalink).map { $0 != nil })
            .previewDisplayName("Simple Room")
            .previewLayout(.sizeThatFits)
            .frame(height: 1200)
        
        RoomDetailsScreen(context: dmRoomViewModel.context)
            .snapshotPreferences(expect: dmRoomViewModel.context.observe(\.viewState.accountOwner).map { $0 != nil })
            .previewDisplayName("DM Room")
            .previewLayout(.sizeThatFits)
            .frame(height: 1350)
        
        RoomDetailsScreen(context: dmRoomVerifiedViewModel.context)
            .snapshotPreferences(expect: dmRoomVerifiedViewModel.context.observe(\.viewState.dmRecipientInfo?.verificationState).map { $0 == .verified })
            .previewDisplayName("DM Room Verified")
            .previewLayout(.sizeThatFits)
            .frame(height: 1350)
        
        RoomDetailsScreen(context: dmRoomVerificationViolationViewModel.context)
            .snapshotPreferences(expect: dmRoomVerificationViolationViewModel.context.observe(\.viewState.accountOwner).map { $0 != nil })
            .previewDisplayName("DM Room Verification Violation")
            .previewLayout(.sizeThatFits)
            .frame(height: 1350)
    }
    
    private static func makeGenericRoomViewModel(historyVisibility: RoomHistoryVisibility) -> RoomDetailsScreenViewModel {
        let knockRequests: [KnockRequestProxyMock] = [.init()]
        
        let members: [RoomMemberProxyMock] = [
            .mockMeAdmin,
            .mockAlice,
            .mockBob,
            .mockCharlie
        ]
        
        let roomProxy = JoinedRoomProxyMock(.init(id: "room_a_id",
                                                  name: "Room A",
                                                  topic: """
                                                  Discussions about Element X iOS | https://github.com/vector-im/element-x-ios
                                                  
                                                  Feature Status: https://github.com/vector-im/element-x-ios/issues/1225
                                                  
                                                  App Store: https://apple.co/3r6LJHZ
                                                  TestFlight: https://testflight.apple.com/join/uZbeZCOi
                                                  """,
                                                  isDirect: false,
                                                  isEncrypted: true,
                                                  canonicalAlias: "#alias:domain.com",
                                                  historyVisibility: historyVisibility,
                                                  members: members,
                                                  knockRequestsState: .loaded(knockRequests),
                                                  joinRule: .knock))
        
        let notificationSettingsProxyMockConfiguration = NotificationSettingsProxyMockConfiguration()
        notificationSettingsProxyMockConfiguration.roomMode.isDefault = false
        
        let notificationSettingsProxy = NotificationSettingsProxyMock(with: notificationSettingsProxyMockConfiguration)
        
        return .init(roomProxy: roomProxy,
                     userSession: UserSessionMock(.init()),
                     analyticsService: AnalyticsServiceMock(.init()),
                     userIndicatorController: UserIndicatorControllerMock(),
                     notificationSettingsProxy: notificationSettingsProxy,
                     attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
    }
    
    private static func makeSimpleRoomViewModel(archived: Bool = false) -> RoomDetailsScreenViewModel {
        let knockRequests: [KnockRequestProxyMock] = [.init()]
        
        let members: [RoomMemberProxyMock] = [
            .mockMeAdmin,
            .mockAlice,
            .mockBob,
            .mockCharlie
        ]
        let roomProxy = JoinedRoomProxyMock(.init(id: "simple_room_id",
                                                  name: "Room A",
                                                  isDirect: false,
                                                  isEncrypted: false,
                                                  members: members,
                                                  knockRequestsState: .loaded(knockRequests),
                                                  joinRule: .knock))
        
        let notificationSettingsProxy = NotificationSettingsProxyMock(with: .init())
        
        let inbox = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: archived ? [roomProxy.id] : [])))
        let session = UserSessionMock(.init(clientProxy: ClientProxyMock(.init(beeperInbox: inbox))))
        session.userSettings.app.lowPriorityFilterEnabled = true
        return .init(roomProxy: roomProxy,
                     userSession: session,
                     analyticsService: AnalyticsServiceMock(.init()),
                     userIndicatorController: UserIndicatorControllerMock(),
                     notificationSettingsProxy: notificationSettingsProxy,
                     attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
    }
    
    private static func makeDMViewModel(verificationState: UserIdentityVerificationState) -> RoomDetailsScreenViewModel {
        let members: [RoomMemberProxyMock] = [
            .mockMe,
            .mockDan
        ]
        
        let roomProxy = JoinedRoomProxyMock(.init(id: "dm_room_id",
                                                  name: "Dan",
                                                  topic: "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.",
                                                  isDirect: true,
                                                  isEncrypted: true,
                                                  members: members,
                                                  heroes: [.mockDan]))
        
        let clientProxyMock = ClientProxyMock(.init())
        
        clientProxyMock.userIdentityForFallBackToServerClosure = { userID, _ in
            let identity = switch userID {
            case RoomMemberProxyMock.mockDan.userID:
                UserIdentityProxyMock(.init(verificationState: verificationState))
            default:
                UserIdentityProxyMock(.init())
            }
            
            return .success(identity)
        }
        
        let notificationSettingsProxy = NotificationSettingsProxyMock(with: .init())
        
        return .init(roomProxy: roomProxy,
                     userSession: UserSessionMock(.init(clientProxy: clientProxyMock)),
                     analyticsService: AnalyticsServiceMock(.init()),
                     userIndicatorController: UserIndicatorControllerMock(),
                     notificationSettingsProxy: notificationSettingsProxy,
                     attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()))
    }
}
