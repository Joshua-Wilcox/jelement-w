//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct InboxSwipeDecisionTests {
    @Test("Vertical and diagonal movement leave the row gesture inactive", arguments: [0, 100, -125])
    func scrolling(horizontal: Int) {
        let velocity = CGPoint(x: CGFloat(horizontal), y: 100)
        #expect(!InboxSwipeDecision.canBegin(velocity: velocity, rightToLeft: false, leading: true, trailing: true))
    }
    
    @Test("A rightward drag requires the leading edge in LTR and the trailing edge in RTL")
    func rightwardDrag() {
        let velocity = CGPoint(x: 140, y: -100)
        #expect(InboxSwipeDecision.canBegin(velocity: velocity, rightToLeft: false, leading: true, trailing: false))
        #expect(!InboxSwipeDecision.canBegin(velocity: velocity, rightToLeft: true, leading: true, trailing: false))
        #expect(InboxSwipeDecision.canBegin(velocity: velocity, rightToLeft: true, leading: false, trailing: true))
    }
    
    @Test("A leftward drag cannot open an unavailable trailing action")
    func unavailableEdge() {
        #expect(!InboxSwipeDecision.canBegin(velocity: CGPoint(x: -500, y: 0), rightToLeft: false, leading: true, trailing: false))
    }
    
    @Test("Dragging an open button shut cannot trigger the opposite edge", arguments: [-1, 1])
    func closingDrag(sign: Int) {
        let origin = CGFloat(80 * sign)
        let translation = CGFloat(-320 * sign)
        #expect(InboxSwipeDecision.dragOffset(origin: origin, translation: translation, limit: 300, leading: true, trailing: true) == 0)
    }
    
    @Test("A fresh drag respects disabled edges and the reveal limit")
    func dragLimits() {
        #expect(InboxSwipeDecision.dragOffset(origin: 0, translation: 200, limit: 80, leading: false, trailing: true) == 0)
        #expect(InboxSwipeDecision.dragOffset(origin: 0, translation: -200, limit: 80, leading: false, trailing: true) == -80)
    }
    
    @Test("A slow drag must expose at least 44 points to leave a button open")
    func shortDrag() {
        #expect(InboxSwipeDecision.resolve(offset: 43, velocity: 0, rowWidth: 400, allowsFullSwipe: true) == .close)
        #expect(InboxSwipeDecision.resolve(offset: -44, velocity: 0, rowWidth: 400, allowsFullSwipe: true) == .reveal(.trailing))
    }
    
    @Test("A short fast flick can reveal but cannot trigger the action")
    func flick() {
        #expect(InboxSwipeDecision.resolve(offset: 20, velocity: 2500, rowWidth: 400, allowsFullSwipe: true) == .reveal(.leading))
    }
    
    @Test("A reversal closes the row even when the full swipe distance was reached")
    func reversal() {
        #expect(InboxSwipeDecision.resolve(offset: -240, velocity: 450, rowWidth: 400, allowsFullSwipe: true) == .close)
    }
    
    @Test("Full swipes commit only the selected edge when enabled", arguments: [1, -1])
    func fullSwipe(sign: Int) {
        let edge: InboxSwipeEdge = sign > 0 ? .leading : .trailing
        let offset = CGFloat(sign * 240)
        #expect(InboxSwipeDecision.resolve(offset: offset, velocity: 0, rowWidth: 400, allowsFullSwipe: false) == .reveal(edge))
        #expect(InboxSwipeDecision.resolve(offset: offset, velocity: 0, rowWidth: 400, allowsFullSwipe: true) == .perform(edge))
    }
    
    @Test("An unmeasured or wide row cannot commit at a phone-sized distance", arguments: [0, 800])
    func rowWidth(width: Int) {
        #expect(InboxSwipeDecision.resolve(offset: 240, velocity: 0, rowWidth: CGFloat(width), allowsFullSwipe: true) == .reveal(.leading))
    }
}
