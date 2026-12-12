//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

final class InboxTypingServiceMock: InboxTypingServiceProtocol {
    let typing: CurrentValueSubject<Set<String>, Never>
    private(set) var viewports: [UUID: [String]] = [:]
    var typingRoomIDs: CurrentValuePublisher<Set<String>, Never> { typing.asCurrentValuePublisher() }
    
    init(typing: Set<String> = []) {
        self.typing = .init(typing)
    }
    
    func setVisibleRoomIDs(_ roomIDs: [String], for owner: UUID) {
        viewports[owner] = roomIDs.isEmpty ? nil : roomIDs
    }
    
    func stop() {
        viewports.removeAll()
        typing.send([])
    }
}
