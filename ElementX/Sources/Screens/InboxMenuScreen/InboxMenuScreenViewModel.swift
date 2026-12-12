//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine

final class InboxMenuScreenViewModel: StateStoreViewModelV2<InboxMenuScreenViewState, InboxMenuScreenViewAction>, InboxMenuScreenViewModelProtocol {
    private let labels: InboxLabelStore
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
                state.labels = labels
                state.labelReadError = self.labels.hasLoadError
            }
            .store(in: &cancellables)
        parameters.selectionPublisher
            .weakAssign(to: \.state.selection, on: self)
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
        case .show(let destination): actions.send(.show(destination))
        case .label(let request): actions.send(.label(request))
        case .settings: actions.send(.settings)
        case .spaces: actions.send(.spaces)
        case .appeared: labels.retryLoading()
        }
    }
}
