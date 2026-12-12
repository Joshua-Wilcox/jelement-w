// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import SwiftUI

struct InboxLabelEditorScreenCoordinatorParameters {
    let store: InboxLabelStore
    let staticRoomSummaryProvider: StaticRoomSummaryProviderProtocol
    let mediaProvider: MediaProviderProtocol
    var labelID: UUID?
    var preselectedRoomIDs: Set<String> = []
}

enum InboxLabelEditorScreenCoordinatorAction {
    case saved(UUID)
    case deleted
    case cancel
}

final class InboxLabelEditorScreenCoordinator: CoordinatorProtocol {
    private let viewModel: InboxLabelEditorScreenViewModelProtocol
    var actionsPublisher: AnyPublisher<InboxLabelEditorScreenCoordinatorAction, Never> { viewModel.actionsPublisher }
    
    init(parameters: InboxLabelEditorScreenCoordinatorParameters) {
        viewModel = InboxLabelEditorScreenViewModel(parameters: parameters)
    }
    
    func toPresentable() -> AnyView {
        AnyView(InboxLabelEditorScreen(context: viewModel.context))
    }
}
