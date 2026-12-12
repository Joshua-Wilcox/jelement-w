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
                if context.viewState.labelReadError {
                    Text(UntranslatedL10n.screenLabelReadFailedIos)
                        .foregroundStyle(.compound.textCriticalPrimary)
                    Button(L10n.actionRetry) { context.send(viewAction: .appeared) }
                } else {
                    labelRows
                    if !context.viewState.isReordering {
                        ListRow(label: .default(title: UntranslatedL10n.screenLabelNewIos, icon: \.plus),
                                kind: .button { context.send(viewAction: .label(.init())) })
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    Text(UntranslatedL10n.screenInboxMenuLabelsIos)
                    Spacer()
                    if !context.viewState.labelReadError, context.viewState.labels.count > 1 {
                        let reordering = context.viewState.isReordering
                        Button(reordering ? L10n.actionDone : UntranslatedL10n.screenInboxMenuReorderIos) {
                            context.send(viewAction: .setReordering(!reordering))
                        }
                        .buttonStyle(.compound(.textLink))
                        .frame(minHeight: JelementStyle.minimumHitSize)
                        .accessibilityIdentifier("inboxMenu.reorderLabels")
                    }
                }
                .compoundListSectionHeader()
            } footer: {
                Text(UntranslatedL10n.screenLabelLocalIos).compoundListSectionFooter()
            }
            
            if !context.viewState.networks.isEmpty {
                Section {
                    ForEach(context.viewState.networks) { network in
                        Button {
                            context.send(viewAction: .show(.network(network)))
                        } label: {
                            HStack(spacing: 12) {
                                InboxNetworkBadge(network: network).accessibilityHidden(true)
                                Text(network.name).foregroundStyle(.compound.textPrimary)
                                Spacer()
                                CompoundIcon(\.chevronRight, size: .small, relativeTo: .body)
                                    .foregroundStyle(.compound.iconTertiary)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: JelementStyle.minimumHitSize)
                            .contentShape(Rectangle())
                        }
                        .listRowBackground(Color.compound.bgCanvasDefaultLevel1)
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
        .environment(\.editMode, .constant(context.viewState.isReordering ? .active : .inactive))
        .alert(item: $context.alertInfo)
        .onDisappear { context.send(viewAction: .setReordering(false)) }
        .tint(JelementStyle.accent)
        .navigationTitle(UntranslatedL10n.screenInboxMenuTitleIos)
        .onAppear { context.send(viewAction: .appeared) }
    }
    
    private var labelRows: some View {
        let labels = context.viewState.labels
        let order = labels.map(\.id)
        return ForEach(Array(labels.enumerated()), id: \.element.id) { index, label in
            Group {
                if context.viewState.isReordering {
                    labelRow(label)
                        .listRowBackground(Color.compound.bgCanvasDefaultLevel1)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("inboxMenu.movableLabel")
                        .accessibilityActions {
                            if index > 0 {
                                Button(UntranslatedL10n.a11yMoveLabelUpIos) {
                                    context.send(viewAction: .moveLabels(IndexSet(integer: index), to: index - 1, in: order))
                                }
                            }
                            if index + 1 < labels.count {
                                Button(UntranslatedL10n.a11yMoveLabelDownIos) {
                                    context.send(viewAction: .moveLabels(IndexSet(integer: index), to: index + 2, in: order))
                                }
                            }
                        }
                } else {
                    Button {
                        context.send(viewAction: .show(.folder(.label(label.id))))
                    } label: {
                        labelRow(label)
                    }
                    .listRowBackground(Color.compound.bgCanvasDefaultLevel1)
                    .contextMenu { labelActions(label.id) }
                    .accessibilityActions { labelActions(label.id) }
                }
            }
            .moveDisabled(!context.viewState.isReordering)
        }
        .onMove { offsets, destination in
            context.send(viewAction: .moveLabels(offsets, to: destination, in: order))
        }
    }
    
    private func labelRow(_ label: InboxLabel) -> some View {
        HStack(spacing: 12) {
            InboxLabelIcon(label: label)
            Text(label.displayName(in: context.viewState.labels))
                .foregroundStyle(.compound.textPrimary)
            Spacer()
            if !context.viewState.isReordering {
                CompoundIcon(\.chevronRight, size: .small, relativeTo: .body)
                    .foregroundStyle(.compound.iconTertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: JelementStyle.minimumHitSize)
        .contentShape(Rectangle())
    }
    
    private func shortcut(_ destination: InboxDestination, title: String, icon: KeyPath<CompoundIcons, Image>) -> some View {
        ListRow(label: .default(title: title, icon: icon),
                kind: .navigationLink { context.send(viewAction: .show(destination)) })
    }
    
    @ViewBuilder
    private func labelActions(_ id: UUID) -> some View {
        Button {
            context.send(viewAction: .label(.init(id: id)))
        } label: {
            Label(UntranslatedL10n.screenLabelEditIos, icon: \.edit)
        }
        Button(role: .destructive) {
            context.send(viewAction: .confirmDeleteLabel(id))
        } label: {
            Label(UntranslatedL10n.screenLabelDeleteIos, icon: \.delete)
        }
        .accessibilityIdentifier("inboxMenu.deleteLabel")
    }
}

struct InboxMenuScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        content(withLabels: true)
            .previewDisplayName("Inbox menu")
        content(withLabels: true, reordering: true)
            .previewDisplayName("Reorder labels")
        content(withLabels: false)
            .preferredColorScheme(.dark)
            .previewDisplayName("No labels")
        content(withLabels: true)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Large text")
    }
    
    private static func content(withLabels: Bool, reordering: Bool = false) -> some View {
        let store = InboxLabelStore.inMemory()
        if withLabels {
            try? store.save(.init(name: "Trips", roomIDs: ["one", "two"]))
            try? store.save(.init(name: "Family", roomIDs: ["two"], icon: .home, colour: .green))
        }
        let viewModel = InboxMenuScreenViewModel(parameters: .init(labels: store, supportsArchive: withLabels, appSettings: .volatile()))
        viewModel.context.send(viewAction: .setReordering(reordering))
        return ElementNavigationStack {
            InboxMenuScreen(context: viewModel.context)
        }
    }
}
