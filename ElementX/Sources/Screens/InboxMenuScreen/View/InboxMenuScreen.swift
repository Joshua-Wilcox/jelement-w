//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct InboxMenuScreen: View {
    @Bindable var context: InboxMenuScreenViewModel.Context
    
    var body: some View {
        List {
            Section {
                shortcut(.folder(.inbox), title: InboxFolder.inbox.title(in: []), icon: \.chat)
                shortcut(.filter(.unreads), title: RoomListFilter.unreads.localizedName, icon: \.markAsUnread)
                shortcut(.filter(.favourites), title: L10n.commonPinned, icon: \.pin)
                shortcut(.folder(.drafts), title: InboxFolder.drafts.title(in: []), icon: \.edit)
                if context.viewState.supportsArchive {
                    shortcut(.folder(.archive), title: InboxFolder.archive.title(in: []), icon: \.folder)
                }
                if context.viewState.lowPriorityEnabled {
                    shortcut(.filter(.lowPriority), title: RoomListFilter.lowPriority.localizedName, icon: \.arrowDown)
                }
            }
            
            Section {
                ForEach(context.viewState.labelReadError ? [] : context.viewState.labels) { label in
                    shortcut(.folder(.label(label.id)), title: label.name, icon: InboxLabelIcon(label: label))
                        .contextMenu { editLabel(label.id) }
                        .accessibilityActions { editLabel(label.id) }
                }
                if context.viewState.labelReadError {
                    Text(UntranslatedL10n.screenLabelReadFailedIos)
                        .foregroundStyle(.compound.textCriticalPrimary)
                    Button(L10n.actionRetry) { context.send(viewAction: .appeared) }
                } else {
                    ListRow(label: .default(title: UntranslatedL10n.screenLabelNewIos, icon: \.plus),
                            kind: .button { context.send(viewAction: .label(.init())) })
                }
            } header: {
                Text(UntranslatedL10n.screenInboxMenuLabelsIos).compoundListSectionHeader()
            } footer: {
                Text(UntranslatedL10n.screenLabelLocalIos).compoundListSectionFooter()
            }
            
            if !context.viewState.networks.isEmpty {
                Section {
                    ForEach(context.viewState.networks) { network in
                        shortcut(.network(network), title: network.name, icon: InboxNetworkBadge(network: network).accessibilityHidden(true))
                    }
                } header: {
                    Text(UntranslatedL10n.screenInboxNetworksIos).compoundListSectionHeader()
                }
            }
            Section {
                shortcut(.filter(.people), title: L10n.screenNotificationSettingsDirectChats, icon: \.user)
                shortcut(.filter(.rooms), title: L10n.screenNotificationSettingsGroupChats, icon: \.group)
                shortcut(.filter(.invites), title: RoomListFilter.invites.localizedName, icon: \.userAdd)
            } header: {
                Text(UntranslatedL10n.screenInboxMenuFiltersIos).compoundListSectionHeader()
            }
            
            Section {
                ListRow(label: .default(title: L10n.screenHomeTabSpaces, icon: \.space),
                        kind: .navigationLink { context.send(viewAction: .spaces) })
                ListRow(label: .default(title: L10n.commonSettings, icon: \.settings),
                        kind: .navigationLink { context.send(viewAction: .settings) })
            }
        }
        .compoundList()
        .tint(JelementStyle.accent)
        .navigationTitle(UntranslatedL10n.screenInboxMenuTitleIos)
        .onAppear { context.send(viewAction: .appeared) }
    }
    
    private func shortcut(_ destination: InboxDestination, title: String, icon: KeyPath<CompoundIcons, Image>) -> some View {
        shortcut(destination, title: title, icon: CompoundIcon(icon))
    }
    
    private func shortcut(_ destination: InboxDestination, title: String, icon: some View) -> some View {
        let selected = context.viewState.isSelected(destination)
        return ListRow(label: .default(title: title, icon: icon, iconAlignment: .center),
                       kind: .selection(isSelected: selected) { context.send(viewAction: .show(destination)) })
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    
    private func editLabel(_ id: UUID) -> some View {
        Button {
            context.send(viewAction: .label(.init(id: id)))
        } label: {
            Label(UntranslatedL10n.screenLabelEditIos, icon: \.edit)
        }
    }
}

struct InboxMenuScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        content(withLabels: true)
            .previewDisplayName("Inbox menu")
        content(withLabels: false)
            .preferredColorScheme(.dark)
            .previewDisplayName("No labels")
        content(withLabels: true)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Large text")
    }
    
    private static func content(withLabels: Bool) -> some View {
        let store = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Weekend", roomIDs: ["one", "two"])
        let network = ChatNetwork(id: "origin", name: "Origin")
        if withLabels { try? store.save(label) }
        let selection = withLabels ? SavedInboxFilters(folder: .label(label.id), networkID: network.id, filters: ["unreads"]) : SavedInboxFilters()
        let parameters = InboxMenuScreenCoordinatorParameters(labels: store, supportsArchive: withLabels, appSettings: .volatile(), selectionPublisher: .init(selection))
        let viewModel = InboxMenuScreenViewModel(parameters: parameters)
        if withLabels { viewModel.state.networks = [network] }
        return ElementNavigationStack {
            InboxMenuScreen(context: viewModel.context)
        }
    }
}
