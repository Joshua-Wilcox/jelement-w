//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

struct InboxMenuScreenCoordinatorParameters {
    let labels: InboxLabelStore
    let supportsArchive: Bool
    let appSettings: AppSettings
    var networks: InboxNetworkCatalog?
    var selectionPublisher: CurrentValuePublisher<SavedInboxFilters?, Never> = .init(nil)
}

final class InboxMenuScreenCoordinator: CoordinatorProtocol {
    private let viewModel: InboxMenuScreenViewModelProtocol
    var actionsPublisher: AnyPublisher<InboxMenuScreenCoordinatorAction, Never> { viewModel.actionsPublisher }
    
    init(parameters: InboxMenuScreenCoordinatorParameters) {
        viewModel = InboxMenuScreenViewModel(parameters: parameters)
    }
    
    func toPresentable() -> AnyView {
        AnyView(InboxMenuScreen(context: viewModel.context))
    }
}
