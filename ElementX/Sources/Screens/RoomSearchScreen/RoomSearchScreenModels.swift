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
    var generation = UUID()
    var query = ""
    var phase: Phase = .initial
    var results: [SearchServiceResult] = []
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
