// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import Foundation

final class InboxLabelEditorScreenViewModel: StateStoreViewModelV2<InboxLabelEditorScreenViewState, InboxLabelEditorScreenViewAction>, InboxLabelEditorScreenViewModelProtocol {
    private let store: InboxLabelStore
    private var original: InboxLabel?
    private let actions = PassthroughSubject<InboxLabelEditorScreenCoordinatorAction, Never>()
    var actionsPublisher: AnyPublisher<InboxLabelEditorScreenCoordinatorAction, Never> { actions.eraseToAnyPublisher() }
    
    init(parameters: InboxLabelEditorScreenCoordinatorParameters) {
        store = parameters.store
        store.retryLoading()
        original = store.labelsPublisher.value.first { $0.id == parameters.labelID }
        let draft = original ?? InboxLabel(name: "", roomIDs: parameters.preselectedRoomIDs)
        super.init(initialViewState: .init(editing: original != nil,
                                           unavailable: store.hasLoadError || (parameters.labelID != nil && original == nil),
                                           bindings: .init(draft: draft)),
                   mediaProvider: parameters.mediaProvider)
        let provider = parameters.staticRoomSummaryProvider
        provider.roomListPublisher.combineLatest(provider.statePublisher)
            .sink { [weak self] rooms, loadingState in
                guard let self else { return }
                var ineligible = Set<String>()
                state.rooms = rooms.filter { room in
                    guard room.isJoined, !room.isSpace, !room.isTombstoned, room.joinRequestType == nil else {
                        ineligible.insert(room.id)
                        return false
                    }
                    return true
                }
                state.bindings.draft.roomIDs.subtract(ineligible.subtracting(original?.roomIDs ?? []))
                state.unavailableRooms = rooms.filter { ineligible.contains($0.id) && original?.roomIDs.contains($0.id) == true }
                if case .loaded(let count) = loadingState {
                    state.loaded = count == 0 || !rooms.isEmpty
                } else {
                    state.loaded = false
                }
            }
            .store(in: &cancellables)
    }
    
    override func process(viewAction: InboxLabelEditorScreenViewAction) {
        switch viewAction {
        case .toggle(let id):
            guard state.rooms.contains(where: { $0.id == id }) || state.unavailableRooms.contains(where: { $0.id == id }) else { return }
            state.bindings.draft.roomIDs.formSymmetricDifference([id])
        case .save:
            let draft = state.bindings.draft
            guard original != nil || !draft.roomIDs.isEmpty else { return }
            persist(.saved(draft.id)) { try store.save(draft, replacing: original) }
        case .confirmDelete:
            guard let original else { return }
            state.bindings.alertInfo = .init(id: "delete",
                                             title: UntranslatedL10n.screenLabelDeleteIos,
                                             message: UntranslatedL10n.screenLabelDeleteMessageIos,
                                             primaryButton: .init(title: L10n.actionDelete, role: .destructive) { [weak self] in
                                                 guard let self else { return }
                                                 self.persist(.deleted) { try self.store.delete(original) }
                                             },
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
        case .cancel:
            actions.send(.cancel)
        }
    }
    
    private func persist(_ action: InboxLabelEditorScreenCoordinatorAction, change: () throws -> Void) {
        guard !state.unavailable else { return }
        do {
            try change()
            actions.send(action)
        } catch InboxLabelStore.Failure.stale {
            state.bindings.alertInfo = .init(id: "stale",
                                             title: L10n.commonError,
                                             message: UntranslatedL10n.screenLabelErrorReloadIos,
                                             primaryButton: .init(title: UntranslatedL10n.screenLabelReloadIos) { [weak self] in self?.reload() },
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil))
        } catch {
            state.bindings.alertInfo = .init(id: "save", title: L10n.commonError, message: UntranslatedL10n.screenLabelErrorSaveIos)
        }
    }
    
    private func reload() {
        store.reload()
        guard !store.hasLoadError else {
            state.unavailable = true
            return
        }
        guard let original else { return }
        guard let latest = store.labelsPublisher.value.first(where: { $0.id == original.id }) else {
            actions.send(.cancel)
            return
        }
        self.original = latest
        state.bindings.draft = latest
    }
}
