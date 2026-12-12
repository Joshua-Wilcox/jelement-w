//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDKMocks

enum InboxSmokeFixture {
    static func configure(_ session: UserSessionMock, client: ClientProxyMock) {
        session.inboxLabels = makeLabels()
        session.inboxNetworks = InboxNetworkCatalog(provider: client.staticRoomSummaryProvider)
        session.composerDraftPreviews = ComposerDraftPreviewStore(initialPreviews: [
            "smoke-inbox-jo": .init(plainText: "I’ll meet you at the station", kind: .message),
            "smoke-inbox-studio": .init(plainText: "Sounds good", kind: .reply)
        ])
        client.beeperInbox = BeeperInboxServiceMock(.init(snapshot: .init(archivedRoomIDs: ["smoke-inbox-market"])) { [weak client] action, id in
            guard let archive = client?.beeperInbox as? BeeperInboxServiceMock else { return .failure(.unavailable) }
            var next = archive.snapshotPublisher.value
            if case .archive = action {
                next.archivedRoomIDs.insert(id)
            } else {
                next.archivedRoomIDs.remove(id)
            }
            archive.snapshots.send(next)
            return .success(())
        })
    }
    
    static func menu(appSettings: AppSettings) -> FeatureSmokeFixture {
        let provider = RoomSummaryProviderMock(.init(state: .loaded(rooms())))
        let catalog = InboxNetworkCatalog(provider: provider)
        let coordinator = InboxMenuScreenCoordinator(parameters: .init(labels: makeLabels(), supportsArchive: true, appSettings: appSettings, networks: catalog))
        let stack = NavigationStackCoordinator()
        stack.setRootCoordinator(coordinator)
        return FeatureSmokeFixture(coordinator: stack, retainedState: [provider, catalog])
    }
    
    static func preferences(appSettings: AppSettings) -> FeatureSmokeFixture {
        let coordinator = InboxPreferencesScreenCoordinator(parameters: .init(appSettings: appSettings, supportsArchive: true))
        let stack = NavigationStackCoordinator()
        stack.setRootCoordinator(coordinator)
        return FeatureSmokeFixture(coordinator: stack, retainedState: [])
    }
    
    static func picker() -> FeatureSmokeFixture {
        let labels = makeLabels()
        let provider = RoomSummaryProviderMock(.init(state: .loaded(rooms())))
        let coordinator = InboxLabelEditorScreenCoordinator(parameters: .init(store: labels, staticRoomSummaryProvider: provider,
                                                                              mediaProvider: MediaProviderMock(.init()),
                                                                              labelID: labels.labelsPublisher.value.first?.id))
        return FeatureSmokeFixture(coordinator: coordinator, retainedState: [provider])
    }
    
    private static func makeLabels() -> InboxLabelStore {
        let labels = InboxLabelStore.inMemory()
        try? labels.save(.init(name: "Weekend", roomIDs: ["smoke-inbox-mira", "smoke-inbox-theatre", "smoke-inbox-library"], icon: .home, colour: .purple))
        try? labels.save(.init(name: "Projects", roomIDs: ["smoke-inbox-grace", "smoke-inbox-studio"], icon: .folder, colour: .orange))
        return labels
    }
    
    static func configureBridgePhotos(_ userSession: UserSessionMock) {
        userSession.userSettings.account.searchBreadcrumbs = [.query("Mira")]
        (userSession.mediaProvider as? MediaProviderMock)?.loadFileFromSourceFilenameClosure = { source, _ in
            guard let url = source.url else { return .failure(.failedRetrievingFile) }
            let resource = switch url {
            case .mockMXCUserAvatar: "preview_avatar_user"
            case .mockMXCVideo: "preview_video"
            case .mockMXCAvatar: "preview_avatar_room"
            default: "preview_image"
            }
            guard let file = Bundle.main.url(forResource: resource, withExtension: "jpg") else { return .failure(.failedRetrievingFile) }
            return .success(.unmanaged(url: file))
        }
    }
    
