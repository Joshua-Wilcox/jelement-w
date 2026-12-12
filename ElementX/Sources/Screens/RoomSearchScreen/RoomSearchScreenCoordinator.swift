// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import SwiftUI

struct RoomSearchScreenCoordinatorParameters {
    let roomID: String
    let roomName: String
    let ownUserID: String
    let mediaProvider: MediaProviderProtocol
    let makeSearchService: () -> SearchServiceProxyProtocol?
}

enum RoomSearchScreenCoordinatorAction {
    case selectEvent(eventID: String)
    case cancel
}

final class RoomSearchScreenCoordinator: CoordinatorProtocol {
    private let viewModel: RoomSearchScreenViewModelProtocol
    var actionsPublisher: AnyPublisher<RoomSearchScreenCoordinatorAction, Never> {
        viewModel.actionsPublisher.map { action -> RoomSearchScreenCoordinatorAction in
            switch action {
            case .selectEvent(let eventID): .selectEvent(eventID: eventID)
            case .cancel: .cancel
            }
        }.eraseToAnyPublisher()
    }
    
    init(parameters: RoomSearchScreenCoordinatorParameters) {
        viewModel = RoomSearchScreenViewModel(roomID: parameters.roomID,
                                              roomName: parameters.roomName,
                                              ownUserID: parameters.ownUserID,
                                              mediaProvider: parameters.mediaProvider,
                                              makeSearchService: parameters.makeSearchService)
    }
    
    func stop() {
        viewModel.context.send(viewAction: .stop)
    }
    
    func toPresentable() -> AnyView {
        AnyView(RoomSearchScreen(context: viewModel.context))
    }
}
