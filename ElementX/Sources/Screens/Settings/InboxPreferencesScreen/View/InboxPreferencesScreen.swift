//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct InboxPreferencesScreen: View {
    @Environment(\.layoutDirection) private var layoutDirection
    
    @Bindable var context: InboxPreferencesScreenViewModelType.Context
    
    var body: some View {
        Form {
            Section {
                ListRow(label: .plain(title: layoutDirection == .leftToRight ? UntranslatedL10n.screenInboxPreferencesSwipeRightIos : UntranslatedL10n.screenInboxPreferencesSwipeLeftIos),
                        kind: .picker(selection: $context.leadingAction,
                                      items: context.viewState.availableActions.map { (title: $0.localizedName, tag: $0) }))
                ListRow(label: .plain(title: layoutDirection == .leftToRight ? UntranslatedL10n.screenInboxPreferencesSwipeLeftIos : UntranslatedL10n.screenInboxPreferencesSwipeRightIos),
                        kind: .picker(selection: $context.trailingAction,
                                      items: context.viewState.availableActions.map { (title: $0.localizedName, tag: $0) }))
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
            } footer: {
                Text(UntranslatedL10n.screenInboxPreferencesDeviceFooterIos)
                    .compoundListSectionFooter()
            }
        }
        .compoundList()
        .navigationTitle(UntranslatedL10n.screenInboxPreferencesTitleIos)
        .navigationBarTitleDisplayMode(.inline)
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
        content(supportsArchive: false)
            .preferredColorScheme(.dark)
            .previewDisplayName("Inbox preferences without archive")
        content(supportsArchive: true)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Inbox preferences large text")
    }
    
    private static func content(supportsArchive: Bool) -> some View {
        let viewModel = InboxPreferencesScreenViewModel(appSettings: .volatile(), supportsArchive: supportsArchive)
        return ElementNavigationStack {
            InboxPreferencesScreen(context: viewModel.context)
        }
    }
}
