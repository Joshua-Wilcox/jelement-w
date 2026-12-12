//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

nonisolated enum InboxSwipeAction: String, CaseIterable, Codable, Sendable {
    case readState
    case favourite
    case lowPriority
    case mute
    case archive
    case none
    
    func availableAction(supportsArchive: Bool) -> Self {
        self == .archive && !supportsArchive ? .favourite : self
    }
}

nonisolated struct InboxPreferences: Codable, Equatable, Sendable {
    var leadingAction: InboxSwipeAction = .readState
    var trailingAction: InboxSwipeAction = .archive
    var allowsFullSwipe = true
    var showsPinnedChats = true
    var showsNetworkBadges = true
    var usesMinimalInbox = false
    
    var displaysNetworkBadges: Bool { showsNetworkBadges && !usesMinimalInbox }
    
    init(usesMinimalInbox: Bool = false) {
        self.usesMinimalInbox = usesMinimalInbox
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        leadingAction = (try? container.decode(InboxSwipeAction.self, forKey: .leadingAction)) ?? .readState
        trailingAction = (try? container.decode(InboxSwipeAction.self, forKey: .trailingAction)) ?? .archive
        allowsFullSwipe = (try? container.decode(Bool.self, forKey: .allowsFullSwipe)) ?? true
        showsPinnedChats = (try? container.decode(Bool.self, forKey: .showsPinnedChats)) ?? true
        usesMinimalInbox = (try? container.decode(Bool.self, forKey: .usesMinimalInbox)) ?? false
        showsNetworkBadges = (try? container.decode(Bool.self, forKey: .showsNetworkBadges)) ?? true
    }
    
    private enum CodingKeys: String, CodingKey {
        case leadingAction, trailingAction, allowsFullSwipe, showsPinnedChats, showsNetworkBadges, usesMinimalInbox
    }
}
