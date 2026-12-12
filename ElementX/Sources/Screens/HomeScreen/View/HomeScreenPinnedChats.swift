//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI
import UniformTypeIdentifiers

private nonisolated struct PinDrag: Codable, Transferable {
    let grid: UUID
    let index: Int
    
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: Self.self, contentType: .json)
            .visibility(.ownProcess)
    }
}

struct HomeScreenPinnedChats<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    @State private var grid = UUID()
    
    let rooms: [HomeScreenRoom]
    var selection: InboxSelection?
    var toggle: (String) -> Void = { _ in }
    let selectedRoomID: String?
    let mediaProvider: MediaProviderProtocol?
    let pending: Set<String>
    let selectRoom: (String) -> Void
    let detachRoom: (String) -> Void
    let move: (String, String) -> Void
    let visibilityChanged: (String, Bool) -> Void
    @ViewBuilder let actions: (HomeScreenRoom) -> Actions
    
    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.adaptive(minimum: 220), spacing: 8, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3)
    }
    
    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
            ForEach(Array(rooms.enumerated()), id: \.element.id) { index, room in
                Group {
                    if let selection {
                        let checked = selection.ids.contains(room.id)
                        HomeScreenPinnedChatCell(room: room, checked: room.isSelectable ? checked : nil, isSelected: checked, mediaProvider: mediaProvider) { toggle(room.id) }
                            .disabled(!room.isSelectable || selection.progress != nil)
                    } else {
                        HomeScreenPinnedChatCell(room: room,
                                                 isSelected: selectedRoomID == room.id,
                                                 mediaProvider: mediaProvider) {
                            if let roomID = room.roomID {
                                selectRoom(roomID)
                            }
                        }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { detachRoom(room.id) })
                        .contextMenu { menu(room, at: index) }
                        .accessibilityActions { menu(room, at: index) }
                        .draggable(PinDrag(grid: grid, index: index)) {
                            CompoundIcon(\.pin).padding().background(.compound.bgCanvasDefault, in: Circle())
                        }
                        .dropDestination(for: PinDrag.self) { items, _ in
                            guard let item = items.first, item.grid == grid, rooms.indices.contains(item.index),
                                  item.index != index, !pending.contains(room.id), !pending.contains(rooms[item.index].id) else { return false }
                            move(rooms[item.index].id, room.id)
                            return true
                        }
                    }
                }
                .onScrollVisibilityChange(threshold: 0.05) { visibilityChanged(room.id, $0) }
                .onDisappear { visibilityChanged(room.id, false) }
            }
        }
        .onChange(of: rooms.map(\.id)) { grid = UUID() }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
    
    @ViewBuilder
    private func menu(_ room: HomeScreenRoom, at index: Int) -> some View {
        actions(room)
        if index > 0 {
            Button { move(room.id, rooms[index - 1].id) } label: {
                Label(UntranslatedL10n.screenRoomlistMoveEarlierIos, icon: \.arrowUp)
            }
            .disabled(pending.contains(room.id) || pending.contains(rooms[index - 1].id))
        }
        if index + 1 < rooms.count {
            Button { move(room.id, rooms[index + 1].id) } label: {
                Label(UntranslatedL10n.screenRoomlistMoveLaterIos, icon: \.arrowDown)
            }
            .disabled(pending.contains(room.id) || pending.contains(rooms[index + 1].id))
        }
    }
}

private struct HomeScreenPinnedChatCell: View {
    @Environment(\.inboxPreferences) private var preferences
    @Environment(InboxTypingViewport.self) private var typing: InboxTypingViewport?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    let room: HomeScreenRoom
    var checked: Bool?
    let isSelected: Bool
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void
    
    private var presentation: InboxRowPresentation { .init(room: room, preferences: preferences) }
    
