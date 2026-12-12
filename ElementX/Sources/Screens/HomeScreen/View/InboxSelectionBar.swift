// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Compound
import SwiftUI

struct InboxSelectionCheck: View {
    let checked: Bool
    
    var body: some View {
        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(checked ? Color.white : Color.compound.iconSecondary, JelementStyle.accentFill)
            .font(.system(size: 23, weight: .medium))
            .background(.compound.bgCanvasDefault, in: Circle())
            .accessibilityHidden(true)
    }
}

struct InboxSelectionBar: View {
    let selection: InboxSelection
    let state: HomeScreenViewState
    let send: (InboxSelection.Action) -> Void
    
    var body: some View {
        HStack(spacing: 4) {
            if let progress = selection.progress {
                ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    .frame(maxWidth: 120)
                    .accessibilityHidden(true)
                Text(UntranslatedL10n.screenRoomlistSelectionProgressIos(progress.completed, progress.total))
                    .font(.compound.bodySMSemibold)
                    .monospacedDigit()
            } else {
                if state.supportsArchive {
                    if selection.ids.isEmpty || !state.targets(for: .archive).isEmpty {
                        operationButton(.archive, symbol: "archivebox")
                    }
                    if !state.targets(for: .restore).isEmpty {
                        operationButton(.restore, symbol: "tray.and.arrow.up")
                    }
                }
                operationButton(.read, symbol: "envelope.open")
                if state.lowPriorityEnabled {
                    Menu {
                        priorityAction(.lowPriority)
                        priorityAction(.normalPriority)
                    } label: {
                        icon(UntranslatedL10n.screenRoomlistChangePriorityIos, symbol: "arrow.up.arrow.down")
                    }
                    .disabled(selection.ids.isEmpty)
                }
                if !state.labelReadError, !state.labels.isEmpty {
                    Menu {
                        ForEach(state.labels) { label in
                            Button(label.displayName(in: state.labels)) { send(.addToLabel(label.id)) }
                                .disabled(label.roomIDs.isSuperset(of: selection.ids))
                        }
                    } label: {
                        icon(UntranslatedL10n.screenRoomlistAddLabelIos, symbol: "tag")
                    }
                    .disabled(selection.ids.isEmpty)
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.compound.borderDisabled) }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
    
    @ViewBuilder
    private func priorityAction(_ operation: InboxSelection.Operation) -> some View {
        let targets = state.targets(for: operation)
        if !targets.isEmpty {
            Button(UntranslatedL10n.screenRoomlistPriorityCountIos(operation.title, targets.count)) {
                send(.apply(operation))
            }
            .disabled(!targets.allSatisfy { state.canUpdate($0) })
        }
    }
    
    private func operationButton(_ operation: InboxSelection.Operation, symbol: String) -> some View {
        let targets = state.targets(for: operation)
        return Button {
            send(.apply(operation))
        } label: {
            icon(operation.title, symbol: symbol)
        }
        .disabled(targets.isEmpty || !targets.allSatisfy { state.canUpdate($0) })
    }
    
    private func icon(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.compound.bodyLG)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }
}

struct InboxSelectionBar_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        content([])
            .previewDisplayName("Selecting")
        content(["pin", "chat"])
            .frame(width: 320)
            .previewDisplayName("Selected chats")
        content(["pin", "chat"], restoring: true)
            .preferredColorScheme(.dark)
            .previewDisplayName("Unarchive")
        content(["pin", "chat"], lowPriority: true)
            .frame(width: 320)
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Mixed priorities")
        content(["chat"], lowPriority: true)
            .previewDisplayName("Normal priority action")
        content(["chat"], progress: .init(total: 2, completed: 1))
            .environment(\.dynamicTypeSize, .accessibility3)
            .previewDisplayName("Updating")
    }
    
    private static func content(_ ids: [String], restoring: Bool = false, lowPriority: Bool = false, progress: InboxSelection.Progress? = nil) -> some View {
        let model = HomeScreen_Previews.viewModel(.rooms, rooms: [.mock(id: "pin", name: "Mira", isFavourite: true),
                                                                  .mock(id: "chat", name: "Grace", isLowPriority: lowPriority, unreadMessagesCount: 2)])
        model.state.selection = .init(ids: ids, progress: progress)
        model.state.supportsArchive = true
        model.state.lowPriorityEnabled = true
        model.state.indexReady = true
        model.state.labels = [.init(name: "Weekend", roomIDs: [])]
        if restoring { model.state.archive.archivedRoomIDs = Set(ids) }
        return VStack(spacing: 8) {
            HomeScreenRoomList(context: model.context)
            InboxSelectionBar(selection: .init(ids: ids, progress: progress), state: model.state) { _ in }
        }
        .background(.compound.bgCanvasDefault)
    }
}
