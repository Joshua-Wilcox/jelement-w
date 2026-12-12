//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct InboxPreferencesTests {
    @Test("Preferences persist through a new settings instance without affecting unrelated choices")
    func storedPreferences() {
        let store = VolatileUserDefaults()
        let settings = AppSettings(store: store)
        #expect(settings.inboxPreferences == InboxPreferences())
        
        settings.inboxPreferences.usesMinimalInbox = true
        settings.inboxPreferences.leadingAction = .lowPriority
        settings.inboxPreferences.trailingAction = .mute
        settings.inboxPreferences.allowsFullSwipe = false
        settings.inboxPreferences.showsPinnedChats = false
        
        let restored = AppSettings(store: store).inboxPreferences
        #expect(restored.usesMinimalInbox)
        #expect(restored.leadingAction == .lowPriority)
        #expect(restored.trailingAction == .mute)
        #expect(!restored.allowsFullSwipe)
        #expect(!restored.showsPinnedChats)
        #expect(restored.showsNetworkBadges)
    }
    
    @Test("Older or unknown action fields fall back independently while valid choices survive")
    func unknownFields() throws {
        let data = Data(#"{"leadingAction":"futureAction","trailingAction":"none","showsPinnedChats":false}"#.utf8)
        let preferences = try JSONDecoder().decode(InboxPreferences.self, from: data)
        
        #expect(!preferences.usesMinimalInbox)
        #expect(preferences.displaysNetworkBadges)
        #expect(preferences.leadingAction == .readState)
        #expect(preferences.trailingAction == .none)
        #expect(!preferences.showsPinnedChats)
        #expect(preferences.allowsFullSwipe)
        #expect(preferences.showsNetworkBadges)
    }
    
    @Test("Minimal inbox temporarily hides badges without changing the saved choice", arguments: [true, false])
    func minimalInbox(badges: Bool) {
        let settings = AppSettings.volatile()
        settings.inboxPreferences.showsNetworkBadges = badges
        let viewModel = InboxPreferencesScreenViewModel(appSettings: settings, supportsArchive: true)
        #expect(!viewModel.context.usesMinimalInbox)
        #expect(viewModel.context.showsNetworkBadges == badges)
        
        viewModel.context.usesMinimalInbox = true
        #expect(settings.inboxPreferences.usesMinimalInbox)
        #expect(!viewModel.context.showsNetworkBadges)
        #expect(settings.inboxPreferences.showsNetworkBadges == badges)
        
        viewModel.context.usesMinimalInbox = false
        #expect(viewModel.context.showsNetworkBadges == badges)
    }
    
    @Test("Archive has a usable fallback on other accounts without changing the stored choice")
    func unsupportedArchive() {
        let settings = AppSettings.volatile()
        let viewModel = InboxPreferencesScreenViewModel(appSettings: settings, supportsArchive: false)
        #expect(settings.inboxPreferences.trailingAction == .archive)
        #expect(viewModel.context.trailingAction == .favourite)
        #expect(!viewModel.context.viewState.availableActions.contains(.archive))
        
        viewModel.context.leadingAction = .mute
        
        #expect(settings.inboxPreferences.leadingAction == .mute)
        #expect(settings.inboxPreferences.trailingAction == .archive)
        #expect(settings.inboxPreferences.trailingAction.availableAction(supportsArchive: true) == .archive)
    }
    
    @Test("An unavailable Low Priority action is hidden without losing the saved preference")
    func lowPriorityDisabled() {
        let settings = AppSettings.volatile()
        settings.inboxPreferences.leadingAction = .lowPriority
        settings.lowPriorityFilterEnabled = false
        let viewModel = InboxPreferencesScreenViewModel(appSettings: settings, supportsArchive: true)
        #expect(!viewModel.context.viewState.availableActions.contains(.lowPriority))
        #expect(viewModel.context.leadingAction == .none)
        #expect(settings.inboxPreferences.leadingAction == .lowPriority)
        settings.lowPriorityFilterEnabled = true
        #expect(viewModel.context.leadingAction == .lowPriority)
    }
    
    @Test("Inbox controls update the stored preferences and can turn off either swipe")
    func preferenceBindings() {
        let settings = AppSettings.volatile()
        let viewModel = InboxPreferencesScreenViewModel(appSettings: settings, supportsArchive: true)
        #expect(viewModel.context.viewState.availableActions.contains(.archive))
        #expect(viewModel.context.showsNetworkBadges)
        
        viewModel.context.leadingAction = .none
        viewModel.context.trailingAction = .none
        viewModel.context.showsNetworkBadges = false
        
        #expect(settings.inboxPreferences.leadingAction == .none)
        #expect(settings.inboxPreferences.trailingAction == .none)
        #expect(!settings.inboxPreferences.showsNetworkBadges)
        #expect(settings.inboxPreferences.showsPinnedChats)
    }
}
