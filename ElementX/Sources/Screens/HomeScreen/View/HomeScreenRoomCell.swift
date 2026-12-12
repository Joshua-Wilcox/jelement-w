//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import MatrixRustSDKMocks
import SwiftUI

struct HomeScreenRoomCell: View {
    @Environment(InboxTypingViewport.self) private var typing: InboxTypingViewport?
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.redactionReasons) private var redactionReasons
    
    @Environment(\.inboxPreferences) private var preferences
    let room: HomeScreenRoom
    var checked: Bool?
    let isSelected: Bool
    let mediaProvider: MediaProviderProtocol!
    let action: (HomeScreenViewAction) -> Void
    
    private let verticalInsets = JelementStyle.Inbox.rowPadding
    private let horizontalInsets = 16.0
    
    private var presentation: InboxRowPresentation { .init(room: room, preferences: preferences) }
    
    var body: some View {
        Button {
            if let roomID = room.roomID {
                action(.selectRoom(roomIdentifier: roomID))
            }
        } label: {
            HStack(spacing: JelementStyle.Inbox.rowGutter) {
                if let checked { InboxSelectionCheck(checked: checked) }
                avatar
                
                content
                    .padding(.vertical, verticalInsets)
                    .frame(minHeight: preferences.usesMinimalInbox ? RoomAvatarSizeOnScreen.chats.value + 12 : nil)
                    .rowDivider(horizontalInsets: horizontalInsets)
            }
            .padding(.horizontal, horizontalInsets)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(HomeScreenRoomCellButtonStyle(isSelected: isSelected))
        .accessibilityAddTraits(checked == true ? .isSelected : [])
        .accessibilityIdentifier(A11yIdentifiers.homeScreen.roomName(room.name))
        .accessibilityHidden(redactionReasons.contains(.placeholder) ? true : false)
    }
    
    @ViewBuilder
    private var avatar: some View {
        if dynamicTypeSize < .accessibility3 {
            RoomAvatarImage(avatar: room.avatar,
                            avatarSize: .room(on: .chats),
                            mediaProvider: mediaProvider)
                .dynamicTypeSize(dynamicTypeSize < .accessibility1 ? dynamicTypeSize : .accessibility1)
                .accessibilityHidden(true)
                .overlay(alignment: .bottomTrailing) {
                    if let network = room.network {
                        InboxNetworkBadge(network: network, diameter: 17).offset(x: 3, y: 3)
                    }
                }
        }
    }
    
    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            if !preferences.usesMinimalInbox { footer }
            if dynamicTypeSize >= .accessibility3, let network = room.network, preferences.displaysNetworkBadges {
                Text(network.name).font(.compound.bodyXS).foregroundStyle(.compound.textSecondary)
            }
        }
        // Hide the normal content for Skeletons and overlay centre aligned placeholders.
        .opacity(redactionReasons.contains(.placeholder) ? 0 : 1)
        .overlay {
            if redactionReasons.contains(.placeholder) {
                VStack(alignment: .leading, spacing: 2) {
                    header
                    if !preferences.usesMinimalInbox { lastMessage }
                }
            }
        }
    }
    
    private var header: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        let alignment: VerticalAlignment = preferences.usesMinimalInbox ? .center : .firstTextBaseline
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: alignment, spacing: 8))
        return layout {
            HStack(spacing: 4) {
                Text(room.name)
                    .lineLimit(large ? 3 : 1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                
                if room.badges.isMuteShown {
                    CompoundIcon(\.notificationsOffSolid, size: .custom(14), relativeTo: .compound.bodySM)
                        .foregroundStyle(.compound.iconSecondary)
                        .accessibilityLabel(L10n.a11yNotificationsMuted)
                }
                
                if let statusEmoji = room.statusEmoji {
                    Text(String(statusEmoji))
                }
            }
            .font(.compound.bodyLGSemibold)
            .foregroundColor(.compound.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if preferences.usesMinimalInbox {
                InboxRoomIndicators(presentation: presentation)
            } else if let timestamp = presentation.timestamp {
                Text(timestamp)
                    .font(room.isHighlighted ? .compound.bodySMSemibold : .compound.bodySM)
                    .foregroundStyle(room.isHighlighted ? JelementStyle.accent : Color.compound.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
    
    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ZStack(alignment: .topLeading) {
                // Hidden text with 2 lines to maintain consistent height, scaling with dynamic text.
                Text(" \n ")
                    .lastMessageFormatting(hasFailed: false)
                    .hidden()
                    .environment(\.redactionReasons, []) // Always maintain consistent height
                
                HStack(alignment: .top, spacing: 4.0) {
                    switch room.lastMessageState {
                    case .sending:
                        CompoundIcon(\.time, size: .small, relativeTo: .compound.bodyMD)
                            .foregroundStyle(.compound.iconTertiary)
                            .offset(y: -1)
                            .accessibilityLabel(L10n.commonSending)
                    case .failed:
                        CompoundIcon(\.errorSolid, size: .small, relativeTo: .compound.bodyMD)
                            .foregroundStyle(.compound.iconCriticalPrimary)
                            .offset(y: -1)
                            .accessibilityHidden(true) // The last message contains the error.
                    case .none:
                        EmptyView()
                    }
                    
                    lastMessage
                }
            }
            
            Spacer()
            
            InboxRoomIndicators(presentation: presentation)
        }
    }
    
    @ViewBuilder
    private var lastMessage: some View {
        if presentation.showsTyping(in: typing) {
            InboxTypingIndicator()
        } else if let displayedLastMessage = presentation.message {
            Text(displayedLastMessage)
                .font(.compound.bodyMD)
                .lastMessageFormatting(hasFailed: room.lastMessageState == .failed)
        }
    }
}

struct InboxRoomIndicators: View {
    let presentation: InboxRowPresentation
    
    private var room: HomeScreenRoom { presentation.room }
    private var minimal: Bool { presentation.preferences.usesMinimalInbox }
    
    var body: some View {
        if room.badges.callBadgeType != .none || room.badges.isMentionShown || room.badges.isDotShown || (minimal && room.lastMessageState != nil) {
            HStack(spacing: minimal ? 4 : 8) {
                if minimal {
                    switch room.lastMessageState {
                    case .sending:
                        CompoundIcon(\.time, size: .xSmall, relativeTo: .compound.bodySM)
                            .accessibilityLabel(L10n.commonSending)
                    case .failed:
                        CompoundIcon(\.errorSolid, size: .xSmall, relativeTo: .compound.bodySM)
                            .foregroundStyle(.compound.iconCriticalPrimary)
                            .accessibilityLabel(L10n.commonMessageFailedToSend)
                    case .none:
                        EmptyView()
                    }
                }
                
                if room.badges.callBadgeType == .voice {
                    CompoundIcon(\.voiceCallSolid, size: .xSmall, relativeTo: .compound.bodySM)
                        .accessibilityLabel(L10n.a11yNotificationsOngoingCall)
                }
                
                if room.badges.callBadgeType == .video {
                    CompoundIcon(\.videoCallSolid, size: .xSmall, relativeTo: .compound.bodySM)
                        .accessibilityLabel(L10n.a11yNotificationsOngoingCall)
                }
                
                if room.badges.isMentionShown {
                    CompoundIcon(\.mention, size: .custom(15), relativeTo: .compound.bodyMD)
                        .accessibilityLabel(L10n.a11yNotificationsNewMentions)
                }
                
                switch presentation.unreadBadge {
                case .count(let count):
                    NotificationCountBadge(count: Int(clamping: count))
                        .accessibilityLabel(L10n.a11yNotificationsNewMessages)
                        .accessibilityValue(count.formatted())
                case .dot:
                    Circle()
                        .frame(width: 12, height: 12)
                        .accessibilityLabel(L10n.a11yNotificationsNewMessages)
                case .none:
                    EmptyView()
                }
            }
            .foregroundStyle(room.isHighlighted ? JelementStyle.accent : (minimal ? Color.compound.iconSecondary : Color.compound.iconQuaternary))
        }
    }
}

struct HomeScreenRoomCellButtonStyle: ButtonStyle {
    let isSelected: Bool
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isSelected ? Color.compound.bgSubtleSecondary : Color.compound.bgCanvasDefault)
            .contentShape(Rectangle())
            .animation(isSelected ? .none : .easeOut(duration: 0.1).disabledDuringTests(), value: isSelected)
    }
}

