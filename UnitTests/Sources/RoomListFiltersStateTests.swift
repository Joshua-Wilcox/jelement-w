//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

final class RoomListFiltersStateTests {
    var userSettings: UserSettings
    var state: RoomListFiltersState
    let defaultFilters = RoomListFilter.allCases.filter { $0 != .mentions }
    
    init() {
        userSettings = UserSettings.mock()
        state = RoomListFiltersState(userSettings: userSettings)
    }
    
    @Test("No filters are active and the default filters are available")
    func initialState() {
        #expect(!state.isFiltering)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == defaultFilters)
    }
    
    @Test("Activating and deactivating a filter updates the available filters")
    func setAndUnsetFilters() {
        state.activateFilter(.unreads)
        #expect(state.isFiltering)
        #expect(state.activeFilters == [.unreads])
        #expect(state.availableFilters == [.unanswered, .favourites, .people, .rooms, .lowPriority])
        state.deactivateFilter(.unreads)
        #expect(!state.isFiltering)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == defaultFilters)
    }
    
    @Test("Filters that can't be combined with an active filter are hidden")
    func mutuallyExclusiveFilters() {
        state.activateFilter(.people)
        #expect(state.isFiltering)
        #expect(state.activeFilters == [.people])
        #expect(state.availableFilters == [.unreads, .unanswered, .favourites, .lowPriority])
        
        state.deactivateFilter(.people)
        #expect(!state.isFiltering)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == defaultFilters)
        
        state.activateFilter(.rooms)
        #expect(state.isFiltering)
        #expect(state.activeFilters == [.rooms])
        #expect(state.availableFilters == [.unreads, .favourites, .lowPriority])
        
        state.activateFilter(.unreads)
        #expect(state.isFiltering)
        #expect(state.activeFilters == [.rooms, .unreads])
        #expect(state.availableFilters == [.favourites, .lowPriority])
    }
    
    @Test("Activating a filter that can't be combined with an active one is ignored")
    func ignoresIncompatibleFilter() {
        state.activateFilter(.people)
        state.activateFilter(.invites)
        
        #expect(state.activeFilters == [.people])
    }
    
    @Test("Clearing the filters brings back the default filters")
    func clearFilters() {
        state.activateFilter(.people)
        #expect(state.activeFilters == [.people])
        #expect(state.availableFilters == [.unreads, .unanswered, .favourites, .lowPriority])
        
        state.activateFilter(.unreads)
        #expect(state.activeFilters == [.people, .unreads])
        #expect(state.availableFilters == [.unanswered, .favourites, .lowPriority])
        
        state.activateFilter(.favourites)
        #expect(state.activeFilters == [.people, .unreads, .favourites])
        #expect(state.availableFilters == [.unanswered])
        
        state.clearFilters()
        #expect(!state.isFiltering)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == defaultFilters)
    }
    
    @Test("The available filters keep their order as filters are toggled")
    func order() {
        state.activateFilter(.favourites)
        #expect(state.activeFilters == [.favourites])
        #expect(state.availableFilters == [.unreads, .unanswered, .people, .rooms])
        
        state.deactivateFilter(.favourites)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == defaultFilters)
        
        state.activateFilter(.rooms)
        #expect(state.activeFilters == [.rooms])
        #expect(state.availableFilters == [.unreads, .favourites, .lowPriority])
        
        state.activateFilter(.unreads)
        #expect(state.activeFilters == [.rooms, .unreads])
        #expect(state.availableFilters == [.favourites, .lowPriority])
        
        state.deactivateFilter(.unreads)
        #expect(state.activeFilters == [.rooms])
        #expect(state.availableFilters == [.unreads, .favourites, .lowPriority])
    }
    
    @Test("The invites filter comes first while there are invites, is hidden when there are none and keeps its place when they aren't checked")
    func invitesOrder() {
        let filtersWithoutInvites = defaultFilters.filter { $0 != .invites }
        state.hasInvites = false
        #expect(state.availableFilters == filtersWithoutInvites)
        
        state.hasInvites = true
        #expect(state.availableFilters == [.invites] + filtersWithoutInvites)
        
        state.activateFilter(.unreads)
        #expect(state.availableFilters == [.unanswered, .favourites, .people, .rooms, .lowPriority])
        
        state.deactivateFilter(.unreads)
        state.hasInvites = false
        #expect(state.availableFilters == filtersWithoutInvites)
        
        state.hasInvites = nil
        #expect(state.availableFilters == defaultFilters)
    }
    
    @Test("Unanswered excludes groups and invites and clears when a Space is selected")
    func unanswered() {
        #expect(state.availableFilters.prefix(2) == [.unreads, .unanswered])
        state.activateFilter(.unanswered)
        #expect(state.activeFilters == [.unanswered])
        #expect(!state.availableFilters.contains(.rooms))
        #expect(!state.availableFilters.contains(.invites))
        state.activateFilter(.unreads)
        state.isSpaceSelected = true
        #expect(state.activeFilters == [.unreads])
        #expect(!state.availableFilters.contains(.unanswered))
        state.activateFilter(.unanswered)
        #expect(state.activeFilters == [.unreads])
        state.isSpaceSelected = false
        #expect(state.availableFilters.contains(.unanswered))
    }
    
    // MARK: Low Priority feature flag
    
    @Test("Low Priority can be disabled and is otherwise exclusive with Favourites and Invites")
    func lowPriority() {
        userSettings.app.lowPriorityFilterEnabled = false
        #expect(!state.availableFilters.contains(.lowPriority))
        userSettings.app.lowPriorityFilterEnabled = true
        #expect(state.availableFilters == defaultFilters)
        
        state.activateFilter(.lowPriority)
        #expect(state.activeFilters == [.lowPriority])
        #expect(state.availableFilters == [.unreads, .unanswered, .people, .rooms])
    }
    
    // MARK: Mentions feature flag
    
    /// Don't forget to add .mentions into the mix above when enabling the feature.
    @Test("The mentions filter is available when its feature flag is on")
    func withMentionsFeature() {
        enableMentionsFeature()
        #expect(!state.isFiltering)
        #expect(state.activeFilters == [])
        #expect(state.availableFilters == [.unreads, .unanswered, .mentions, .favourites, .people, .rooms, .invites, .lowPriority])
        
        state.activateFilter(.mentions)
        #expect(state.isFiltering)
        #expect(state.activeFilters == [.mentions])
        #expect(state.availableFilters == [.unreads, .unanswered, .favourites, .people, .rooms, .lowPriority])
    }
    
    // MARK: - Helpers
    
    private func enableMentionsFeature() {
        userSettings.app.mentionsFilterEnabled = true
        state = RoomListFiltersState(userSettings: userSettings)
    }
}
