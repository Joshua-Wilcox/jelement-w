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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    let room: HomeScreenRoom
    let isSelected: Bool
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void
    
    private var avatarSize: Avatars.Size {
        if case let .heroes(heroes) = room.avatar, heroes.count == 2 {
            return .custom(48)
        }
        return .custom(80)
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                avatar
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 3))
                layout {
                    Text(room.name)
                        .font(.compound.bodySMSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    unreadBadge
                    if room.badges.isMuteShown {
                        CompoundIcon(\.notificationsOffSolid, size: .xSmall, relativeTo: .compound.bodySM)
                            .foregroundStyle(.compound.iconSecondary)
                            .accessibilityLabel(L10n.a11yNotificationsMuted)
                    }
                }
                if room.badges.isDotShown, let message = room.displayedLastMessage, !message.characters.isEmpty {
                    Text(String(message.characters.prefix(80)))
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                        .lineLimit(2)
                        .padding(5)
                        .background(.compound.bgSubtleSecondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .top)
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
            .frame(width: 80, height: 80)
            .accessibilityHidden(true)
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
