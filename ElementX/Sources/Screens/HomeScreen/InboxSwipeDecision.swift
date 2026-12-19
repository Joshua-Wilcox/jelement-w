//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum InboxSwipeEdge: Equatable {
    case leading, trailing
}

nonisolated enum InboxSwipeDecision: Equatable {
    case close
    case reveal(InboxSwipeEdge)
    case perform(InboxSwipeEdge)
    
    static func canBegin(velocity: CGPoint, rightToLeft: Bool, leading: Bool, trailing: Bool) -> Bool {
        guard abs(velocity.x) > abs(velocity.y) * 1.25 else { return false }
        return (velocity.x > 0) != rightToLeft ? leading : trailing
    }
    
    static func dragOffset(origin: CGFloat, translation: CGFloat, limit: CGFloat, leading: Bool, trailing: Bool) -> CGFloat {
        // Closing a revealed button must not arm the opposite action.
        let minimum = trailing && origin <= 0 ? -limit : 0
        let maximum = leading && origin >= 0 ? limit : 0
        return min(maximum, max(minimum, origin + translation))
    }
    
    static func resolve(offset: CGFloat, velocity: CGFloat, rowWidth: CGFloat, allowsFullSwipe: Bool) -> Self {
        let distance = abs(offset)
        let outwardVelocity = offset > 0 ? velocity : -velocity
        guard distance > 0, outwardVelocity > -300, distance + outwardVelocity * 0.12 >= 44 else { return .close }
        
        let edge: InboxSwipeEdge = offset > 0 ? .leading : .trailing
        // Only actual travel can commit an action. A flick can reveal the button.
        if allowsFullSwipe, rowWidth > 0, distance >= max(160, rowWidth * 0.55) {
            return .perform(edge)
        }
        return .reveal(edge)
    }
}
