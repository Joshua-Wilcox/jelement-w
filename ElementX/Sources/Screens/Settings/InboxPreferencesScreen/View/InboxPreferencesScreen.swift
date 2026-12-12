//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct InboxPreferencesScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    
    @Bindable var context: InboxPreferencesScreenViewModelType.Context
    
    var body: some View {
        Form {
            Section {
                ListRow(label: .plain(title: UntranslatedL10n.screenInboxPreferencesMinimalIos),
                        kind: .toggle($context.usesMinimalInbox))
                    .accessibilityIdentifier(A11yIdentifiers.homeScreen.minimalInbox)
            } footer: {
                Text(UntranslatedL10n.screenInboxPreferencesMinimalFooterIos)
                    .compoundListSectionFooter()
            }
            
            Section {
                let left = UntranslatedL10n.screenInboxPreferencesSwipeLeftIos
                let right = UntranslatedL10n.screenInboxPreferencesSwipeRightIos
                directionPicker(layoutDirection == .leftToRight ? right : left, selection: $context.leadingAction)
                directionPicker(layoutDirection == .leftToRight ? left : right, selection: $context.trailingAction)
                ListRow(label: .plain(title: UntranslatedL10n.screenInboxPreferencesFullSwipeIos),
                        kind: .toggle($context.allowsFullSwipe))
            } header: {
                Text(UntranslatedL10n.screenInboxPreferencesSwipeActionsIos)
                    .compoundListSectionHeader()
            } footer: {
                Text(UntranslatedL10n.screenInboxPreferencesSwipeFooterIos)
                    .compoundListSectionFooter()
            }
            
            Section {
                ListRow(label: .plain(title: UntranslatedL10n.screenInboxPreferencesShowPinsIos),
                        kind: .toggle($context.showsPinnedChats))
                ListRow(label: .plain(title: UntranslatedL10n.screenInboxPreferencesShowNetworkBadgesIos),
                        kind: .toggle($context.showsNetworkBadges))
                    .disabled(context.usesMinimalInbox)
            } footer: {
                Text(UntranslatedL10n.screenInboxPreferencesDeviceFooterIos)
                    .compoundListSectionFooter()
            }
        }
        .compoundList()
        .navigationTitle(UntranslatedL10n.screenInboxPreferencesTitleIos)
        .navigationBarTitleDisplayMode(.inline)
    }
    
    @ViewBuilder
    private func directionPicker(_ title: String, selection: Binding<InboxSwipeAction>) -> some View {
        let actions = context.viewState.availableActions
        if dynamicTypeSize > .xLarge {
            Menu {
                Picker(title, selection: selection) {
                    ForEach(actions, id: \.self) { action in
                        Text(action.localizedName).tag(action)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .foregroundStyle(.compound.textPrimary)
                    HStack(spacing: 8) {
                        Text(selection.wrappedValue.localizedName)
                            .foregroundStyle(.compound.textSecondary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote)
                            .accessibilityHidden(true)
                    }
                }
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .listRowBackground(Color.compound.bgCanvasDefaultLevel1)
            .accessibilityLabel(title)
            .accessibilityValue(selection.wrappedValue.localizedName)
        } else {
            ListRow(label: .plain(title: title),
                    kind: .picker(selection: selection, items: actions.map { (title: $0.localizedName, tag: $0) }))
        }
    }
}

extension InboxSwipeAction {
    var localizedName: String {
        switch self {
        case .readState: UntranslatedL10n.screenInboxPreferencesReadStateIos
        case .favourite: UntranslatedL10n.screenInboxPreferencesPinIos
        case .lowPriority: L10n.screenRoomlistFilterLowPriority
        case .mute: UntranslatedL10n.screenInboxPreferencesMuteIos
        case .archive: UntranslatedL10n.screenInboxPreferencesArchiveIos
        case .none: UntranslatedL10n.screenInboxPreferencesNoActionIos
        }
    }
}

struct InboxPreferencesScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        content(supportsArchive: true)
            .previewDisplayName("Inbox preferences")
        content(supportsArchive: true, minimal: true)
            .previewDisplayName("Minimal inbox")
        content(supportsArchive: false)
            .preferredColorScheme(.dark)
            .previewDisplayName("Inbox preferences without archive")
        content(supportsArchive: true)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Inbox preferences large text")
    }
    
    private static func content(supportsArchive: Bool, minimal: Bool = false) -> some View {
        let settings = AppSettings.volatile()
        settings.inboxPreferences.usesMinimalInbox = minimal
        let viewModel = InboxPreferencesScreenViewModel(appSettings: settings, supportsArchive: supportsArchive)
        return ElementNavigationStack {
            InboxPreferencesScreen(context: viewModel.context)
        }
    }
}
