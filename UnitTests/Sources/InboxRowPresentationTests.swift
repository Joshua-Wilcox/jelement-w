//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDKMocks
import Testing

struct InboxRowPresentationTests {
    @Test("Minimal rows hide messages, drafts, typing and timestamps until detailed mode returns")
    func previewPrivacy() throws {
        let viewport = InboxTypingViewport()
        viewport.connect(InboxTypingServiceMock(typing: ["one"]))
        viewport.sceneActive = true
        viewport.isVisible = true
        viewport.isAllowed = true
        viewport.updateVisibleIDs(["one"])
        
        let summary = RoomSummary.mock(id: "one", name: "One", unreadMessagesCount: 1)
        var room = HomeScreenRoom(summary: summary)
        let detailed = InboxRowPresentation(room: room, preferences: .init())
        #expect(detailed.showsTyping(in: viewport))
        #expect(detailed.timestamp != nil)
        #expect(detailed.message == summary.lastMessage)
        
        let minimal = InboxRowPresentation(room: room, preferences: .init(usesMinimalInbox: true))
        #expect(!minimal.showsTyping(in: viewport))
        #expect(minimal.timestamp == nil)
        #expect(minimal.message == nil)
        
        room.draft = .init(plainText: "Local draft", kind: .message)
        #expect(InboxRowPresentation(room: room, preferences: minimal.preferences).message == nil)
        let restored = InboxRowPresentation(room: room, preferences: .init())
        let message = try #require(restored.message)
        #expect(String(message.characters).contains("Local draft"))
        #expect(restored.timestamp == detailed.timestamp)
    }
    
    @Test("Minimal rows replace the count with a dot and keep the mention")
    func unreadMention() {
        let summary = RoomSummary(room: RoomSDKMock(.init()),
                                  id: "one",
                                  settingsMode: .allMessages,
                                  hasUnreadMessages: true,
                                  hasUnreadMentions: true,
                                  hasUnreadNotifications: true)
        let room = HomeScreenRoom(summary: summary)
        #expect(InboxRowPresentation(room: room, preferences: .init()).unreadBadge == .count(1))
        let minimal = InboxRowPresentation(room: room, preferences: .init(usesMinimalInbox: true))
        #expect(minimal.unreadBadge == .dot)
        #expect(minimal.room.badges.isMentionShown)
    }
    
    @Test("Message activity alone only shows a dot when the account includes all activity", arguments: [true, false])
    func messageActivity(showAll: Bool) {
        let summary = RoomSummary.mock(id: "one", name: "One", unreadMessagesCount: 1)
        let room = HomeScreenRoom(summary: summary, showAllActivity: showAll)
        let minimal = InboxRowPresentation(room: room, preferences: .init(usesMinimalInbox: true))
        #expect(minimal.unreadBadge == (showAll ? .dot : .none))
    }
}

struct SearchScreenRoomTests {
    @Test("Minimal search keeps group aliases and honours the account activity setting")
    func groupResults() {
        let summary = RoomSummary.mock(id: "one", name: "One", unreadMessagesCount: 1, canonicalAlias: "#one:example.org")
        let detailed = SearchScreenRoom(summary)
        #expect(!detailed.showsUnreadDot)
        let minimal = SearchScreenRoom(summary, minimal: true)
        #expect(minimal.showsUnreadDot)
        #expect(minimal.description == "#one:example.org")
        #expect(!SearchScreenRoom(summary, minimal: true, showAllActivity: false).showsUnreadDot)
    }
    
    @Test("Minimal direct results retain the contact name and avatar while history retains the identifier")
    func directResults() {
        var summary = RoomSummary.mock(id: "one", name: "Local name")
        summary.isDirect = true
        summary.heroes = [.mockDan]
        let history = SearchScreenRoom(summary)
        #expect(history.description == UserProfile.mockDan.id)
        let minimal = SearchScreenRoom(summary, minimal: true)
        #expect(minimal.title == "Local name")
        #expect(minimal.avatar == history.avatar)
        #expect(minimal.description.isEmpty)
        #expect(!minimal.showsUnreadDot)
    }
}
