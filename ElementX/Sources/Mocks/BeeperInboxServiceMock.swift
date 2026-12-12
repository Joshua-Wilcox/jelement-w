//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine

final class BeeperInboxServiceMock: BeeperInboxServiceProtocol {
    struct Configuration {
        var snapshot = BeeperInboxSnapshot()
        var perform: (BeeperInboxAction, String) async -> Result<Void, BeeperInboxError> = { _, _ in .success(()) }
    }
    
    let snapshots: CurrentValueSubject<BeeperInboxSnapshot, Never>
    var snapshotPublisher: CurrentValuePublisher<BeeperInboxSnapshot, Never> { snapshots.asCurrentValuePublisher() }
    private let handler: (BeeperInboxAction, String) async -> Result<Void, BeeperInboxError>
    
    init(_ configuration: Configuration) {
        snapshots = .init(configuration.snapshot)
        handler = configuration.perform
    }
    
    func perform(_ action: BeeperInboxAction, roomID: String) async -> Result<Void, BeeperInboxError> {
        await handler(action, roomID)
    }
}
