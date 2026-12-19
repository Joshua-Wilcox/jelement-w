//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct InboxPreferencesScreenCoordinatorParameters {
    let appSettings: AppSettings
    let supportsArchive: Bool
}

final class InboxPreferencesScreenCoordinator: CoordinatorProtocol {
    private let viewModel: InboxPreferencesScreenViewModelProtocol
    
    init(parameters: InboxPreferencesScreenCoordinatorParameters) {
        viewModel = InboxPreferencesScreenViewModel(appSettings: parameters.appSettings,
                                                    supportsArchive: parameters.supportsArchive)
    }
    
    func toPresentable() -> AnyView {
        AnyView(InboxPreferencesScreen(context: viewModel.context))
    }
}
