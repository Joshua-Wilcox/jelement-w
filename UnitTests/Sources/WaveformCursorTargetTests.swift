//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct WaveformCursorTargetTests {
    @Test("Scrubbing stays within the track and clear of nearby buttons",
          arguments: [CGFloat(0), 18, 50, 225], [0.0, 0.05, 0.5, 0.95, 1.0])
    func bounds(trackWidth: CGFloat, progress: Double) {
        let target = WaveformCursorTarget(trackWidth: trackWidth, progress: progress)
        let start = trackWidth * progress - target.markerX
        #expect(start >= 0)
        #expect(start + target.width <= trackWidth)
        #expect(target.width == min(50, trackWidth))
        #expect((0...target.width).contains(target.markerX))
    }
}
