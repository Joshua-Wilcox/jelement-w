// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Foundation

enum RoomSearchScreenViewModelAction: Equatable {
    case selectEvent(eventID: String)
    case cancel
}

struct RoomSearchScreenViewState: BindableState {
    enum Phase: Equatable {
        case initial, loading, more, complete, failed, pageFailed
    }
    
    let roomName: String
    let ownUserID: String
    var generation = UUID()
    var query = ""
    var phase: Phase = .initial
    var results: [SearchServiceResult] = []
}

/// A short window around the literal match, including for a hit near the end of a long message.
struct RoomSearchSnippet {
    let prefix: String
    let match: String
    let suffix: String
    
    init(body: String, query: String) {
        let text = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let term = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !term.isEmpty,
              let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]),
              !range.isEmpty else {
            prefix = String(text.prefix(180)) + (text.dropFirst(180).isEmpty ? "" : "…")
            match = ""
            suffix = ""
            return
        }
        let before = text[..<range.lowerBound]
        let after = text[range.upperBound...]
        if before.dropFirst(40).isEmpty {
            prefix = String(before)
        } else {
            let context = before.suffix(24)
            let start = context.prefix(10).firstIndex(where: \.isWhitespace).map { context.index(after: $0) } ?? context.startIndex
            prefix = "…" + String(context[start...])
        }
        match = String(text[range])
        suffix = String(after.prefix(132)) + (after.dropFirst(132).isEmpty ? "" : "…")
    }
}

enum RoomSearchScreenViewAction: CustomStringConvertible {
    case updateQuery(String)
    case loadMore(UUID)
    case retry(UUID)
    case selectEvent(String, generation: UUID)
    case cancel
    case stop
    
    var description: String {
        switch self {
        case .updateQuery: "updateQuery"
        case .loadMore: "loadMore"
        case .retry: "retry"
        case .selectEvent: "selectEvent"
        case .cancel: "cancel"
        case .stop: "stop"
        }
    }
}
