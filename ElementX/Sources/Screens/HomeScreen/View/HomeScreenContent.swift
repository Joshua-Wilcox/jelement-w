//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import Sentry
import SwiftUI

struct HomeScreenContent: View {
    @ObservedObject var context: HomeScreenViewModel.Context
    let scrollViewAdapter: ScrollViewAdapter
    
    @State private var topSectionHeight: CGFloat = 0
    
    var body: some View {
        roomList
            .sentryTrace("\(Self.self)")
    }
    
    private var roomList: some View {
        GeometryReader { geometry in
            ScrollView {
                switch context.viewState.roomListMode {
                case .awaitingCachedRooms, .skeletons:
                    LazyVStack(spacing: 0) {
                        ForEach(context.viewState.visibleRooms) { room in
                            HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: context.mediaProvider, action: context.send)
                                .redacted(reason: .placeholder)
                                .shimmer() // Putting this directly on the LazyVStack creates an accordion animation on iOS 16.
                        }
                    }
                    .disabled(true)
                    // Laid out but hidden while awaiting so the rooms replace it without a growing animation.
                    .opacity(context.viewState.roomListMode == .awaitingCachedRooms ? 0 : 1)
                    .accessibilityRepresentation {
                        Text(L10n.commonLoading)
                    }
                case .empty:
                    HomeScreenEmptyStateLayout(minHeight: geometry.size.height) {
                        topSection
                        
                        HomeScreenEmptyStateView(context: context)
                            .layoutPriority(1)
                    }
                case .rooms:
                    LazyVStack(spacing: 0) {
                        Section {
                            if context.viewState.showsFolderEmptyState {
                                InboxFolderEmptyView(folder: context.viewState.folder, notice: context.viewState.folderNotice) { context.send(viewAction: .reloadLabels) }
                                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - topSectionHeight))
                            } else if context.viewState.shouldShowEmptyFilterState, context.filtersState.isFilterActive(.unanswered), !context.viewState.indexReady {
                                ProgressView(L10n.commonLoading)
                                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - topSectionHeight))
                            } else if context.viewState.shouldShowEmptyFilterState {
                                RoomListFiltersEmptyStateView(state: context.filtersState)
                                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - topSectionHeight))
                            } else {
                                HomeScreenRoomList(context: context)
                                    .environment(\.showsInboxNetworkBadges, context.viewState.preferences.showsNetworkBadges)
                                    .accessibilityAddTraits(.updatesFrequently)
                            }
                        } header: {
                            topSection
                        }
                    }
                    .inboxSwipeContainer()
                    .roomListSearchable(isEnabled: context.viewState.selection == nil && context.viewState.isRoomListSearchEnabled,
                                        isSearchFieldFocused: $context.isSearchFieldFocused,
                                        searchQuery: $context.searchQuery)
                }
            }
            .introspect(.scrollView, on: .supportedVersions) { scrollView in
                guard scrollView != scrollViewAdapter.scrollView else { return }
                scrollViewAdapter.scrollView = scrollView
            }
            .onChange(of: context.viewState.visibleRooms) {
                // We have been seeing a lot of issues around the room list not updating properly after
                // rooms shifting around:
                // * Tapping on the room list doesn't always take you to the right room  - https://github.com/element-hq/element-x-ios/issues/2386
                // * Big blank gaps in the room list - https://github.com/element-hq/element-x-ios/issues/3026
                //
                // We initially thought it's caused by the filters header or the geometry reader but
                // the problem is still reproducible without those.
                //
                // As a last attempt we will manually force it to update by shifting the
                // inner scroll view by a point every time the room list is updated
                DispatchQueue.main.async {
                    guard !scrollViewAdapter.isScrolling.value, let scrollView = scrollViewAdapter.scrollView else {
                        return
                    }
                    
                    let oldOffset = scrollView.contentOffset
                    var newOffset = scrollView.contentOffset
                    newOffset.y += 1
                    
                    scrollView.setContentOffset(newOffset, animated: false)
                    scrollView.setContentOffset(oldOffset, animated: false)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollDisabled(context.viewState.roomListMode == .skeletons || context.viewState.roomListMode == .awaitingCachedRooms)
            .scrollBounceBehavior(context.viewState.roomListMode == .empty ? .basedOnSize : .automatic)
            .animation(.elementDefault, value: context.viewState.roomListMode)
            .animation(.none, value: context.viewState.visibleRooms)
        }
    }
    
    @ViewBuilder
    private var topSection: some View {
        // An empty VStack causes glitches within the room list
        if context.viewState.selection == nil, context.viewState.shouldShowFilters || context.viewState.shouldShowBanner {
            VStack(spacing: 0) {
                if context.viewState.shouldShowFilters {
                    RoomListFiltersView(state: $context.filtersState,
                                        networks: context.viewState.selectedSpaceFilter == nil ? context.viewState.networks : [],
                                        selectedNetwork: context.viewState.selectedNetwork) { context.send(viewAction: .setNetwork($0)) }
                }
                
                if case let .show(state) = context.viewState.securityBannerMode {
                    HomeScreenRecoveryKeyConfirmationBanner(state: state, context: context)
                } else if context.viewState.shouldShowNewSoundBanner {
                    HomeScreenNewSoundBanner { context.send(viewAction: .dismissNewSoundBanner) }
                }
            }
            .background(Color.compound.bgCanvasDefault)
            .readHeight($topSectionHeight)
        }
    }
}

private extension View {
    @ViewBuilder
    func roomListSearchable(isEnabled: Bool, isSearchFieldFocused: Binding<Bool>, searchQuery: Binding<String>) -> some View {
        if isEnabled {
            isSearching(isSearchFieldFocused)
                .searchable(text: searchQuery, placement: .navigationBarDrawer(displayMode: .always))
                .compoundSearchField()
                .disableAutocorrection(true)
        } else {
            self
        }
    }
}
