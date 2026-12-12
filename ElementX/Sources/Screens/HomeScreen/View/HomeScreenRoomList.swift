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
            content
        }
    }
    
    private var content: some View {
        ForEach(context.viewState.visibleRooms) { room in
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
                    .contextMenu {
                        Button {
                            context.send(viewAction: room.badges.isDotShown ? .markRoomAsRead(roomIdentifier: room.id) : .markRoomAsUnread(roomIdentifier: room.id))
                        } label: {
                            Label(room.badges.isDotShown ? L10n.screenRoomlistMarkAsRead : L10n.screenRoomlistMarkAsUnread,
                                  icon: room.badges.isDotShown ? \.markAsRead : \.markAsUnread)
                        }
                        .disabled(context.viewState.pendingRoomActions.contains(room.id))
                        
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
                                Label(room.isFavourite ? L10n.commonFavourited : L10n.commonFavourite,
                                      icon: room.isFavourite ? \.favouriteSolid : \.favourite)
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
        }
    }
}