    private var avatarDiameter: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 54 : JelementStyle.Inbox.pinnedAvatar
    }
    
    private var avatarSize: Avatars.Size {
        if case let .heroes(heroes) = room.avatar, heroes.count == 2 {
            return .custom(avatarDiameter * 0.6)
        }
        return .custom(avatarDiameter)
    }
    
    var body: some View {
        Button(action: action) {
            let large = dynamicTypeSize.isAccessibilitySize
            let arrangement = large ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
            arrangement {
                avatar
                    .overlay(alignment: .bottomLeading) {
                        if let checked { InboxSelectionCheck(checked: checked) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let network = room.network {
                            InboxNetworkBadge(network: network, diameter: large ? 18 : 21)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if !preferences.usesMinimalInbox, dynamicTypeSize <= .large {
                            teaser
                                .frame(width: 100, alignment: .leading)
                                .offset(x: -8, y: -9)
                        }
                    }
                VStack(alignment: large ? .leading : .center, spacing: 4) {
                    let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 3))
                    layout {
                        Text(room.name)
                            .font(.compound.bodySMSemibold)
                            .foregroundStyle(.compound.textPrimary)
                            .lineLimit(large ? nil : 2)
                        if !preferences.usesMinimalInbox { indicators }
                    }
                    if preferences.usesMinimalInbox {
                        HStack(spacing: 4) {
                            InboxRoomIndicators(presentation: presentation)
                            muteIcon
                        }
                    }
                    if !preferences.usesMinimalInbox, dynamicTypeSize > .large {
                        teaser
                    }
                }
                .frame(maxWidth: .infinity, alignment: large ? .leading : .center)
            }
            .multilineTextAlignment(large ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.vertical, 10)
            .background(isSelected ? Color.compound.bgSubtleSecondary : .clear, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.commonPinned)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(A11yIdentifiers.homeScreen.roomName(room.name))
    }
    
    @ViewBuilder
    private var teaser: some View {
        if presentation.showsTyping(in: typing) {
            InboxTypingIndicator(compact: true)
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        } else if room.badges.isDotShown || room.draft != nil, let message = presentation.message, !message.characters.isEmpty {
            Text(String(message.characters.prefix(80)))
                .font(dynamicTypeSize <= .large ? .compound.bodyXS : .compound.bodySM)
                .foregroundStyle(.compound.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .padding(.horizontal, 7)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        }
    }
    
    private var avatar: some View {
        RoomAvatarImage(avatar: room.avatar, avatarSize: avatarSize, mediaProvider: mediaProvider)
            .dynamicTypeSize(.large)
            .frame(width: avatarDiameter, height: avatarDiameter)
            .accessibilityHidden(true)
    }
    
    @ViewBuilder
    private var indicators: some View {
        if room.badges.isMentionShown || room.badges.isDotShown || room.badges.isMuteShown {
            HStack(spacing: 3) {
                if room.badges.isMentionShown {
                    CompoundIcon(\.mention, size: .custom(15), relativeTo: .compound.bodySM)
                        .foregroundStyle(JelementStyle.accent)
                        .accessibilityLabel(L10n.a11yNotificationsNewMentions)
                }
                unreadBadge
                muteIcon
            }
        }
    }
    
    @ViewBuilder
    private var muteIcon: some View {
        if room.badges.isMuteShown {
            CompoundIcon(\.notificationsOffSolid, size: .xSmall, relativeTo: .compound.bodySM)
                .foregroundStyle(.compound.iconSecondary)
                .accessibilityLabel(L10n.a11yNotificationsMuted)
        }
    }
    
    @ViewBuilder
    private var unreadBadge: some View {
        if room.badges.isDotShown {
            if room.isHighlighted, room.badges.notificationCount > 0 {
                NotificationCountBadge(count: Int(clamping: room.badges.notificationCount), size: .small)
                    .accessibilityLabel(L10n.a11yNotificationsNewMessages)
                    .accessibilityValue(room.badges.notificationCount.formatted())
            } else if !room.badges.isMentionShown {
                Circle()
                    .fill(JelementStyle.accent)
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
            .environment(\.inboxPreferences, .init(usesMinimalInbox: true))
            .previewDisplayName("Minimal pins")
        content
            .frame(width: 320)
            .previewDisplayName("Narrow phone")
        content
            .frame(width: 768)
            .previewDisplayName("Tablet")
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
                                  pending: [],
                                  selectRoom: { _ in },
                                  detachRoom: { _ in },
                                  move: { _, _ in },
                                  visibilityChanged: { _, _ in },
                                  actions: { _ in EmptyView() })
        }
        .background(.compound.bgCanvasDefault)
    }
    
    private static var rooms: [HomeScreenRoom] {
        [RoomSummary].mockRoomsWithNotificationsState.map { HomeScreenRoom(summary: $0) }
    }
}
