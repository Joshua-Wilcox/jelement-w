//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct HomeScreenPinnedChats<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    let rooms: [HomeScreenRoom]
    let selectedRoomID: String?
    let mediaProvider: MediaProviderProtocol?
    let selectRoom: (String) -> Void
    let visibilityChanged: (String, Bool) -> Void
    @ViewBuilder let actions: (HomeScreenRoom) -> Actions
    
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 160 : 100), spacing: 8, alignment: .top)]
    }
    
    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
            ForEach(rooms) { room in
                HomeScreenPinnedChatCell(room: room,
                                         isSelected: selectedRoomID == room.id,
                                         mediaProvider: mediaProvider) {
                    if let roomID = room.roomID {
                        selectRoom(roomID)
                    }
                }
                .contextMenu { actions(room) }
                .accessibilityActions { actions(room) }
                .onScrollVisibilityChange(threshold: 0.05) { visibilityChanged(room.id, $0) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct HomeScreenPinnedChatCell: View {
    let room: HomeScreenRoom
    let isSelected: Bool
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void
    
    private var avatarSize: Avatars.Size {
        if case let .heroes(heroes) = room.avatar, heroes.count == 2 {
            return .custom(38)
        }
        return .custom(60)
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                avatar
                Text(room.name)
                    .font(.compound.bodyMDSemibold)
                    .foregroundStyle(.compound.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .background(isSelected ? Color.compound.bgSubtleSecondary : .clear, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.commonPinned)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(A11yIdentifiers.homeScreen.roomName(room.name))
    }
    
    private var avatar: some View {
        RoomAvatarImage(avatar: room.avatar, avatarSize: avatarSize, mediaProvider: mediaProvider)
            .dynamicTypeSize(.large)
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            .overlay(alignment: .topTrailing) { unreadBadge }
            .overlay(alignment: .bottomTrailing) {
                if room.badges.isMuteShown {
                    CompoundIcon(\.notificationsOffSolid, size: .xSmall, relativeTo: .compound.bodySM)
                        .foregroundStyle(.compound.iconSecondary)
                        .padding(3)
                        .background(.compound.bgCanvasDefault, in: Circle())
                        .accessibilityLabel(L10n.a11yNotificationsMuted)
                }
            }
    }
    
    @ViewBuilder
    private var unreadBadge: some View {
        if room.badges.isDotShown {
            if room.badges.notificationCount > 0 {
                NotificationCountBadge(count: Int(clamping: room.badges.notificationCount), size: .small)
                    .accessibilityLabel(L10n.a11yNotificationsNewMessages)
                    .accessibilityValue(room.badges.notificationCount.formatted())
            } else {
                Circle()
                    .fill(.compound.iconAccentPrimary)
                    .frame(width: 10, height: 10)
                    .padding(2)
                    .background(.compound.bgCanvasDefault, in: Circle())
                    .accessibilityLabel(L10n.a11yNotificationsNewMessages)
            }
        }
    }
}

struct HomeScreenPinnedChats_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        content
            .previewDisplayName("Pinned chats")
        content
            .preferredColorScheme(.dark)
            .previewDisplayName("Pinned chats dark")
        content
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Pinned chats large text")
    }
    
    private static var content: some View {
        ScrollView {
            HomeScreenPinnedChats(rooms: rooms,
                                  selectedRoomID: rooms.first?.id,
                                  mediaProvider: nil,
                                  selectRoom: { _ in },
                                  visibilityChanged: { _, _ in }) { _ in
                EmptyView()
            }
        }
        .background(.compound.bgCanvasDefault)
    }
    
    private static var rooms: [HomeScreenRoom] {
        [RoomSummary].mockRoomsWithNotificationsState.map { HomeScreenRoom(summary: $0) }
    }
}
