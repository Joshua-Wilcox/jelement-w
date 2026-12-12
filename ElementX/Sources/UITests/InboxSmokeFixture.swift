//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDKMocks

enum InboxSmokeFixture {
    static func rooms() -> [RoomSummary] {
        [
            room("mira", "Mira", "Meet at the west gate?", pin: true, count: 2),
            room("finn", "Finn", "See you on Sunday", pin: true, muted: true),
            room("garden", "Garden club", "Nia: First tomato of the season!", pin: true, group: true),
            room("ava", "Ava", "The print arrived", pin: true),
            room("eli", "Eli", "Thanks!", pin: true),
            room("north", "North trail", "Sam: Found a route", pin: true, group: true, mention: true),
            room("grace", "Grace Morgan", "I can bring a spare camera if you still need one.", minutes: 4, count: 3),
            room("theatre", "Theatre crew", "Omar: Doors open at seven. We’re on after the interval.", minutes: 12, group: true, count: 8, mention: true),
            room("jo", "Jo Taylor", "Voice message", minutes: 23),
            room("market", "Sunday market", "Suki: Just dropped the keys off.", minutes: 35, group: true, muted: true),
            room("alex", "Alex Rivera", "That worked, thank you!", minutes: 48, unread: true),
            room("studio", "Studio group", "Jules: A new cut is ready.", minutes: 96, group: true),
            room("library", "Library", "New books this weekend", minutes: 320, quiet: true)
        ]
    }
    
    private static func room(_ id: String, _ name: String, _ preview: String, minutes: Int = 1, pin: Bool = false, group: Bool = false,
                             count: UInt = 0, mention: Bool = false, muted: Bool = false, unread: Bool = false, quiet: Bool = false) -> RoomSummary {
        RoomSummary(room: RoomSDKMock(.init()),
                    id: "smoke-inbox-\(id)",
                    joinRequestType: nil,
                    isJoined: true,
                    name: name,
                    isDirect: !group,
                    isSpace: false,
                    avatarURL: nil,
                    heroes: [],
                    activeMembersCount: group ? 5 : 2,
                    lastMessage: AttributedString(preview),
                    lastMessageDate: .now.addingTimeInterval(-60 * Double(minutes)),
                    lastMessageState: nil,
                    unreadMessagesCount: count,
                    unreadMentionsCount: mention ? 1 : 0,
                    unreadNotificationsCount: count,
                    notificationMode: muted ? .mute : .allMessages,
                    canonicalAlias: nil,
                    alternativeAliases: [],
                    hasOngoingCall: false,
                    activeCallIntent: nil,
                    isMarkedUnread: unread,
                    isFavourite: pin,
                    isLowPriority: quiet,
                    isTombstoned: false)
    }
}
