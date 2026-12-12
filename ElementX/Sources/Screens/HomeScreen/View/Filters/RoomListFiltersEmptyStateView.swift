//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct InboxFolderEmptyView: View {
    let folder: InboxFolder
    let notice: HomeScreenViewState.FolderNotice
    let retry: () -> Void
    
    var body: some View {
        switch notice {
        case .loading:
            ProgressView(L10n.commonLoading)
        case .incomplete:
            ContentUnavailableView(UntranslatedL10n.screenRoomlistArchivePendingIos,
                                   systemImage: "arrow.triangle.2.circlepath",
                                   description: Text(UntranslatedL10n.screenRoomlistArchivePendingDetailIos))
        case .labelsUnavailable:
            ContentUnavailableView {
                Label(UntranslatedL10n.screenLabelReadFailedIos, systemImage: "tag")
            } actions: {
                Button(L10n.actionRetry, action: retry)
            }
        case .empty:
            emptyFolder
        }
    }
    
    @ViewBuilder private var emptyFolder: some View {
        switch folder {
        case .inbox:
            ContentUnavailableView(UntranslatedL10n.screenRoomlistEmptyInboxIos, systemImage: "tray", description: Text(UntranslatedL10n.screenRoomlistEmptyInboxDetailIos))
        case .archive:
            ContentUnavailableView(UntranslatedL10n.screenRoomlistEmptyArchiveIos, systemImage: "archivebox", description: Text(UntranslatedL10n.screenRoomlistEmptyArchiveDetailIos))
        case .drafts:
            ContentUnavailableView(UntranslatedL10n.screenRoomlistEmptyDraftsIos, systemImage: "doc", description: Text(UntranslatedL10n.screenRoomlistEmptyDraftsDetailIos))
        case .label:
            ContentUnavailableView(UntranslatedL10n.screenRoomlistEmptyLabelIos, systemImage: "tag", description: Text(UntranslatedL10n.screenRoomlistEmptyLabelDetailIos))
        }
    }
}

struct RoomListFiltersEmptyStateView: View {
    let state: RoomListFiltersState
    
    private var emptyStateTitle: String {
        if state.activeFilters.count == 1 {
            switch state.activeFilters[0] {
            case .unanswered:
                return UntranslatedL10n.screenRoomlistEmptyUnansweredIos
            case .unreads:
                return L10n.screenRoomlistFilterUnreadsEmptyStateTitle
            case .mentions:
                return L10n.screenRoomlistFilterMentionEmptyStateTitle
            case .people:
                return L10n.screenRoomlistFilterPeopleEmptyStateTitle
            case .rooms:
                return UntranslatedL10n.screenRoomlistEmptyGroupsIos
            case .favourites:
                return UntranslatedL10n.screenRoomlistEmptyPinsIos
            case .invites:
                return L10n.screenRoomlistFilterInvitesEmptyStateTitle
            case .lowPriority:
                return L10n.screenRoomlistFilterLowPriorityEmptyStateTitle
            }
        }
        return L10n.screenRoomlistFilterMixedEmptyStateTitle
    }
    
    private var emptyStateSubtitle: String {
        if state.activeFilters == [.unanswered] {
            return UntranslatedL10n.screenRoomlistUnansweredHintIos
        }
        if state.activeFilters.first == .favourites {
            return UntranslatedL10n.screenRoomlistPinHintIos
        }
        return L10n.screenRoomlistFilterMixedEmptyStateSubtitle
    }
    
    var body: some View {
        VStack(spacing: 24) {
            Text(emptyStateTitle)
                .multilineTextAlignment(.center)
                .font(.compound.headingSMSemibold)
                .foregroundColor(.compound.textPrimary)
            
            Text(emptyStateSubtitle)
                .multilineTextAlignment(.center)
                .font(.compound.bodyMD)
                .foregroundColor(.compound.textSecondary)
        }
        .padding(.horizontal, 60)
    }
}

struct RoomListFiltersEmptyStateView_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        VStack(spacing: 24) {
            ForEach(RoomListFilter.allCases) { filter in
                RoomListFiltersEmptyStateView(state: .init(activeFilters: [filter],
                                                           userSettings: .mock()))
            }
            RoomListFiltersEmptyStateView(state: .init(activeFilters: [.people, .favourites],
                                                       userSettings: .mock()))
        }
        .padding(.bottom)
        .previewLayout(.sizeThatFits)
    }
}
