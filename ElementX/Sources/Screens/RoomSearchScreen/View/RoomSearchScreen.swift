// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Compound
import SwiftUI

struct RoomSearchScreen: View {
    @Bindable var context: RoomSearchScreenViewModel.Context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    private var query: Binding<String> {
        Binding(get: { context.viewState.query }, set: { context.send(viewAction: .updateQuery($0)) })
    }
    
    var body: some View {
        let state = context.viewState
        ElementNavigationStack {
            List {
                Text(UntranslatedL10n.screenRoomSearchCoverageIos)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
                    .listRowSeparator(.hidden)
                ForEach(state.results, id: \.eventID) { result in
                    Button {
                        context.send(viewAction: .selectEvent(result.eventID, generation: state.generation))
                    } label: {
                        row(result)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("roomSearch.result")
                }
                status(state)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(state.roomName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.actionCancel) { context.send(viewAction: .cancel) }
                        .accessibilityIdentifier("roomSearch.cancel")
                }
            }
            .searchable(text: query, placement: .navigationBarDrawer(displayMode: .always), prompt: UntranslatedL10n.screenRoomSearchPromptIos)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
        .tint(JelementStyle.accent)
    }
    
    private func row(_ result: SearchServiceResult) -> some View {
        let message = SearchScreenMessage(result, roomSummary: nil, isOutgoing: result.sender.id == context.viewState.ownUserID)
        let snippet = RoomSearchSnippet(body: message.messageBody ?? message.mediaPreview?.title ?? L10n.commonGallery, query: context.viewState.query)
        let metadata = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        return HStack(alignment: .top, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                LoadableAvatarImage(url: result.sender.avatarURL, name: result.sender.displayName,
                                    contentID: result.sender.id, avatarSize: .user(on: .timeline), mediaProvider: context.mediaProvider)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                metadata {
                    Text(message.senderName)
                        .font(.compound.bodyMDSemibold)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(result.timestamp, format: .dateTime.day().month().year().hour().minute())
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                }
                Text("\(snippet.prefix)\(Text(snippet.match).bold().foregroundStyle(JelementStyle.accent))\(snippet.suffix)")
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: JelementStyle.minimumHitSize, alignment: .leading)
        .contentShape(Rectangle())
    }
    
    @ViewBuilder
    private func status(_ state: RoomSearchScreenViewState) -> some View {
        switch state.phase {
        case .initial:
            EmptyView()
        case .loading:
            ProgressView(L10n.commonLoading)
                .frame(maxWidth: .infinity)
        case .complete:
            if state.results.isEmpty {
                Text(UntranslatedL10n.screenRoomSearchEmptyIos)
                    .accessibilityIdentifier("roomSearch.empty")
            }
        case .more:
            if state.results.isEmpty {
                Text(UntranslatedL10n.screenRoomSearchMoreIos)
            }
            Button(L10n.actionLoadMore) { context.send(viewAction: .loadMore(state.generation)) }
                .accessibilityIdentifier("roomSearch.loadMore")
        case .failed, .pageFailed:
            Text(state.phase == .failed ? UntranslatedL10n.screenRoomSearchErrorIos : UntranslatedL10n.screenRoomSearchPageErrorIos)
            Button(L10n.actionRetry) { context.send(viewAction: .retry(state.generation)) }
                .accessibilityIdentifier("roomSearch.retry")
        }
    }
}

struct RoomSearchScreen_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        preview(.initial).previewDisplayName("Search")
        preview(.loading).previewDisplayName("Searching")
        preview(.complete).previewDisplayName("No matches")
        preview(.more).previewDisplayName("Unresolved page")
        preview(.more, withResult: true).previewDisplayName("Results")
        preview(.more, withResult: true).preferredColorScheme(.dark).previewDisplayName("Dark results")
        preview(.more, withResult: true).dynamicTypeSize(.accessibility3).previewDisplayName("Large results")
        preview(.failed).previewDisplayName("Unavailable")
        preview(.pageFailed, withResult: true).previewDisplayName("Page error")
    }
    
    private static func preview(_ phase: RoomSearchScreenViewState.Phase, withResult: Bool = false) -> some View {
        let viewModel = RoomSearchScreenViewModel(roomID: "!chat:example.org", roomName: "Book club", ownUserID: "@self:example.org", mediaProvider: MediaProviderMock(.init())) { nil }
        viewModel.state.phase = phase
        viewModel.state.query = phase == .initial ? "" : "Thursday"
        if withResult {
            viewModel.state.results = [.init(roomID: "!chat:example.org", eventID: "$one",
                                             sender: .init(id: "@alex:example.org", displayName: "Alex"),
                                             content: .message(.text(.init(body: "Can we meet at the library on Thursday?"))),
                                             timestamp: Date(timeIntervalSince1970: 1_722_510_000))]
        }
        return RoomSearchScreen(context: viewModel.context)
    }
}
