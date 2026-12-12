// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import SwiftUI

struct MessageBookmarksScreenCoordinatorParameters {
    let store: MessageBookmarkStore
    let staticRoomSummaryProvider: StaticRoomSummaryProviderProtocol
    let roomID: String?
    let previews: CurrentValuePublisher<[String: MessageBookmarkPreview], Never>
}

enum MessageBookmarksScreenCoordinatorAction {
    case select(roomID: String, eventID: String)
    case cancel
}

final class MessageBookmarksScreenCoordinator: CoordinatorProtocol {
    private let viewModel: MessageBookmarksScreenViewModelProtocol
    var actionsPublisher: AnyPublisher<MessageBookmarksScreenCoordinatorAction, Never> { viewModel.actionsPublisher }
    
    init(parameters: MessageBookmarksScreenCoordinatorParameters) {
        viewModel = MessageBookmarksScreenViewModel(parameters: parameters)
    }
    
    func toPresentable() -> AnyView {
        AnyView(MessageBookmarksScreen(context: viewModel.context))
    }
}
