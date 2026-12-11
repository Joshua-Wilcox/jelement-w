//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

struct InboxPreferencesScreenViewState: BindableState {
    let supportsArchive: Bool
    var bindings: InboxPreferencesScreenViewStateBindings
    
    var availableActions: [InboxSwipeAction] {
        InboxSwipeAction.allCases.filter { supportsArchive || $0 != .archive }
    }
}

struct InboxPreferencesScreenViewStateBindings {
    let appSettings: AppSettings
    let supportsArchive: Bool
    
    var leadingAction: InboxSwipeAction {
        get { appSettings.inboxPreferences.leadingAction.availableAction(supportsArchive: supportsArchive) }
        set { appSettings.inboxPreferences.leadingAction = newValue }
    }
    
    var trailingAction: InboxSwipeAction {
        get { appSettings.inboxPreferences.trailingAction.availableAction(supportsArchive: supportsArchive) }
        set { appSettings.inboxPreferences.trailingAction = newValue }
    }
    
    var allowsFullSwipe: Bool {
        get { appSettings.inboxPreferences.allowsFullSwipe }
        set { appSettings.inboxPreferences.allowsFullSwipe = newValue }
    }
    
    var showsPinnedChats: Bool {
        get { appSettings.inboxPreferences.showsPinnedChats }
        set { appSettings.inboxPreferences.showsPinnedChats = newValue }
    }
    
    var showsNetworkBadges: Bool {
        get { appSettings.inboxPreferences.showsNetworkBadges }
        set { appSettings.inboxPreferences.showsNetworkBadges = newValue }
    }
}

enum InboxPreferencesScreenViewAction { }
