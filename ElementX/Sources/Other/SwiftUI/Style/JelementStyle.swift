//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

enum JelementStyle {
    static let minimumHitSize: CGFloat = 44
    static let accent = adaptiveColor(light: 0x2456BE, dark: 0x9AB8FF)
    
    static let accentFill = adaptiveColor(light: 0x2456BE, dark: 0x305EBF)
    
    static func applyAccentColours() {
        let selected = accent.opacity(0.15)
        let subtle = adaptiveColor(light: 0xEBF1FE, dark: 0x192946)
        let badge = adaptiveColor(light: 0xDBE7FF, dark: 0x26395E)
        let pressed = adaptiveColor(light: 0x193D92, dark: 0x264E9F)
        let border = adaptiveColor(light: 0x607FBE, dark: 0x779AE6)
        
        Color.compound.override(\.textActionAccent, with: accent)
        Color.compound.override(\.textBadgeAccent, with: accent)
        Color.compound.override(\.iconAccentPrimary, with: accent)
        Color.compound.override(\.iconAccentTertiary, with: accent)
        Color.compound.override(\.borderAccentPrimary, with: accent)
        Color.compound.override(\.borderAccentSubtle, with: border)
        Color.compound.override(\.bgAccentRest, with: accentFill)
        Color.compound.override(\.bgAccentHovered, with: pressed)
        Color.compound.override(\.bgAccentPressed, with: pressed)
        Color.compound.override(\.bgAccentSelected, with: selected)
        Color.compound.override(\.bgAccentSubtle, with: subtle)
        Color.compound.override(\.bgBadgeAccent, with: badge)
        
        UIColor.compound.override(\.textActionAccent, with: UIColor(accent))
        UIColor.compound.override(\.textBadgeAccent, with: UIColor(accent))
        UIColor.compound.override(\.iconAccentPrimary, with: UIColor(accent))
        UIColor.compound.override(\.iconAccentTertiary, with: UIColor(accent))
        UIColor.compound.override(\.borderAccentPrimary, with: UIColor(accent))
        UIColor.compound.override(\.borderAccentSubtle, with: UIColor(border))
        UIColor.compound.override(\.bgAccentRest, with: UIColor(accentFill))
        UIColor.compound.override(\.bgAccentHovered, with: UIColor(pressed))
        UIColor.compound.override(\.bgAccentPressed, with: UIColor(pressed))
        UIColor.compound.override(\.bgAccentSelected, with: UIColor(selected))
        UIColor.compound.override(\.bgAccentSubtle, with: UIColor(subtle))
        UIColor.compound.override(\.bgBadgeAccent, with: UIColor(badge))
    }
    
    enum Inbox {
        static let filterSurface = adaptiveColor(light: 0xF1F2F6, dark: 0x292B31)
        static let composeIcon = Image(systemName: "square.and.pencil")
        static let rowGutter: CGFloat = 12
        static let rowPadding: CGFloat = 9
        static let pinnedAvatar: CGFloat = 80
        
        private static let badgePalette = [0x2759C7, 0x872CA6, 0x08675E, 0xAE325A, 0x8A481C, 0x4A4CAC] as [UInt32]
        
        static func badgeFill(for id: String) -> Color {
            let index = id.utf8.reduce(0) { (31 * $0 + Int($1)) % badgePalette.count }
            return Color(uiColor: color(badgePalette[index]))
        }
    }
    
    enum Conversation {
        static let videoCanvas = adaptiveColor(light: 0x405170, dark: 0x182337)
        static let videoControl = Color.black.opacity(0.67)
        static let secondaryText = adaptiveColor(light: 0x4C596B, dark: 0xB4BFCE)
        static let waveform = adaptiveColor(light: 0x7B8596, dark: 0x7A8391)
        static let playedWaveform = adaptiveColor(light: 0x073377, dark: 0xE1F0FF)
        static let bubbleRadius: CGFloat = 18
        static let joinedBubbleRadius: CGFloat = 6
        static let horizontalInset: CGFloat = 12
        static let verticalInset: CGFloat = 7
        static let rowInset: CGFloat = 12
        static let groupGap: CGFloat = 6
        static let senderAvatarSize: CGFloat = 26
        static let reactionSpacing: CGFloat = 3
        
        static let outgoing = adaptiveColor(light: 0x2456BE, dark: 0x2D58B2)
        static let outgoingSurface = adaptiveColor(light: 0xE6EEFE, dark: 0x253550)
        static let incoming = adaptiveColor(light: 0xEEF1F5, dark: 0x272C35)
        static let onOutgoing = UIColor.white
        static let onOutgoingDetail = Color(uiColor: color(0xEDF2FF))
        
        static let reaction = adaptiveColor(light: 0xF3F5F8, dark: 0x303641)
        static let selectedReaction = adaptiveColor(light: 0xDCE8FF, dark: 0x2A3D60)
    }
    
    // SwiftUI can resolve a dynamic colour on a background render queue.
    private nonisolated static func adaptiveColor(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            color(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
    
    private nonisolated static func color(_ rgb: UInt32) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1)
    }
}
