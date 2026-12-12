//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

final class InboxMenuScreenViewModel: StateStoreViewModelV2<InboxMenuScreenViewState, InboxMenuScreenViewAction>, InboxMenuScreenViewModelProtocol {
    private let labels: InboxLabelStore
    private var movingLabels = false
    private let actions = PassthroughSubject<InboxMenuScreenCoordinatorAction, Never>()
    var actionsPublisher: AnyPublisher<InboxMenuScreenCoordinatorAction, Never> { actions.eraseToAnyPublisher() }
    
    init(parameters: InboxMenuScreenCoordinatorParameters) {
        labels = parameters.labels
        super.init(initialViewState: .init(labels: labels.labelsPublisher.value,
                                           labelReadError: labels.hasLoadError,
                                           supportsArchive: parameters.supportsArchive,
                                           lowPriorityEnabled: parameters.appSettings.lowPriorityFilterEnabled))
        labels.labelsPublisher
            .sink { [weak self] labels in
                guard let self else { return }
                if self.labels.hasLoadError || (!movingLabels && state.labels.map(\.id) != labels.map(\.id)) {
                    state.isReordering = false
                }
                state.labels = labels
                state.labelReadError = self.labels.hasLoadError
            }
            .store(in: &cancellables)
        parameters.networks?.publisher
            .weakAssign(to: \.state.networks, on: self)
            .store(in: &cancellables)
        parameters.appSettings.lowPriorityFilterEnabledPublisher
            .weakAssign(to: \.state.lowPriorityEnabled, on: self)
            .store(in: &cancellables)
    }
    
    override func process(viewAction: InboxMenuScreenViewAction) {
        switch viewAction {
        case .show(let destination):
            if case .folder(.label(let id)) = destination {
                guard !state.labelReadError, state.labels.contains(where: { $0.id == id }) else { return }
            }
            actions.send(.show(destination))
        case .label(let request): actions.send(.label(request))
        case .settings: actions.send(.settings)
        case .spaces: actions.send(.spaces)
        case .appeared: labels.retryLoading()
        case .setReordering(let enabled):
            state.isReordering = enabled && !state.labelReadError && state.labels.count > 1
        case .moveLabels(let offsets, let destination, let order):
            guard state.isReordering else { return }
            movingLabels = true
            defer { movingLabels = false }
            persist { try labels.move(from: offsets, to: destination, in: order) }
        case .confirmDeleteLabel(let id):
            guard !state.labelReadError, let label = state.labels.first(where: { $0.id == id }) else { return }
            state.bindings.alertInfo = .deleteLabel(label.displayName(in: state.labels)) { [weak self] in
                guard let self else { return }
                self.persist { try self.labels.delete(label) }
            }
        }
    }
    
    private func persist(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            state.isReordering = false
            labels.reload()
            Task { state.bindings.alertInfo = .labelChangeFailed }
        }
    }
}
