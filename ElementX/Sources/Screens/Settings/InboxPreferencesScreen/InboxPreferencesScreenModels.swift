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
        InboxSwipeAction.allCases.filter { bindings.available($0) == $0 }
    }
}

struct InboxPreferencesScreenViewStateBindings {
    let appSettings: AppSettings
    let supportsArchive: Bool
    
    var leadingAction: InboxSwipeAction {
        get { available(appSettings.inboxPreferences.leadingAction) }
        set { appSettings.inboxPreferences.leadingAction = newValue }
    }
    
    var trailingAction: InboxSwipeAction {
        get { available(appSettings.inboxPreferences.trailingAction) }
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
    
    var usesMinimalInbox: Bool {
        get { appSettings.inboxPreferences.usesMinimalInbox }
        set { appSettings.inboxPreferences.usesMinimalInbox = newValue }
    }
    
    var showsNetworkBadges: Bool {
        get { appSettings.inboxPreferences.displaysNetworkBadges }
        set { appSettings.inboxPreferences.showsNetworkBadges = newValue }
    }
    
    func available(_ action: InboxSwipeAction) -> InboxSwipeAction {
        guard action != .lowPriority || appSettings.lowPriorityFilterEnabled else { return .none }
        return action.availableAction(supportsArchive: supportsArchive)
    }
}

enum InboxPreferencesScreenViewAction { }