private extension View {
    func lastMessageFormatting(hasFailed: Bool) -> some View {
        foregroundColor(hasFailed ? .compound.textCriticalPrimary : .compound.textSecondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }
}

// MARK: - Previews

struct HomeScreenRoomCell_Previews: PreviewProvider, TestablePreview {
    static let summaryProviderGeneric = RoomSummaryProviderMock(.init(state: .loaded(.mockRooms)))
    static let genericRooms = summaryProviderGeneric.roomListPublisher.value.compactMap { mockRoom(summary: $0) }
    
    static let summaryProviderForNotificationsState = RoomSummaryProviderMock(.init(state: .loaded(.mockRoomsWithNotificationsState)))
    static let notificationsStateRooms = summaryProviderForNotificationsState.roomListPublisher.value.compactMap { mockRoom(summary: $0) }
    
    static let lastMessageStateRooms = [makeRoom(lastMessageState: .sending), makeRoom(lastMessageState: .failed)]
    
    static let roomHeroRooms = [makeRoom(heroes: [.mockDan]), makeRoom(heroes: [.mockErin])]
    
    static var previews: some View {
        VStack(spacing: 0) {
            ForEach(genericRooms) { room in
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
            }
            
            HomeScreenRoomCell(room: .placeholder(), isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
                .redacted(reason: .placeholder)
        }
        .previewDisplayName("Generic")
        
        VStack(spacing: 0) {
            ForEach(lastMessageStateRooms + Array(notificationsStateRooms.prefix(4))) { room in
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
            }
            HomeScreenRoomCell(room: .placeholder(), isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
                .redacted(reason: .placeholder)
        }
        .environment(\.inboxPreferences, .init(usesMinimalInbox: true))
        .previewDisplayName("Minimal inbox")
        
        VStack(spacing: 0) {
            ForEach(notificationsStateRooms) { room in
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
            }
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Notifications State")
        
        VStack(spacing: 0) {
            ForEach(lastMessageStateRooms) { room in
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
            }
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Last Message State")
        
        VStack(spacing: 0) {
            ForEach(roomHeroRooms) { room in
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: MediaProviderMock(.init())) { _ in }
            }
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Room Heroes")
    }
    
    static func mockRoom(summary: RoomSummary) -> HomeScreenRoom? {
        HomeScreenRoom(summary: summary)
    }
    
    static func makeRoom(lastMessageState: RoomSummary.LastMessageState? = nil,
                         heroes: [UserProfile] = []) -> HomeScreenRoom {
        let name = if heroes.count == 1 {
            heroes[0].displayName ?? heroes[0].id
        } else {
            "Foundation and Empire"
        }
        let summary = RoomSummary(room: RoomSDKMock(),
                                  id: UUID().uuidString,
                                  joinRequestType: nil,
                                  isJoined: true,
                                  name: name,
                                  isDirect: heroes.count == 1,
                                  isSpace: false,
                                  avatarURL: heroes.count == 1 ? nil : .mockMXCAvatar,
                                  heroes: heroes,
                                  activeMembersCount: 0,
                                  lastMessage: AttributedString("How do you see the Emperor then? You think he keeps office hours?"),
                                  lastMessageDate: .mock,
                                  lastMessageState: lastMessageState,
                                  unreadMessagesCount: 2,
                                  unreadMentionsCount: 0,
                                  unreadNotificationsCount: 2,
                                  notificationMode: .mute,
                                  canonicalAlias: "#foundation-and-empire:matrix.org",
                                  alternativeAliases: [],
                                  hasOngoingCall: false,
                                  activeCallIntent: nil,
                                  isMarkedUnread: false,
                                  isFavourite: false,
                                  isTombstoned: false)
        
        return .init(summary: summary)
    }
}
