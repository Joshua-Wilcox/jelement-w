//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

extension View {
    /// Wraps timeline content in a bubble that follows its position in the sender's group.
    /// - Parameters:
    ///   - isOutgoing: Whether the bubble aligns to the trailing edge.
    ///   - insets: Padding inside the bubble.
    ///   - color: The fill colour, if any.
    ///   - borderColor: An optional colour for a border around the bubble.
    func bubbleBackground(isOutgoing: Bool = true,
                          insets: EdgeInsets = .init(top: 8, leading: 12, bottom: 8, trailing: 12),
                          color: @autoclosure @MainActor () -> Color? = .compound.bgSubtleSecondary,
                          borderColor: @autoclosure @MainActor () -> Color? = nil) -> some View {
        modifier(TimelineItemBubbleBackgroundModifier(isOutgoing: isOutgoing,
                                                      insets: insets,
                                                      color: color(),
                                                      borderColor: borderColor()))
    }
}

private struct TimelineItemBubbleBackgroundModifier: ViewModifier {
    @Environment(\.timelineGroupStyle) private var timelineGroupStyle
    
    let isOutgoing: Bool
    let insets: EdgeInsets
    var color: Color?
    var borderColor: Color?
    
    private var shape: UnevenRoundedRectangle {
        let radius = JelementStyle.Conversation.bubbleRadius
        let joined = JelementStyle.Conversation.joinedBubbleRadius
        let top = timelineGroupStyle == .middle || timelineGroupStyle == .last ? joined : radius
        let bottom = timelineGroupStyle == .first || timelineGroupStyle == .middle ? joined : radius
        
        return UnevenRoundedRectangle(topLeadingRadius: isOutgoing ? radius : top,
                                      bottomLeadingRadius: isOutgoing ? radius : bottom,
                                      bottomTrailingRadius: isOutgoing ? bottom : radius,
                                      topTrailingRadius: isOutgoing ? top : radius)
    }
    
    func body(content: Content) -> some View {
        let shape = shape
        content
            .padding(insets)
            .background(color)
            .clipShape(shape)
            .overlay {
                if let borderColor {
                    shape.strokeBorder(borderColor)
                        .allowsHitTesting(false)
                }
            }
    }
}
