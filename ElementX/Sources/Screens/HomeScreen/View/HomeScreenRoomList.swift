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
    
    @ObservedObject var context: HomeScreenViewModel.Context
    
    var body: some View {
        // Hide the room list when the search bar is focused but the query is empty
        // This works hand in hand with the room list service layer filtering and
        // avoids glitches when focusing the search bar
        if !context.viewState.shouldHideRoomList {
            let state = context.viewState
            if state.usesPinGrid, !state.sections.pinned.isEmpty {
                HomeScreenPinnedChats(rooms: state.sections.pinned,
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
            
            HomeScreenRoomCell(room: room,
                               isSelected: isSelected,
                               mediaProvider: context.mediaProvider,
                               action: context.send)
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    context.send(viewAction: .detachRoom(roomIdentifier: room.id))
                })
                .contextMenu { actions(room) }
                .accessibilityActions { actions(room) }
        }
    }
    
    @ViewBuilder
    private func actions(_ room: HomeScreenRoom) -> some View {
        Button {
            context.send(viewAction: room.badges.isDotShown ? .markRoomAsRead(roomIdentifier: room.id) : .markRoomAsUnread(roomIdentifier: room.id))
        } label: {
            Label(room.badges.isDotShown ? L10n.screenRoomlistMarkAsRead : L10n.screenRoomlistMarkAsUnread,
                  icon: room.badges.isDotShown ? \.markAsRead : \.markAsUnread)
        }
        .disabled(context.viewState.pendingRoomActions.contains(room.id))
        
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
        if !room.isTombstoned, !context.viewState.labelReadError {
            Menu {
                ForEach(context.viewState.labels) { label in
                    Button {
                        context.send(viewAction: .toggleLabel(roomID: room.id, labelID: label.id))
                    } label: {
                        Label(label.name, systemImage: label.roomIDs.contains(room.id) ? "checkmark" : "tag")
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
            Button {
                context.send(viewAction: .markRoomAsFavourite(roomIdentifier: room.id, isFavourite: !room.isFavourite))
            } label: {
                Label(room.isFavourite ? L10n.actionUnpin : L10n.actionPin,
                      icon: room.isFavourite ? \.unpin : \.pin)
            }
            
            if context.viewState.lowPriorityEnabled {
                Button {
                    context.send(viewAction: .setLowPriority(roomID: room.id, isLowPriority: !room.isLowPriority))
                } label: {
                    Label(room.isLowPriority ? UntranslatedL10n.screenRoomlistMoveToInbox : UntranslatedL10n.screenRoomlistMoveToLowPriority,
                          icon: room.isLowPriority ? \.arrowUp : \.arrowDown)
                }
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
