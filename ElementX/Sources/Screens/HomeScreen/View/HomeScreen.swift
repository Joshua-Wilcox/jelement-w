//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import Sentry
import SwiftUI

struct HomeScreen: View {
    @Environment(\.isInSidebar) private var isInSidebar
    @Environment(\.scenePhase) private var scenePhase
    
    @ObservedObject var context: HomeScreenViewModel.Context
    
    @State private var scrollViewAdapter = ScrollViewAdapter()
    
    @Namespace private var navigationTransitionNamespace
    private enum NavigationTransitionSourceID {
        case spaceFilters
    }
    
    var body: some View {
        HomeScreenContent(context: context, scrollViewAdapter: scrollViewAdapter)
            .alert(item: $context.alertInfo)
            .alert(item: $context.leaveRoomAlertItem,
                   actions: leaveRoomAlertActions,
                   message: leaveRoomAlertMessage)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(Compound.supportsGlass || context.viewState.selection != nil ? .inline : .automatic)
            .toolbar {
                if context.viewState.selection != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.actionCancel) { context.send(viewAction: .selection(.cancel)) }
                    }
                } else {
                    toolbar
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !context.viewState.tagRetries.isEmpty {
                    tagRetries
                }
                if let selection = context.viewState.selection {
                    InboxSelectionBar(selection: selection, state: context.viewState) { context.send(viewAction: .selection($0)) }
                }
            }
            .environment(context.viewState.typing)
            .onDisappear {
                context.send(viewAction: .screenDisappeared)
                cancelSelection()
            }
            .onChange(of: scenePhase, initial: true) {
                context.send(viewAction: .sceneActive(scenePhase == .active))
                if scenePhase == .background { cancelSelection() }
            }
            .onChange(of: context.viewState.selectedRoomID) { cancelSelection() }
            .onChange(of: context.viewState.bindings.filtersState.activeFilters) { cancelSelection() }
            .onChange(of: context.viewState.usesPinGrid) { cancelSelection() }
            .onChange(of: context.viewState.selectedSpaceFilter) { cancelSelection() }
            .toolbarRole(Compound.supportsGlass ? .editor : .automatic)
            .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
            .track(screen: .Home)
            .tint(JelementStyle.accent)
            .sentryTrace("\(Self.self)")
            .sheet(item: $context.spaceFiltersViewModel) { vm in
                ChatsSpaceFiltersScreen(context: vm.context)
                    .navigationTransition(.zoom(sourceID: NavigationTransitionSourceID.spaceFilters,
                                                in: navigationTransitionNamespace))
            }
            .sheet(isPresented: $context.isPresentingMultiAccountAnnouncement) {
                MultiAccountAnnouncementView(context: context)
                    .onAppear { context.send(viewAction: .multiAccountAnnouncementAppeared) }
            }
            .onAppear { context.send(viewAction: .screenAppeared) }
    }
    
    private var tagRetries: some View {
        let retries = context.viewState.tagRetries
        return HStack(spacing: 12) {
            if let status = retries.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.name ?? status.roomID).font(.compound.bodySMSemibold).lineLimit(1)
                    Text(status.phase == .retryFailed ? UntranslatedL10n.screenRoomDetailsErrorRetryTagIos : UntranslatedL10n.screenRoomlistWaitingForSyncIos)
                        .font(.compound.bodySM)
                }
                if retries.count == 1 {
                    Button(L10n.actionRetry) { context.send(viewAction: .retryTag(roomID: status.roomID, id: status.id)) }
                        .buttonStyle(.compound(.tertiary, size: .small))
                } else {
                    Menu(L10n.actionRetry) {
                        ForEach(retries) { item in
                            Button(item.name ?? item.roomID) { context.send(viewAction: .retryTag(roomID: item.roomID, id: item.id)) }
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color.compound.bgCanvasDefault)
    }
    
    // MARK: - Private
    
    private func cancelSelection() {
        if context.viewState.selection != nil { context.send(viewAction: .selection(.cancel)) }
    }
    
    private var title: String {
        if let selection = context.viewState.selection {
            UntranslatedL10n.screenLabelSelectedIos(selection.ids.count)
        } else if let selectedSpace = context.viewState.selectedSpaceFilter {
            selectedSpace.room.name
        } else {
            context.viewState.folderTitle
        }
    }
    
    @ViewBuilder
    private var folderMenu: some View {
        let state = context.viewState
        if state.canBeginSelection {
            Button {
                context.send(viewAction: .selection(.begin))
            } label: {
                Label(UntranslatedL10n.screenRoomlistSelectChatsIos, systemImage: "checkmark.circle")
            }
            Divider()
        }
        if case .label(let id) = state.folder, !state.labelReadError {
            Button {
                context.send(viewAction: .label(.init(id: id)))
            } label: {
                Label(UntranslatedL10n.screenLabelEditIos, systemImage: "pencil")
            }
            Divider()
        }
        folderButton(.inbox, symbol: "tray")
        folderButton(.drafts, symbol: "doc")
        if state.supportsArchive { folderButton(.archive, symbol: "archivebox") }
        if state.lowPriorityEnabled {
            Button {
                context.send(viewAction: .showInbox(.filter(.lowPriority)))
            } label: {
                Label(RoomListFilter.lowPriority.localizedName, systemImage: "arrow.down.circle")
            }
        }
        Section(UntranslatedL10n.screenInboxMenuLabelsIos) {
            if state.labelReadError {
                Button(UntranslatedL10n.screenLabelRetryIos) { context.send(viewAction: .reloadLabels) }
            } else {
                ForEach(state.labels) { label in
                    folderButton(.label(label.id), symbol: "tag")
                }
                Button {
                    context.send(viewAction: .label(.init()))
                } label: {
                    Label(UntranslatedL10n.screenLabelNewIos, systemImage: "plus")
                }
            }
        }
    }
    
    private func folderButton(_ folder: InboxFolder, symbol: String) -> some View {
        Button {
            context.send(viewAction: .showInbox(.folder(folder)))
        } label: {
            Label(folder.title(in: context.viewState.labels), systemImage: folder == context.viewState.folder ? "checkmark" : symbol)
        }
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: Compound.supportsGlass ? .title : .navigationBarLeading) {
            HStack(spacing: isInSidebar ? 8 : 12) {
                // The settings button is inside the title on iOS 26 to workaround a
                // weird liquid glass transition when pushing/popping a room.
                settingsButton
                    .buttonStyle(.borderless)
                
                Menu {
                    folderMenu
                } label: {
                    HStack(spacing: 5) {
                        if #available(iOS 26, *) {
                            Text(title)
                                .font(isInSidebar ? .compound.bodyLGSemibold : .compound.headingLGBold)
                                .lineLimit(1)
                                .minimumScaleFactor(isInSidebar ? 0.8 : 0.6)
                                .foregroundStyle(.compound.textPrimary)
                        }
                        Image(systemName: "chevron.down.circle.fill")
                            .font(.body.weight(.medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.compound.textSecondary)
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(title)
                .accessibilityIdentifier(A11yIdentifiers.homeScreen.folderMenu)
            }
        }
        .backportSharedBackgroundVisibility(.hidden)
        
        ToolbarItem(placement: .primaryAction) {
            if #available(iOS 26, *) {
                newRoomButton
            } else {
                newRoomButton
                    .buttonStyle(.compound(.super, size: .toolbarIcon))
            }
        }
        
        if context.viewState.shouldShowSpaceFilters, !context.viewState.inFolder {
            if #available(iOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            
            ToolbarItem(placement: .primaryAction) {
                SpaceFiltersButton(selected: context.viewState.selectedSpaceFilter != nil) {
                    context.send(viewAction: .spaceFilters)
                }
                .matchedTransitionSource(id: NavigationTransitionSourceID.spaceFilters,
                                         in: navigationTransitionNamespace)
            }
        }
    }
    
    private var settingsButton: some View {
        AvatarSettingsButton(userProfile: context.viewState.userProfile,
                             mediaProvider: context.mediaProvider) {
            context.send(viewAction: .showSettings)
        }
    }
    
    @ViewBuilder
    private var newRoomButton: some View {
        switch context.viewState.roomListMode {
        case .empty, .rooms:
            Button {
                context.send(viewAction: .startChat)
            } label: {
                JelementStyle.Inbox.composeIcon
            }
            .accessibilityLabel(L10n.actionStartChat)
            .accessibilityIdentifier(A11yIdentifiers.homeScreen.startChat)
        default:
            EmptyView()
        }
    }
    
    @ViewBuilder
    private func leaveRoomAlertActions(_ item: LeaveRoomAlertItem) -> some View {
        Button(item.cancelTitle, role: .cancel) { }
        Button(item.confirmationTitle, role: .destructive) {
            context.send(viewAction: .confirmLeaveRoom(roomIdentifier: item.roomID))
        }
    }
    
    private func leaveRoomAlertMessage(_ item: LeaveRoomAlertItem) -> some View {
        Text(item.subtitle)
    }
    
    private struct SpaceFiltersButton: View {
        @Environment(\.isInSidebar) private var isInSidebar
        
        var selected = false
        var action: () -> Void
        
        /// Design prefers the custom style over the system's styling of a Toggle within a toolbar,
        /// however Glass isn't supported for toolbar buttons in the sidebar on iPadOS 26 (likely due
        /// to glass on glass being discouraged by Apple), so we need to handle our styling accordingly.
        var shouldUseGlassButtonStyle: Bool {
            !isInSidebar
        }
        
        var body: some View {
            if #available(iOS 26, *), shouldUseGlassButtonStyle {
                if selected {
                    content
                        .backportButtonStyleGlassProminent()
                        .tint(JelementStyle.accentFill)
                } else {
                    content
                }
            } else {
                if selected {
                    content
                        .buttonStyle(.compound(.primary, size: .toolbarIcon))
                } else {
                    content
                        .buttonStyle(.compound(.tertiary, size: .toolbarIcon))
                }
            }
        }
        
        private var content: some View {
            Button {
                action()
            } label: {
                CompoundIcon(\.filter)
            }
            .accessibilityLabel(L10n.screenRoomlistYourSpaces)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(A11yIdentifiers.homeScreen.spaceFilters)
        }
    }
}