    static func bridgeRooms(ownUserID: String) -> [RoomSummary] {
        let legacy = room("legacy", "Mira Stone + 2 others", "See you at the station", group: true, count: 1, memberCount: 3)
        let group = room("trio", "Weekend plans", "Mira: Does Saturday work?", minutes: 9, group: true, memberCount: 3)
        let second = room("modern", "Finn Lee + 2 others", "I’ll bring the camera", minutes: 19, pin: true, group: true, memberCount: 3)
        let roster = """
        {"type":"m.room.member","state_key":"\(ownUserID)","content":{"membership":"join"}},
        {"type":"m.room.member","state_key":"@bot:portal.test","content":{"membership":"join","displayname":"Relay Bridge Bot"}},
        {"type":"m.room.member","state_key":"@mira:portal.test","content":{"membership":"join","displayname":"Mira Stone"}}
        """
        let other = roster.replacingOccurrences(of: "@mira:", with: "@finn:")
            .replacingOccurrences(of: #""Mira Stone""#, with: #""Finn Lee","avatar_url":"\#(URL.mockMXCVideo.absoluteString)""#)
        let json = """
        {"next_batch":"cold","rooms":{"join":{
          "\(legacy.id)":{"state":{"events":[\(roster),
            {"type":"uk.half-shot.bridge","state_key":"old","content":{"bridgebot":"@bot:portal.test","creator":"@mira:portal.test","protocol":{"id":"relay","displayname":"Relay"}}}
          ]}},
          "\(group.id)":{"state":{"events":[\(roster),
            {"type":"m.bridge","state_key":"new","content":{"bridgebot":"@bot:portal.test","com.beeper.room_type.v2":"group_dm","protocol":{"id":"relay","displayname":"Relay"}}}
          ]}},
          "\(second.id)":{"state":{"events":[\(other),
            {"type":"m.bridge","state_key":"new","content":{"bridgebot":"@bot:portal.test","com.beeper.room_type.v2":"dm","protocol":{"id":"origin","displayname":"Origin"}}}
          ]}}
        }}}
        """
        guard let response = try? JSONDecoder().decode(BeeperRoomMetadata.Response.self, from: Data(json.utf8)) else { return [] }
        var metadata = BeeperRoomMetadata()
        let presentations = metadata.apply(response, ownUserID: ownUserID)
        return [legacy, group, second].map {
            var raw = $0
            raw.isDM = false
            raw.avatarURL = .mockMXCAvatar
            raw.heroes = [.init(userID: "@bot:portal.test", displayName: "Relay Bridge Bot", avatarURL: .mockMXCImage)]
            if raw.id == legacy.id {
                raw.heroes.append(.init(userID: "@mira:portal.test", displayName: "Mira Stone", avatarURL: .mockMXCUserAvatar))
            }
            return raw.applying(presentations[raw.id])
        }
    }
    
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
                             count: UInt = 0, mention: Bool = false, muted: Bool = false, unread: Bool = false, quiet: Bool = false, memberCount: UInt? = nil) -> RoomSummary {
        var summary = RoomSummary(room: RoomSDKMock(.init()),
                                  id: "smoke-inbox-\(id)",
                                  joinRequestType: nil,
                                  isJoined: true,
                                  name: name,
                                  isDirect: !group,
                                  isSpace: false,
                                  avatarURL: nil,
                                  heroes: [],
                                  activeMembersCount: memberCount ?? (group ? 5 : 2),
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
        summary.canReplyToPeer = true
        summary.latestMessageDirection = switch id {
        case "jo", "grace", "theatre", "library": .incoming(senderID: id)
        case "alex": .outgoing
        default: nil
        }
        switch id {
        case "mira", "grace", "theatre", "studio": summary.network = .init(id: "relay", name: "Relay")
        case "ava", "jo", "market", "north", "library": summary.network = .init(id: "origin", name: "Origin")
        default: break
        }
        return summary
    }
}
