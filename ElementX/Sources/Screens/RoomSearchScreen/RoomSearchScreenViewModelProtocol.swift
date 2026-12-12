// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine

protocol RoomSearchScreenViewModelProtocol {
    var actionsPublisher: AnyPublisher<RoomSearchScreenViewModelAction, Never> { get }
    var context: RoomSearchScreenViewModelType.Context { get }
}