// MARK: - Previews

struct HomeScreen_Previews: PreviewProvider, TestablePreview {
    static let loadingViewModel = viewModel(.skeletons)
    static let emptyViewModel = viewModel(.empty)
    static let loadedViewModel = viewModel(.rooms)
    
    static let lowPriorityViewModel: HomeScreenViewModel = {
        let viewModel = Self.viewModel(.rooms, rooms: [.mock(id: "quiet", name: "Weekend reading", isLowPriority: true)])
        viewModel.context.filtersState.activateFilter(.lowPriority)
        return viewModel
    }()
    
    static var previews: some View {
        ElementNavigationStack {
            HomeScreen(context: loadingViewModel.context)
        }
        .snapshotPreferences(expect: loadingViewModel.context.$viewState.map { state in
            state.roomListMode == .skeletons
        })
        .previewDisplayName("Loading")
        
        ElementNavigationStack {
            HomeScreen(context: emptyViewModel.context)
        }
        .snapshotPreferences(expect: emptyViewModel.context.$viewState.map { state in
            state.roomListMode == .empty
        })
        .previewDisplayName("Empty")
        
        ElementNavigationStack {
            HomeScreen(context: loadedViewModel.context)
        }
        .snapshotPreferences(expect: loadedViewModel.context.$viewState.map { state in
            state.roomListMode == .rooms
        })
        .previewDisplayName("Loaded")
        
        ElementNavigationStack {
            HomeScreen(context: lowPriorityViewModel.context)
        }
        .snapshotPreferences(expect: lowPriorityViewModel.context.$viewState.map { $0.rooms.first?.isLowPriority == true })
        .previewDisplayName("Low Priority")
    }
    
    static func viewModel(_ mode: HomeScreenRoomListMode, rooms: [RoomSummary] = .mockRooms) -> HomeScreenViewModel {
        let userID = "@alice:example.com"
        
        let roomSummaryProviderState: RoomSummaryProviderMockConfigurationState = switch mode {
        case .awaitingCachedRooms, .skeletons:
            .loading
        case .empty:
            .loaded([])
        case .rooms:
            .loaded(rooms)
        }
        
        let clientProxy = ClientProxyMock(.init(userID: userID,
                                                roomSummaryProvider: RoomSummaryProviderMock(.init(state: roomSummaryProviderState))))
        
        let userSession = UserSessionMock(.init(clientProxy: clientProxy))
        
        return HomeScreenViewModel(userSession: userSession,
                                   availableSessionsPublisher: .init([.init(userSession: userSession)]),
                                   selectedRoomPublisher: CurrentValueSubject<String?, Never>(nil).asCurrentValuePublisher(),
                                   analyticsService: AnalyticsServiceMock(.init()),
                                   bugReportService: BugReportServiceMock(.init()),
                                   userIndicatorController: UserIndicatorControllerMock())
    }
}
