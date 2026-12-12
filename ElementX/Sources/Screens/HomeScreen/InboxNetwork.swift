//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

final class InboxNetworkCatalog {
    private let subject = CurrentValueSubject<[ChatNetwork], Never>([])
    private var subscription: AnyCancellable?
    var publisher: CurrentValuePublisher<[ChatNetwork], Never> { subject.asCurrentValuePublisher() }
    
    init() { }
    
    init(provider: StaticRoomSummaryProviderProtocol) {
        subscription = Self.networks(index: provider.roomListPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.subject.send($0) }
    }
    
    private nonisolated static func networks(index: CurrentValuePublisher<[RoomSummary], Never>) -> AnyPublisher<[ChatNetwork], Never> {
        index.throttle(for: .milliseconds(150), scheduler: DispatchQueue(label: "HomeScreen.networks", qos: .utility), latest: true)
            .map(options)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    
    nonisolated static func options(_ rooms: [RoomSummary]) -> [ChatNetwork] {
        var names = [String: String]()
        for room in rooms where room.isJoined && !room.isSpace && room.joinRequestType == nil {
            guard let network = room.network else { continue }
            // Conflicting display names never merge two protocol IDs or pick the most recent room's alias.
            if let current = names[network.id], current != network.name {
                names[network.id] = network.id
            } else {
                names[network.id] = network.name
            }
        }
        let counts = Dictionary(grouping: names.values) { $0.lowercased() }
        return names.map { id, name in
            let ambiguous = (counts[name.lowercased()]?.count ?? 0) > 1
            return ChatNetwork(id: id, name: ambiguous ? "\(name) (\(id))" : name)
        }.sorted {
            let result = $0.name.localizedStandardCompare($1.name)
            return result == .orderedSame ? $0.id < $1.id : result == .orderedAscending
        }
    }
}

struct InboxNetworkBadge: View {
    @Environment(\.inboxPreferences) private var preferences
    let network: ChatNetwork
    var diameter: CGFloat = 20
    
    var body: some View {
        if preferences.displaysNetworkBadges {
            Text(String(network.name.prefix(1)).uppercased())
                .font(.system(size: diameter * 0.62, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .background(JelementStyle.Inbox.badgeFill(for: network.id), in: Circle())
                .padding(2)
                .background(Color.compound.bgCanvasDefault, in: Circle())
                .accessibilityLabel(network.name)
        }
    }
}

extension EnvironmentValues {
    @Entry var inboxPreferences = InboxPreferences()
}

struct InboxNetworkFilter: View {
    let networks: [ChatNetwork]
    let selected: ChatNetwork?
    let select: (ChatNetwork?) -> Void
    
    var body: some View {
        Menu {
            Button {
                select(nil)
            } label: {
                Label(UntranslatedL10n.screenInboxAllNetworksIos, systemImage: selected == nil ? "checkmark" : "network")
            }
            ForEach(networks) { network in
                Button {
                    select(network)
                } label: {
                    if selected?.id == network.id {
                        Label(network.name, systemImage: "checkmark")
                    } else {
                        Text(network.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let selected {
                    Text(selected.name).font(.compound.bodyMDSemibold)
                } else {
                    Image(systemName: "network")
                }
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .foregroundStyle(selected == nil ? Color.compound.textPrimary : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selected == nil ? JelementStyle.Inbox.filterSurface : JelementStyle.accentFill, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
        }
        .accessibilityLabel(UntranslatedL10n.screenInboxNetworksIos)
        .accessibilityValue(selected?.name ?? UntranslatedL10n.screenInboxAllNetworksIos)
    }
}

struct InboxNetworkFilter_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        let relay = ChatNetwork(id: "relay", name: "Relay")
        let origin = ChatNetwork(id: "origin", name: "Origin")
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                InboxNetworkBadge(network: relay)
                InboxNetworkFilter(networks: [relay, origin], selected: nil) { _ in }
            }
            HStack(spacing: 8) {
                InboxNetworkBadge(network: origin)
                InboxNetworkFilter(networks: [relay, origin], selected: origin) { _ in }
            }
        }
        .padding()
    }
}
