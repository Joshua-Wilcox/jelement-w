//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct TimelineMenuPresentation: ViewModifier {
    @ObservedObject var context: TimelineViewModel.Context
    @State private var pendingAction: TimelineViewAction?
    
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: presented(floating: false), onDismiss: finish) {
                menu
            }
            .fullScreenCover(isPresented: presented(floating: true), onDismiss: finish) {
                menu.presentationBackground(.clear)
            }
            .transaction(value: context.actionMenuInfo?.anchor != nil) { transaction in
                transaction.disablesAnimations = true
            }
    }
    
    private var menu: some View {
        TimelineMenuContent(context: context) { selection, target in
            pendingAction = .performMenuSelection(selection, target: target)
        }
    }
    
    private func presented(floating: Bool) -> Binding<Bool> {
        Binding {
            guard let info = context.actionMenuInfo else { return false }
            return (info.anchor != nil) == floating
        } set: { presented in
            if !presented { context.actionMenuInfo = nil }
        }
    }
    
    private func finish() {
        guard let pendingAction else { return }
        self.pendingAction = nil
        context.send(viewAction: pendingAction)
    }
}

private struct TimelineMenuContent: View {
    @ObservedObject var context: TimelineViewModel.Context
    let select: (TimelineMenuSelection, TimelineMenuTarget) -> Void
    
    var body: some View {
        if let info = context.actionMenuInfo, let actions = context.viewState.menuActions(for: info.item) {
            TimelineItemMenu(item: info.item, actions: actions, anchor: info.anchor) { selection in
                select(selection, TimelineMenuTarget(info.item))
                context.actionMenuInfo = nil
            }
            .environmentObject(context)
        } else {
            Color.clear.onAppear { context.actionMenuInfo = nil }
        }
    }
}

struct TimelineMenuLayout {
    let bounds: CGRect
    
    init?(anchor: CGRect, safeArea: CGRect, typeSize: DynamicTypeSize) {
        let available = safeArea.insetBy(dx: 12, dy: 12)
        guard typeSize <= .xLarge, available.width >= 296, available.height >= 410,
              safeArea.height > safeArea.width, !anchor.isEmpty, anchor.intersects(safeArea) else { return nil }
        let width = min(available.width, 354)
        let height = min(available.height, 494)
        let x = min(max(anchor.midX - width / 2, available.minX), available.maxX - width)
        let y = min(max(anchor.midY - 108, available.minY), available.maxY - height)
        bounds = CGRect(x: x, y: y, width: width, height: height)
    }
}
