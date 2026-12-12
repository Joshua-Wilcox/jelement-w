// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import SwiftUI

struct InboxSelection {
    enum Action {
        case begin, cancel
        case toggle(String)
        case addToLabel(UUID)
        case apply(Operation)
    }
    
    enum Operation {
        case archive, restore, read, lowPriority, normalPriority
        
        var title: String {
            switch self {
            case .archive: UntranslatedL10n.screenRoomlistArchiveIos
            case .restore: UntranslatedL10n.screenRoomlistRestoreIos
            case .read: L10n.screenRoomlistMarkAsRead
            case .lowPriority: UntranslatedL10n.screenRoomlistMoveToLowPriority
            case .normalPriority: UntranslatedL10n.screenRoomlistMoveToNormalPriorityIos
            }
        }
    }
    
    struct Progress {
        let total: Int
        var completed = 0
    }
    
    let id = UUID()
    var ids: [String] = []
    var progress: Progress?
    
    mutating func toggle(_ id: String) {
        guard progress == nil else { return }
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.append(id)
        }
    }
}

extension HomeScreenViewState {
    var canBeginSelection: Bool {
        guard !bindings.isSearchFieldFocused, bindings.searchQuery.isEmpty else { return false }
        return rooms.contains(where: \.isSelectable) || (usesPinGrid && sections.pinned.contains(where: \.isSelectable))
    }
    
    var selectableRooms: [HomeScreenRoom] {
        let displayed = usesPinGrid ? sections.pinned + sections.unpinned : rooms
        return displayed.filter(\.isSelectable)
    }
    
    mutating func reconcileSelection() {
        guard let selection, !selection.ids.isEmpty else { return }
        let visible = Set(selectableRooms.map(\.id))
        self.selection?.ids.removeAll { !visible.contains($0) }
    }
    
    func targets(for operation: InboxSelection.Operation) -> [String] {
        guard let selection else { return [] }
        switch operation {
        case .archive, .restore:
            guard supportsArchive else { return [] }
            return selection.ids.filter { archive.archivedRoomIDs.contains($0) == (operation == .restore) }
        case .lowPriority, .normalPriority:
            guard lowPriorityEnabled else { return [] }
            let eligible = Set(selectableRooms.filter { $0.isLowPriority == (operation == .normalPriority) }.map(\.id))
            return selection.ids.filter { eligible.contains($0) }
        case .read:
            let unread = Set(selectableRooms.filter(\.badges.isDotShown).map(\.id))
            return selection.ids.filter { unread.contains($0) }
        }
    }
    
    func canUpdate(_ id: String) -> Bool {
        indexReady && !pendingRoomActions.contains(id) && isSettled(id)
    }
    
    func isSettled(_ id: String) -> Bool {
        !pendingTagRoomIDs.contains(id) &&
            !archive.busyRoomIDs.contains(id) && !archive.isCatchingUp
    }
}

extension HomeScreenViewModel {
    private enum PriorityFailure: Error {
        case unconfirmed
    }
    
    private enum ReadFailure: Error {
        case clearedFlagOnly
    }
    
    func allowsDuringSelection(_ action: HomeScreenViewAction) -> Bool {
        guard state.selection != nil else { return true }
        switch action {
        case .selection, .roomVisibilityChanged, .screenAppeared, .screenDisappeared, .sceneActive, .showInbox, .setNetwork: return true
        default: return false
        }
    }
    
    func processSelection(_ action: InboxSelection.Action) {
        switch action {
        case .begin:
            guard state.selection == nil, state.canBeginSelection else { return }
            state.selection = InboxSelection()
        case .cancel:
            cancelSelection()
        case .toggle(let id):
            guard state.selection != nil, state.selectableRooms.contains(where: { $0.id == id }) else { return }
            state.selection?.toggle(id)
        case .addToLabel(let id):
            addSelection(to: id)
        case .apply(let operation):
            requestUpdate(operation)
        }
    }
    
