//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct BridgeContactPhotoTests {
    private let peer = UserProfile(userID: "@peer:test", displayName: "Pat")
    private let bot = UserProfile(userID: "@bot:test", displayName: "Pat", avatarURL: .mockMXCImage)
    private let account = UserProfile(userID: "@me:test", avatarURL: .mockMXCVideo)
    private var metadata = BeeperRoomMetadata()
    
    @Test("Only the matching recipient’s original photo replaces a generated group picture")
    mutating func cachedHero() throws {
        let identity = try presentation(bootstrap: true)
        let raw = room(heroes: [bot, account, .init(userID: peer.id, displayName: "Old", avatarURL: .mockMXCUserAvatar)])
        #expect(raw.avatarURL == .mockMXCAvatar)
        let direct = raw.applying(identity)
        let expected = UserProfile(userID: peer.id, displayName: "Pat", avatarURL: .mockMXCUserAvatar)
        #expect(direct.bridgedContact == expected)
        #expect(direct.avatar == .heroes([expected]))
        #expect(direct.contact(ownUserID: account.id) == expected)
        #expect(raw.applying(.group).avatar == raw.avatar)
        #expect(room(heroes: [bot, account]).applying(identity).avatar == .heroes([peer]))
        #expect(room(heroes: [expected, peer]).applying(identity).avatar == .heroes([peer]))
        #expect(room(heroes: [peer.withAvatarURL("file:///profile")]).applying(identity).avatar == .heroes([peer]))
    }
    
    @Test("A nickname preserves the original photo and removing a private picture reveals the updated original")
    mutating func privatePhoto() throws {
        let identity = try presentation(bootstrap: true, field: #","avatar_url":"mxc://test/first""#)
        let raw = room(heroes: [peer.withAvatarURL(.mockMXCVideo)])
        let initial = raw.applying(identity)
        let initialPeer = try #require(initial.bridgedContact)
        #expect(initialPeer.avatarURL == "mxc://test/first")
        let renamed = initial.applying(.init(name: "P"), to: initialPeer)
        #expect(renamed.avatar == .heroes([.init(userID: peer.id, displayName: "P", avatarURL: "mxc://test/first")]))
        let updated = try raw.applying(presentation(field: #","avatar_url":"mxc://test/new""#))
        let original = try #require(updated.bridgedContact)
        let local = updated.applying(.init(photo: Data([17])), to: original)
        #expect(local.localContact?.localAvatar == Data([17]))
        #expect(local.localContact?.avatarURL == "mxc://test/new")
        #expect(!local.avatar.hasURL)
        #expect(updated.avatar == .heroes([peer.withAvatarURL("mxc://test/new")]))
    }
    
    @Test("An omitted member is unchanged but a replacement without a valid photo removes stale copies",
          arguments: ["", #","avatar_url":null"#, #","avatar_url":false"#, #","avatar_url":"""#,
                      #","avatar_url":"https://test/photo""#, #","avatar_url":"mxc://test""#])
    mutating func removal(field: String) throws {
        let raw = room(heroes: [peer.withAvatarURL(.mockMXCUserAvatar)])
        let original = try raw.applying(presentation(bootstrap: true, field: #","avatar_url":"mxc://test/first""#))
        #expect(original.bridgedContact?.avatarURL == "mxc://test/first")
        let unchanged = try raw.applying(presentation())
        #expect(unchanged.avatar == original.avatar)
        let cleared = try raw.applying(presentation(field: field))
        #expect(cleared.avatar == .heroes([peer]))
        #expect(cleared.bridgeAvatarWasCleared)
        let repeated = try raw.applying(presentation(field: ""))
        #expect(repeated.avatar == cleared.avatar)
        let restored = try raw.applying(presentation(field: #","avatar_url":"mxc://test/restored""#))
        #expect(restored.bridgedContact?.avatarURL == "mxc://test/restored")
        #expect(!restored.bridgeAvatarWasCleared)
    }
    
    @Test("A newer membership event supersedes an SDK-only portrait")
    mutating func sparseProfileReplaced() throws {
        let raw = room(heroes: [peer.withAvatarURL(.mockMXCUserAvatar)])
        let initial = try raw.applying(presentation(bootstrap: true))
        #expect(initial.bridgedContact?.avatarURL == .mockMXCUserAvatar)
        let updated = try raw.applying(presentation(field: "", inTimeline: true))
        #expect(updated.avatar == .heroes([peer]))
    }
    
    @Test("A cleared profile blocks the matching SDK photo even on cold start")
    mutating func coldClear() throws {
        let raw = room(heroes: [peer.withAvatarURL(.mockMXCUserAvatar)])
        let cleared = try raw.applying(presentation(bootstrap: true, field: #","avatar_url":null"#))
        #expect(cleared.avatar == .heroes([peer]))
        var resolver = BridgeContactPhoto()
        let member = RoomMemberProxyMock(with: .init(userID: peer.id, avatarURL: .mockMXCUserAvatar, membership: .join))
        let visible = resolver.resolve(cleared.avatar, identity: cleared.contactIdentity, cleared: cleared.bridgeAvatarWasCleared, members: [member])
        #expect(visible == .heroes([peer]))
    }
    
    private func room(heroes: [UserProfile]) -> RoomSummary {
        var raw = RoomSummary.mock(id: "!chat:test", name: "Pat + 2 others", activeMembersCount: 3)
        raw.avatarURL = .mockMXCAvatar
        raw.heroes = heroes
        return raw
    }
    
    private mutating func presentation(bootstrap: Bool = false, field: String? = nil, inTimeline: Bool = false) throws -> BeeperRoomPresentation {
        var events = [String]()
        if bootstrap {
            events = [
                #"{"type":"m.bridge","state_key":"portal","content":{"bridgebot":"@bot:test","creator":"@peer:test"}}"#,
                #"{"type":"m.room.member","state_key":"@me:test","content":{"membership":"join","avatar_url":"mxc://test/me"}}"#,
                #"{"type":"m.room.member","state_key":"@bot:test","content":{"membership":"join","displayname":"Pat","avatar_url":"mxc://test/bot"}}"#
            ]
        }
        if bootstrap || field != nil {
            events.append(#"{"type":"m.room.member","state_key":"@peer:test","content":{"membership":"join","displayname":"Pat"\#(field ?? "")}}"#)
        }
        let json = """
        {"next_batch":"next","rooms":{"join":{"!chat:test":{"\(inTimeline ? "timeline" : "state")":{"events":[\(events.joined(separator: ","))]}}}}}
        """
        let response = try JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8))
        let presentations = metadata.apply(response, ownUserID: account.id)
        return try #require(presentations["!chat:test"])
    }
}
