//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct HomeScreenRoomList: View {
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    
    @State private var openRoomID: String?
    @ObservedObject var context: HomeScreenViewModel.Context
    
    var body: some View {
        // Hide the room list when the search bar is focused but the query is empty
        // This works hand in hand with the room list service layer filtering and
        // avoids glitches when focusing the search bar
        if !context.viewState.shouldHideRoomList {
            let state = context.viewState
            if state.usesPinGrid, !state.sections.pinned.isEmpty {
                HomeScreenPinnedChats(rooms: state.sections.pinned,
                                      selection: state.selection,
                                      toggle: { context.send(viewAction: .selection(.toggle($0))) },
                                      selectedRoomID: state.selectedRoomID,
                                      mediaProvider: context.mediaProvider,
                                      pending: state.pendingRoomActions.union(state.pendingTagRoomIDs),
                                      selectRoom: { context.send(viewAction: .selectRoom(roomIdentifier: $0)) },
                                      detachRoom: { context.send(viewAction: .detachRoom(roomIdentifier: $0)) },
                                      move: { context.send(viewAction: .movePin($0, to: $1)) },
                                      visibilityChanged: { visibilityChanged($0, pinned: true, visible: $1) },
                                      actions: actions)
            }
            ForEach(state.usesPinGrid ? state.sections.unpinned : state.rooms) { room in
                row(room)
                    .onScrollVisibilityChange(threshold: 0.05) { visibilityChanged(room.id, pinned: false, visible: $0) }
                    .onDisappear { visibilityChanged(room.id, pinned: false, visible: false) }
            }
        }
    }
    
    private func visibilityChanged(_ id: String, pinned: Bool, visible: Bool) {
        context.send(viewAction: .roomVisibilityChanged(id: id, pinned: pinned, visible: visible))
    }
    
    @ViewBuilder
    private func row(_ room: HomeScreenRoom) -> some View {
        if let selection = context.viewState.selection {
            if room.isSelectable {
                HomeScreenRoomCell(room: room, checked: selection.ids.contains(room.id), isSelected: false, mediaProvider: context.mediaProvider) { _ in
                    context.send(viewAction: .selection(.toggle(room.id)))
                }
                .disabled(selection.progress != nil)
            } else if room.type == .room {
                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: context.mediaProvider) { _ in }
                    .disabled(true)
            } else {
                regularRow(room).disabled(true).accessibilityHidden(true)
            }
        } else {
            regularRow(room)
        }
    }
    
    @ViewBuilder
    private func regularRow(_ room: HomeScreenRoom) -> some View {
        switch room.type {
        case .placeholder:
            HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: context.mediaProvider, action: context.send)
                .redacted(reason: .placeholder)
        case .invite:
            HomeScreenInviteCell(room: room, context: context, hideInviteAvatars: context.viewState.hideInviteAvatars)
        case .knock:
            HomeScreenKnockedCell(room: room, context: context)
        case .room:
            let isSelected = context.viewState.selectedRoomID == room.id
            
            let state = context.viewState
            let pending = state.pendingRoomActions.contains(room.id) || state.pendingTagRoomIDs.contains(room.id) || state.archive.busyRoomIDs.contains(room.id)
            HomeScreenRoomCell(room: room,
                               isSelected: isSelected,
                               mediaProvider: context.mediaProvider,
                               action: context.send)
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    context.send(viewAction: .detachRoom(roomIdentifier: room.id))
                })
                .contextMenu { actions(room) }
                .accessibilityActions { actions(room) }
                .modifier(InboxRowSwipeActions(openRoomID: $openRoomID,
                                               roomID: room.id,
                                               leading: swipeAction(state.preferences.leadingAction, room: room),
                                               trailing: swipeAction(state.preferences.trailingAction, room: room),
                                               allowsFullSwipe: state.preferences.allowsFullSwipe,
                                               isEnabled: !pending))
        }
    }
    
    private func swipeAction(_ preference: InboxSwipeAction, room: HomeScreenRoom) -> InboxRowAction? {
        let state = context.viewState
        switch preference.availableAction(supportsArchive: state.supportsArchive) {
        case .none:
            return nil
        case .readState:
            let read = room.badges.isDotShown
            return .init(title: read ? L10n.screenRoomlistMarkAsRead : L10n.screenRoomlistMarkAsUnread,
                         icon: read ? \.markAsRead : \.markAsUnread, tint: JelementStyle.accentFill) {
                context.send(viewAction: read ? .markRoomAsRead(roomIdentifier: room.id) : .markRoomAsUnread(roomIdentifier: room.id))
            }
        case .favourite:
            return .init(title: room.isFavourite ? L10n.actionUnpin : L10n.actionPin,
                         icon: room.isFavourite ? \.unpin : \.pin, tint: .indigo) {
                context.send(viewAction: .markRoomAsFavourite(roomIdentifier: room.id, isFavourite: !room.isFavourite))
            }
        case .lowPriority:
            guard state.lowPriorityEnabled else { return nil }
            return .init(title: room.isLowPriority ? UntranslatedL10n.screenRoomlistMoveToInbox : UntranslatedL10n.screenRoomlistMoveToLowPriority,
                         icon: room.isLowPriority ? \.arrowUp : \.arrowDown, tint: .gray) {
                context.send(viewAction: .setLowPriority(roomID: room.id, isLowPriority: !room.isLowPriority))
            }
        case .mute:
            return .init(title: room.badges.isMuteShown ? L10n.commonUnmute : L10n.commonMute,
                         icon: room.badges.isMuteShown ? \.notifications : \.notificationsOff, tint: .indigo) {
                context.send(viewAction: .setMuted(roomID: room.id, muted: !room.badges.isMuteShown))
            }
        case .archive:
            let restore = state.archive.archivedRoomIDs.contains(room.id)
            return .init(title: restore ? UntranslatedL10n.screenRoomlistRestoreIos : UntranslatedL10n.screenRoomlistArchiveIos,
                         icon: restore ? \.arrowUp : \.folder, tint: JelementStyle.accentFill) {
                context.send(viewAction: .archive(roomID: room.id, restore: restore))
            }
        }
    }
    
    private func actionButton(_ action: InboxRowAction) -> some View {
        Button(action: action.perform) {
            Label(action.title, icon: action.icon)
        }
    }
    
    @ViewBuilder
    private func actions(_ room: HomeScreenRoom) -> some View {
        if let read = swipeAction(.readState, room: room) {
            actionButton(read)
                .disabled(context.viewState.pendingRoomActions.contains(room.id))
        }
        
        if context.viewState.supportsArchive {
            let archived = context.viewState.archive.archivedRoomIDs.contains(room.id)
            Button {
                context.send(viewAction: .archive(roomID: room.id, restore: archived))
            } label: {
                Label(archived ? UntranslatedL10n.screenRoomlistRestoreIos : UntranslatedL10n.screenRoomlistArchiveIos,
                      systemImage: archived ? "tray.and.arrow.up" : "archivebox")
            }
            .disabled(context.viewState.pendingRoomActions.contains(room.id) || context.viewState.pendingTagRoomIDs.contains(room.id) ||
                context.viewState.archive.busyRoomIDs.contains(room.id))
        }
        if let mute = swipeAction(.mute, room: room) {
            actionButton(mute)
                .disabled(context.viewState.pendingRoomActions.contains(room.id))
        }
        if !room.isTombstoned, !context.viewState.labelReadError {
            Menu {
                ForEach(context.viewState.labels) { label in
                    Button {
                        context.send(viewAction: .toggleLabel(roomID: room.id, labelID: label.id))
                    } label: {
                        Label(label.displayName(in: context.viewState.labels), systemImage: label.roomIDs.contains(room.id) ? "checkmark" : "tag")
                    }
                }
                Button {
                    context.send(viewAction: .label(.init(roomIDs: [room.id])))
                } label: {
                    Label(UntranslatedL10n.screenLabelNewIos, systemImage: "plus")
                }
            } label: {
                Label(UntranslatedL10n.screenInboxMenuLabelsIos, systemImage: "tag")
            }
        }
        
        if supportsMultipleWindows {
            Button {
                context.send(viewAction: .detachRoom(roomIdentifier: room.id))
            } label: {
                Label("Open in new window", icon: \.spotlight)
            }
        }
        
        Group {
            if let pin = swipeAction(.favourite, room: room) {
                actionButton(pin)
            }
            if let priority = swipeAction(.lowPriority, room: room) {
                actionButton(priority)
            }
        }
        .disabled(context.viewState.pendingRoomActions.contains(room.id) || context.viewState.pendingTagRoomIDs.contains(room.id))
        
        Button {
            context.send(viewAction: .showRoomDetails(roomIdentifier: room.id))
        } label: {
            Label(L10n.commonSettings, icon: \.settings)
        }
        
        if context.viewState.reportRoomEnabled {
            Button(role: .destructive) {
                context.send(viewAction: .reportRoom(roomIdentifier: room.id))
            } label: {
                Label(L10n.actionReportRoom, icon: \.chatProblem)
            }
        }
        
        Button(role: .destructive) {
            context.send(viewAction: .leaveRoom(roomIdentifier: room.id))
        } label: {
            Label(L10n.actionLeaveRoom, icon: \.leave)
        }
    }
}
