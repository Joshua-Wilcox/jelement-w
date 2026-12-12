//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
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

/// The original photo supplied by bridge state or a matching SDK hero, before any local override.
nonisolated struct BridgeContactPhoto: Equatable {
    let roomID: String
    let userID: String
    let roster: BeeperRoomPresentation.Roster?
    let url: URL?
    let wasCleared: Bool
}

/// Shares live profile changes across screens in one session until the room index catches up.
final class BridgeContactPhotos {
    private struct Observation {
        let source: BridgeContactPhoto
        let memberURL: URL?
        let displayedURL: URL?
    }
    
    private var observations = [String: Observation]()
    let changes = PassthroughSubject<Void, Never>()
    
    func retainCurrent(_ presentations: [String: BeeperRoomPresentation]) {
        observations = observations.filter { id, observation in
            guard let presentation = presentations[id], case let .direct(peer) = presentation.kind else { return false }
            return peer.id == observation.source.userID && presentation.roster == observation.source.roster && !presentation.avatarWasCleared
        }
    }
    
    func currentURL(for source: BridgeContactPhoto) -> URL? {
        guard !source.wasCleared else { return nil }
        guard let current = observations[source.roomID], current.source == source else { return source.url }
        return current.displayedURL
    }
    
    func resolve(_ avatar: RoomAvatar, source: BridgeContactPhoto?, members: [RoomMemberProxyProtocol]) -> RoomAvatar {
        guard let source, case let .heroes(users) = avatar, users.count == 1,
              let peer = users.first, peer.id == source.userID else { return avatar }
        let matches = members.filter { $0.userID == source.userID }
        let member = matches.count == 1 ? matches.first : nil
        return .heroes([peer.withAvatarURL(resolve(source, member: member))])
    }
    
    func resolve(_ source: BridgeContactPhoto, member: RoomMemberProxyProtocol?) -> URL? {
        guard !source.wasCleared else { return nil }
        guard let member, member.userID == source.userID, member.membership == .join, !member.isServiceMember else {
            return currentURL(for: source)
        }
        let current = currentURL(for: source)
        let memberURL = member.avatarURL?.bridgeAvatarURL
        let visible: URL?
        if let previous = observations[source.roomID], previous.source == source {
            guard previous.memberURL != memberURL else { return current }
            // A transition to nil is a removal. An initially missing member picture can simply be sparse.
            visible = memberURL
        } else {
            visible = source.url ?? memberURL
        }
        observations[source.roomID] = Observation(source: source, memberURL: memberURL, displayedURL: visible)
        if visible != current { changes.send() }
        return visible
    }
}
