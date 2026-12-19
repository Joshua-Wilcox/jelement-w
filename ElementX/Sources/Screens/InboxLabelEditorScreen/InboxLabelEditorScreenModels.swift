// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Foundation

struct InboxLabelEditorScreenViewState: BindableState {
    let editing: Bool
    var unavailable: Bool
    var loaded = false
    var rooms: [RoomSummary] = []
    var unavailableRooms: [RoomSummary] = []
    var bindings: InboxLabelEditorScreenBindings
    
    var matches: [RoomSummary] {
        let query = bindings.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rooms }
        return rooms.filter { room in
            room.name.localizedStandardContains(query) || room.canonicalAlias?.localizedStandardContains(query) == true ||
                room.heroes.contains { $0.displayName?.localizedStandardContains(query) == true }
        }
    }
}

struct InboxLabelEditorScreenBindings {
    var draft: InboxLabel
    var query = ""
    var alertInfo: AlertInfo<String>?
}

enum InboxLabelEditorScreenViewAction {
    case toggle(String)
    case save
    case confirmDelete
    case cancel
}
