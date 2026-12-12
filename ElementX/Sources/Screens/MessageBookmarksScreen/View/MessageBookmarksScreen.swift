// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Compound
import SwiftUI

struct MessageBookmarksScreen: View {
    @Bindable var context: MessageBookmarksScreenViewModel.Context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var state: MessageBookmarksScreenViewState { context.viewState }
    
    var body: some View {
        ElementNavigationStack {
            List {
                Section {
                    results
                } header: {
                    Text(UntranslatedL10n.screenBookmarksLocalIos)
                        .textCase(nil)
                }
            }
            .compoundList()
            .searchable(text: $context.query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(UntranslatedL10n.screenBookmarksTitleIos)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.actionDone) { context.send(viewAction: .cancel) }
                }
            }
            .alert(item: $context.alertInfo)
        }
        .tint(JelementStyle.accent)
    }
    
    @ViewBuilder private var results: some View {
        let matches = state.matches
        if state.hasLoadError {
            Text(UntranslatedL10n.screenBookmarksErrorLoadIos)
            Button(L10n.actionRetry) { context.send(viewAction: .retry) }
        } else if matches.isEmpty {
            if state.rows.contains(where: \.loading) {
                ProgressView(L10n.commonLoading)
            } else {
                Text(state.rows.isEmpty ? UntranslatedL10n.screenBookmarksEmptyIos : L10n.commonNoResults)
                    .foregroundStyle(Color.compound.textSecondary)
            }
        } else {
            ForEach(matches) { row in
                HStack(spacing: 8) {
                    Button {
                        context.send(viewAction: .remove(row.id))
                    } label: {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(JelementStyle.accent)
                            .frame(minWidth: JelementStyle.minimumHitSize, minHeight: JelementStyle.minimumHitSize)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(UntranslatedL10n.actionRemoveBookmarkIos)
                    .accessibilityValue(savedDate(row))
                    if row.roomName != nil {
                        Button {
                            context.send(viewAction: .select(row.id))
                        } label: {
                            HStack(spacing: 6) {
                                details(row)
                                CompoundIcon(\.chevronRight, size: .small)
                                    .foregroundStyle(Color.compound.textSecondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint(UntranslatedL10n.a11yJumpToOriginalMessageIos)
                    } else {
                        details(row)
                    }
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
        }
    }
    
    private func details(_ row: MessageBookmarkRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.roomName ?? (row.loading ? L10n.commonLoading : UntranslatedL10n.screenBookmarksUnavailableIos))
                .font(.compound.bodyLGSemibold)
            if let preview = row.preview {
                Text(preview.sender)
                    .font(.compound.bodyMDSemibold)
                    .foregroundStyle(JelementStyle.accent)
                Text(preview.text)
                    .font(.compound.bodyMD)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                if preview.isEdited {
                    Text(L10n.commonEditedSuffix).font(.compound.bodySM)
                }
            }
            HStack(spacing: 6) {
                if row.preview == nil {
                    CompoundIcon(\.chat, size: .small).accessibilityHidden(true)
                }
                Text(savedDate(row)).font(.compound.bodySM)
            }
            .foregroundStyle(Color.compound.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: JelementStyle.minimumHitSize, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    
    private func savedDate(_ row: MessageBookmarkRow) -> String {
        UntranslatedL10n.screenBookmarksSavedIos(row.bookmark.savedAt.formatted(date: .abbreviated, time: .shortened))
    }
}

struct MessageBookmarksScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        let preview = MessageBookmarkPreview(roomID: "a", sender: "Jo", text: "Meet by the station at six?", isEdited: true)
        let rows = [row("a", name: "Weekend plans", preview: preview), row("b", name: "Book club"), row("c")]
        screen(.init(rows: rows))
        screen(.init(rows: rows)).preferredColorScheme(.dark).dynamicTypeSize(.accessibility2)
        screen(.init(rows: [row("d", loading: true)]))
        screen(.init())
        screen(.init(rows: rows, bindings: .init(query: "Coffee")))
        screen(.init(hasLoadError: true))
    }
    
    private static func row(_ id: String, name: String? = nil, loading: Bool = false, preview: MessageBookmarkPreview? = nil) -> MessageBookmarkRow {
        .init(bookmark: .init(roomID: id, eventID: id, savedAt: Date(timeIntervalSince1970: 1_750_000_000)), roomName: name, loading: loading, preview: preview)
    }
    
    private static func screen(_ state: MessageBookmarksScreenViewState) -> MessageBookmarksScreen {
        let model = StateStoreViewModelV2<MessageBookmarksScreenViewState, MessageBookmarksScreenViewAction>(initialViewState: state)
        return MessageBookmarksScreen(context: model.context)
    }
}
