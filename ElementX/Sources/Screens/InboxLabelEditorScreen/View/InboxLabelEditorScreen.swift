// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Compound
import SwiftUI

struct InboxLabelEditorScreen: View {
    @Bindable var context: InboxLabelEditorScreenViewModel.Context
    private var state: InboxLabelEditorScreenViewState { context.viewState }
    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 4)]
    
    var body: some View {
        ElementNavigationStack {
            Group {
                if state.unavailable {
                    Text(UntranslatedL10n.screenLabelErrorLoadIos).padding()
                } else {
                    picker
                }
            }
            .navigationTitle(state.editing ? UntranslatedL10n.screenLabelEditIos : UntranslatedL10n.screenLabelNewIos)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.actionCancel) { context.send(viewAction: .cancel) }
                }
                if !state.unavailable {
                    ToolbarItem(placement: .confirmationAction) {
                        NavigationLink(L10n.actionNext) { details }
                            .disabled(!state.editing && context.draft.roomIDs.isEmpty)
                    }
                }
            }
        }
        .tint(JelementStyle.accent)
    }
    
    private var picker: some View {
        let matches = state.matches
        let selected = context.draft.roomIDs
        return List {
            Section {
                Text(UntranslatedL10n.screenLabelLocalIos)
                    .font(.compound.bodySM)
                    .foregroundStyle(Color.compound.textSecondary)
            }
            if context.query.isEmpty, !state.unavailableRooms.isEmpty {
                Section {
                    ForEach(state.unavailableRooms, id: \.id) { room in
                        row(room, selected: selected.contains(room.id))
                    }
                } header: {
                    Text(UntranslatedL10n.screenLabelUnavailableChatsIos)
                } footer: {
                    Text(UntranslatedL10n.screenLabelUnavailableChatsDetailIos)
                }
            }
            if matches.isEmpty {
                if !state.loaded, state.rooms.isEmpty {
                    ProgressView(L10n.commonLoading)
                } else {
                    Text(state.rooms.isEmpty ? UntranslatedL10n.screenLabelEmptyIos : L10n.commonNoResults)
                }
            } else {
                if !selected.isEmpty {
                    Section(UntranslatedL10n.screenLabelSelectedIos(selected.count)) {
                        ForEach(matches.filter { selected.contains($0.id) }, id: \.id) { row($0, selected: true) }
                    }
                }
                Section(L10n.commonChats) {
                    ForEach(matches.filter { !selected.contains($0.id) }, id: \.id) { row($0, selected: false) }
                }
            }
        }
        .compoundList()
        .searchable(text: $context.query, placement: .navigationBarDrawer(displayMode: .always), prompt: UntranslatedL10n.screenLabelSearchIos)
    }
    
    private func row(_ room: RoomSummary, selected: Bool) -> some View {
        Button {
            context.send(viewAction: .toggle(room.id))
        } label: {
            HStack(spacing: 12) {
                RoomAvatarImage(avatar: room.avatar, avatarSize: .custom(36), mediaProvider: context.mediaProvider)
                    .accessibilityHidden(true)
                Text(room.name).font(.compound.bodyLG).foregroundStyle(Color.compound.textPrimary)
                Spacer()
                CompoundIcon(selected ? \.checkCircle : \.circle)
                    .foregroundStyle(selected ? JelementStyle.accent : Color.compound.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: JelementStyle.minimumHitSize)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    
    var details: some View {
        Form {
            Section {
                InboxLabelIcon(label: context.draft, size: 60)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
                TextField(L10n.commonName, text: $context.draft.name)
                    .accessibilityIdentifier(A11yIdentifiers.homeScreen.labelName)
            } footer: {
                Text(UntranslatedL10n.screenLabelLocalIos).compoundListSectionFooter()
            }
            Section(UntranslatedL10n.screenLabelColourIos) {
                LazyVGrid(columns: columns) {
                    ForEach(InboxLabel.Colour.allCases, id: \.self) { colour in
                        choice(colour.style.name, selected: context.draft.colour == colour) {
                            context.draft.colour = colour
                        } content: {
                            Circle().fill(colour.style.tint).frame(width: 28, height: 28)
                        }
                    }
                }
            }
            Section(UntranslatedL10n.screenLabelIconIos) {
                LazyVGrid(columns: columns) {
                    ForEach(InboxLabel.Icon.allCases, id: \.self) { icon in
                        choice(icon.name, selected: context.draft.icon == icon) {
                            context.draft.icon = icon
                        } content: {
                            icon.image
                        }
                    }
                }
            }
            if state.editing {
                Button(UntranslatedL10n.screenLabelDeleteIos, role: .destructive) { context.send(viewAction: .confirmDelete) }
            }
        }
        .compoundList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(UntranslatedL10n.screenLabelDetailsIos)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.actionSave) { context.send(viewAction: .save) }
                    .disabled(context.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!state.editing && context.draft.roomIDs.isEmpty))
            }
        }
        .alert(item: $context.alertInfo)
    }
    
    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) {
            content()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .overlay { if selected { Circle().strokeBorder(JelementStyle.accent, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct InboxLabelIcon: View {
    let label: InboxLabel
    var size: CGFloat = 24
    
    var body: some View {
        label.icon.image
            .dynamicTypeSize(.large)
            .scaleEffect(size / 36)
            .frame(width: size, height: size)
            .foregroundStyle(label.colour.style.tint)
            .background(label.colour.style.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

private extension InboxLabel.Colour {
    var style: (tint: Color, name: String) {
        switch self {
        case .blue: (JelementStyle.accent, UntranslatedL10n.commonChatBackgroundBlueIos)
        case .purple: (.purple, UntranslatedL10n.commonChatBackgroundPurpleIos)
        case .pink: (.pink, UntranslatedL10n.a11yLabelPinkIos)
        case .red: (.red, UntranslatedL10n.a11yLabelRedIos)
        case .orange: (.orange, UntranslatedL10n.a11yLabelOrangeIos)
        case .green: (.green, UntranslatedL10n.commonChatBackgroundGreenIos)
        }
    }
}

private extension InboxLabel.Icon {
    var name: String {
        switch self {
        case .tag: UntranslatedL10n.a11yLabelTagIos
        case .chat: L10n.commonChats
        case .person: L10n.commonPeople
        case .pin: L10n.commonPinned
        case .home: UntranslatedL10n.a11yLabelHomeIos
        case .folder: UntranslatedL10n.a11yLabelFolderIos
        }
    }
    
    @ViewBuilder var image: some View {
        switch self {
        case .tag:
            Path { path in
                path.addLines([CGPoint(x: 2, y: 2), CGPoint(x: 11, y: 2), CGPoint(x: 22, y: 13), CGPoint(x: 13, y: 22), CGPoint(x: 2, y: 11)])
                path.closeSubpath()
                path.addEllipse(in: CGRect(x: 6, y: 6, width: 3, height: 3))
            }
            .stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            .frame(width: 24, height: 24)
        case .chat: CompoundIcon(\.chat)
        case .person: CompoundIcon(\.userProfile)
        case .pin: CompoundIcon(\.pinSolid)
        case .home: CompoundIcon(\.home)
        case .folder: CompoundIcon(\.folder)
        }
    }
}

struct InboxLabelEditorScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        editor(.loaded(.mockRooms))
        editor(.loaded(.mockRooms), editing: true)
        editor(.loaded([]))
        editor(.loading)
        editor(.loaded([]), labelID: UUID())
        ElementNavigationStack { editor(.loaded([])).details }
        ElementNavigationStack { editor(.loaded(.mockRooms), editing: true).details }
    }
    
    private static func editor(_ state: RoomSummaryProviderMockConfigurationState, labelID: UUID? = nil, editing: Bool = false) -> InboxLabelEditorScreen {
        let store = InboxLabelStore.inMemory()
        let label = InboxLabel(name: "Book club", roomIDs: ["1"], icon: .chat, colour: .purple)
        if editing { try? store.save(label) }
        let viewModel = InboxLabelEditorScreenViewModel(parameters: .init(store: store,
                                                                          staticRoomSummaryProvider: RoomSummaryProviderMock(.init(state: state)),
                                                                          mediaProvider: MediaProviderMock(.init()),
                                                                          labelID: editing ? label.id : labelID,
                                                                          preselectedRoomIDs: []))
        return InboxLabelEditorScreen(context: viewModel.context)
    }
}
