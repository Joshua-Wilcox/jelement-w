//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// Projects one window's visible typing indicators without publishing new room lists.
@Observable
final class InboxTypingViewport {
    private let owner = UUID()
    @ObservationIgnored private var service: InboxTypingServiceProtocol?
    @ObservationIgnored private var updates: AnyCancellable?
    @ObservationIgnored private var visibleIDs = Set<String>()
    @ObservationIgnored var sceneActive = false {
        didSet { refresh() }
    }
    
    private var enabled: Bool { isVisible && sceneActive && isAllowed }
    @ObservationIgnored var isVisible = false {
        didSet { refresh() }
    }
    
    @ObservationIgnored var isAllowed = false {
        didSet { refresh() }
    }
    
    private(set) var typingIDs = Set<String>()
    
    isolated deinit {
        service?.setVisibleRoomIDs([], for: owner)
    }
    
    func connect(_ service: InboxTypingServiceProtocol) {
        self.service = service
        updates = service.typingRoomIDs.sink { [weak self] in self?.receive($0) }
    }
    
    func updateVisibleIDs(_ ids: Set<String>) {
        guard ids != visibleIDs else { return }
        visibleIDs = ids
        refresh()
    }
    
    func showsIndicator(for room: HomeScreenRoom) -> Bool {
        room.isSelectable && room.lastMessageState == nil && room.draft == nil && typingIDs.contains(room.id)
    }
    
    private func refresh() {
        guard let service else { return }
        service.setVisibleRoomIDs(enabled ? visibleIDs.sorted() : [], for: owner)
        receive(service.typingRoomIDs.value)
    }
    
    private func receive(_ ids: Set<String>) {
        let current = enabled ? visibleIDs.intersection(ids) : []
        if current != typingIDs { typingIDs = current }
    }
}
