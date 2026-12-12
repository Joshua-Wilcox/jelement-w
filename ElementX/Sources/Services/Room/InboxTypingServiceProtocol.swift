//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

protocol InboxTypingServiceProtocol: AnyObject {
    var typingRoomIDs: CurrentValuePublisher<Set<String>, Never> { get }
    
    /// Replaces one Home viewport. Pass an empty array when that viewport disappears.
    func setVisibleRoomIDs(_ roomIDs: [String], for owner: UUID)
    
    /// Permanently ends observation for the session.
    func stop()
}
