//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated extension URL {
    var bridgeAvatarURL: URL? {
        guard scheme == "mxc", let host, !host.isEmpty, user == nil, password == nil,
              query == nil, fragment == nil, pathComponents.count == 2, !hasDirectoryPath else { return nil }
        return self
    }
}

nonisolated extension UserProfile {
    func withAvatarURL(_ url: URL?) -> Self {
        UserProfile(userID: id, displayName: displayName, avatarURL: url, status: status, localAvatar: localAvatar)
    }
}

/// Resolves a single open chat's portrait as its member list and summary arrive independently.
struct BridgeContactPhoto {
    private var userID: String?
    private var summaryURL: URL?
    private var memberURL: URL?
    private var displayedURL: URL?
    
    mutating func resolve(_ avatar: RoomAvatar, identity: RoomSummary.ContactIdentity?, cleared: Bool,
                          members: [RoomMemberProxyProtocol]) -> RoomAvatar {
        guard case let .bridged(id, _) = identity, case let .heroes(users) = avatar, users.count == 1,
              let peer = users.first, peer.id == id, !cleared else {
            self = Self()
            return avatar
        }
        let matches = members.filter { $0.userID == id }
        guard matches.count == 1, let member = matches.first, member.membership == .join, !member.isServiceMember else {
            self = Self()
            return avatar
        }
        let currentURL = member.avatarURL?.bridgeAvatarURL
        if userID != id || summaryURL != peer.avatarURL {
            displayedURL = peer.avatarURL ?? currentURL
        } else if memberURL != currentURL {
            // A live removal must also survive subsequent nickname or status updates.
            displayedURL = currentURL
        }
        userID = id
        summaryURL = peer.avatarURL
        memberURL = currentURL
        return .heroes([peer.withAvatarURL(displayedURL)])
    }
}
