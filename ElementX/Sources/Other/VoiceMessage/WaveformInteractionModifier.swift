//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

extension View {
    func waveformInteraction(isDragging: GestureState<Bool>, progress: Double, showCursor: Bool, onSeek: @escaping (Double) -> Void) -> some View {
        modifier(WaveformInteractionModifier(isDragging: isDragging, progress: progress, showCursor: showCursor, onSeek: onSeek))
    }
}

/// Positions a scrubbing target entirely inside the waveform, even at the start or end.
struct WaveformCursorTarget {
    let width: CGFloat
    let markerX: CGFloat
    
    init(trackWidth: CGFloat, progress: Double) {
        let length = max(trackWidth, 0)
        width = min(50, length)
        let position = min(max(progress, 0), 1) * length
        let start = min(max(position - width / 2, 0), length - width)
        markerX = position - start
    }
}

private struct WaveformInteractionModifier: ViewModifier {
    let isDragging: GestureState<Bool>
    let progress: Double
    let showCursor: Bool
    let onSeek: (Double) -> Void
    
    @ScaledMetric private var cursorVisibleWidth = 2.0
    @ScaledMetric private var cursorVisibleHeight = 24.0
    
    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let progress = min(max(progress, 0), 1)
            let target = WaveformCursorTarget(trackWidth: geometry.size.width, progress: progress)
            
            content
                .progressCursor(progress: progress) {
                    WaveformCursorView(color: JelementStyle.Conversation.playedWaveform)
                        .frame(width: cursorVisibleWidth, height: cursorVisibleHeight)
                        .opacity(showCursor ? 1 : 0)
                        .offset(x: target.markerX - target.width / 2)
                        .frame(width: target.width, height: 50)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(coordinateSpace: .named(Self.namespaceName))
                            .updating(isDragging) { dragGesture, isDragging, _ in
                                guard geometry.size.width > 0 else { return }
                                isDragging = true
                                let progress = dragGesture.location.x / geometry.size.width
                                onSeek(max(0, min(progress, 1.0)))
                            })
                        .offset(x: -target.markerX)
                        .allowsHitTesting(target.width > 0)
                }
                .gesture(SpatialTapGesture()
                    .onEnded { tapGesture in
                        guard geometry.size.width > 0 else { return }
                        let progress = tapGesture.location.x / geometry.size.width
                        onSeek(max(0, min(progress, 1.0)))
                    })
        }
        .environment(\.layoutDirection, .leftToRight)
        .coordinateSpace(name: Self.namespaceName)
        .animation(nil, value: progress)
    }
    
    private static let namespaceName = "voice-message-waveform"
}
