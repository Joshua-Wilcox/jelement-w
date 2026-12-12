// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Foundation

struct MessageBookmarkPreview: Equatable {
    let roomID: String
    let sender: String
    let text: String
    let isEdited: Bool
}

struct MessageBookmarkRow: Identifiable {
    let bookmark: MessageBookmark
    let roomName: String?
    let loading: Bool
    var preview: MessageBookmarkPreview?
    var id: MessageBookmark.ID { bookmark.id }
}

struct MessageBookmarksScreenViewState: BindableState {
    var rows: [MessageBookmarkRow] = []
    var hasLoadError = false
    var bindings = MessageBookmarksScreenBindings()
    
    var matches: [MessageBookmarkRow] {
        let query = bindings.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter {
            $0.roomName?.localizedStandardContains(query) == true ||
                $0.preview?.text.localizedStandardContains(query) == true ||
                $0.preview?.sender.localizedStandardContains(query) == true
        }
    }
}

struct MessageBookmarksScreenBindings {
    var query = ""
    var alertInfo: AlertInfo<String>?
}

enum MessageBookmarksScreenViewAction {
    case select(MessageBookmark.ID)
    case remove(MessageBookmark.ID)
    case retry
    case cancel
}