    func cancelSelection() {
        guard state.selection != nil else { return }
        selectionTask?.cancel()
        selectionTask = nil
        state.selection = nil
        if state.bindings.alertInfo?.id == selectionAlertID { state.bindings.alertInfo = nil }
    }
    
    private func addSelection(to id: UUID) {
        guard let selection = state.selection, selection.progress == nil, !selection.ids.isEmpty else { return }
        let store = userSession.inboxLabels
        guard let original = store.labelsPublisher.value.first(where: { $0.id == id }),
              selection.ids.allSatisfy({ currentChat($0) != nil }) else {
            selectionError(UntranslatedL10n.screenLabelErrorSaveIos)
            return
        }
        var label = original
        label.roomIDs.formUnion(selection.ids)
        do {
            try store.save(label, replacing: original)
            cancelSelection()
            showLabelConfirmation()
        } catch {
            selectionError(UntranslatedL10n.screenLabelErrorSaveIos)
        }
    }
    
    private func requestUpdate(_ operation: InboxSelection.Operation) {
        guard let selection = state.selection, selection.progress == nil else { return }
        let ids = state.targets(for: operation)
        guard !ids.isEmpty else { return }
        let start: () -> Void = { [weak self] in
            self?.startUpdate(operation, ids: ids, selection: selection)
        }
        if selection.ids.count == 1, operation != .lowPriority {
            start()
        } else {
            let message = operation == .lowPriority
                ? UntranslatedL10n.screenRoomlistConfirmLowPriorityIos(ids.count, selection.ids.count)
                : UntranslatedL10n.screenRoomlistConfirmSelectionIos(ids.count, selection.ids.count)
            state.bindings.alertInfo = .init(id: selectionAlertID,
                                             title: operation.title,
                                             message: message,
                                             primaryButton: .init(title: operation.title, action: start),
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
        }
    }
    
    private func startUpdate(_ operation: InboxSelection.Operation, ids: [String], selection: InboxSelection) {
        let selectionID = selection.id
        guard state.selection?.id == selectionID, state.selection?.progress == nil else { return }
        guard state.selection?.ids == selection.ids, ids == state.targets(for: operation), ids.allSatisfy({ state.canUpdate($0) }) else {
            selectionError(UntranslatedL10n.screenRoomlistSelectionChangedIos)
            return
        }
        state.selection?.progress = .init(total: ids.count)
        selectionTask = Task { [weak self] in
            for id in ids {
                guard let self, !Task.isCancelled, state.selection?.id == selectionID else { return }
                do {
                    try await updateSelectedChat(id, operation: operation, selectionID: selectionID)
                } catch {
                    guard !Task.isCancelled, state.selection?.id == selectionID else { return }
                    stopSelection(after: error)
                    return
                }
                guard state.selection?.id == selectionID else { return }
                state.selection?.ids.removeAll { $0 == id }
                state.selection?.progress?.completed += 1
            }
            guard let self, state.selection?.id == selectionID else { return }
            if state.selection?.ids.isEmpty == true {
                state.selection = nil
            } else {
                state.selection?.progress = nil
            }
        }
    }
    
    private func stopSelection(after error: Error) {
        state.selection?.progress = nil
        if case PriorityFailure.unconfirmed = error {
            selectionError(UntranslatedL10n.screenRoomlistPriorityStoppedIos)
        } else if case ReadFailure.clearedFlagOnly = error {
            selectionError(UntranslatedL10n.screenRoomlistFlagClearedOnlyIos)
        } else if case BeeperInboxError.rateLimited = error {
            selectionError(UntranslatedL10n.screenRoomlistArchiveRateLimitIos)
        } else {
            selectionError(UntranslatedL10n.screenRoomlistSelectionStoppedIos)
        }
    }
    
    private func updateSelectedChat(_ id: String, operation: InboxSelection.Operation, selectionID: UUID) async throws {
        guard state.targets(for: operation).contains(id), state.canUpdate(id), currentChat(id) != nil else { throw BeeperInboxError.incomplete }
        state.pendingRoomActions.insert(id)
        defer { state.pendingRoomActions.remove(id) }
        switch operation {
        case .lowPriority, .normalPriority:
            let confirmed = await userSession.roomTags.setLowPriority(operation == .lowPriority, roomID: id) { [weak self] in
                self?.canChangePriority(id, operation: operation, selectionID: selectionID) == true
            }
            if !confirmed, state.pendingTagRoomIDs.contains(id) { throw PriorityFailure.unconfirmed }
            guard confirmed, currentChat(id) != nil, state.isSettled(id) else { throw BeeperInboxError.incomplete }
        case .read:
            try await markSelectionRead(id, selectionID: selectionID)
        case .archive, .restore:
            guard let service = userSession.clientProxy.beeperInbox else { throw BeeperInboxError.incomplete }
            try await service.perform(operation == .archive ? .archive : .restore, roomID: id).get()
        }
    }
    
    private func canChangePriority(_ id: String, operation: InboxSelection.Operation, selectionID: UUID) -> Bool {
        guard state.selection?.id == selectionID, state.indexReady, state.targets(for: operation).contains(id),
              state.selectedSpaceFilter?.descendants.contains(id) != false,
              userSession.userSettings.app.lowPriorityFilterEnabled, let summary = currentChat(id),
              summary.isLowPriority == (operation == .normalPriority) else { return false }
        let archive = userSession.clientProxy.beeperInbox?.snapshotPublisher.value ?? state.archive
        guard !archive.isCatchingUp, !archive.busyRoomIDs.contains(id) else { return false }
        let labels = userSession.inboxLabels
        return !state.folder.rooms(in: [summary],
                                   labels: labels.hasLoadError ? [] : labels.labelsPublisher.value,
                                   archive: archive,
                                   drafts: userSession.composerDraftPreviews.snapshotsPublisher.value,
                                   networkID: state.selectedNetwork?.id,
                                   hidesLowPriority: true,
                                   showAllActivity: userSession.userSettings.account.showAllRoomListActivity,
                                   filters: state.bindings.filtersState.activeFilters.set).isEmpty
    }
    
    private func markSelectionRead(_ id: String, selectionID: UUID) async throws {
        guard case let .joined(room) = await userSession.clientProxy.roomForIdentifier(id),
              let summary = currentChat(id), summary.showsUnreadIndicator(showAllActivity: userSession.userSettings.account.showAllRoomListActivity),
              isStillSelected(id, selectionID: selectionID) else { throw BeeperInboxError.incomplete }
        if summary.isMarkedUnread {
            try await room.flagAsUnread(false).get()
            // A manual mark alone can disappear from Unread on flag sync. No message needs a receipt.
            guard summary.hasUnreadMessages || summary.hasUnreadNotifications || summary.hasUnreadMentions else { return }
        }
        do {
            guard isStillSelected(id, selectionID: selectionID), currentChat(id) != nil else { throw BeeperInboxError.incomplete }
            try await room.markAsRead(receiptType: userSession.userSettings.account.sharePresence ? .read : .readPrivate).get()
        } catch {
            if summary.isMarkedUnread { throw ReadFailure.clearedFlagOnly }
            throw error
        }
    }
    
    private func isStillSelected(_ id: String, selectionID: UUID) -> Bool {
        guard !Task.isCancelled, state.selection?.id == selectionID, state.selection?.ids.contains(id) == true,
              state.isSettled(id) else { return false }
        if case .label(let labelID) = state.folder {
            let store = userSession.inboxLabels
            return !store.hasLoadError && store.labelsPublisher.value.contains { $0.id == labelID && $0.roomIDs.contains(id) }
        }
        return true
    }
    
    private func currentChat(_ id: String) -> RoomSummary? {
        let index = userSession.clientProxy.staticRoomSummaryProvider
        guard index.statePublisher.value.isLoaded else { return nil }
        return index.roomListPublisher.value.first {
            $0.id == id && $0.isJoined && !$0.isSpace && $0.joinRequestType == nil && !$0.isTombstoned
        }
    }
    
    private func selectionError(_ message: String) {
        state.bindings.alertInfo = .init(id: UUID(), title: L10n.commonError, message: message)
    }
}
