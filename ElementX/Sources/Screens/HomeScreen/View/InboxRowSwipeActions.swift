//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct InboxRowAction {
    let title: String
    let icon: KeyPath<CompoundIcons, Image>
    let tint: Color
    let perform: () -> Void
}

struct InboxRowSwipeActions: ViewModifier {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var openRoomID: String?
    
    let roomID: String
    let leading: InboxRowAction?
    let trailing: InboxRowAction?
    let allowsFullSwipe: Bool
    let isEnabled: Bool
    
    @State private var offset: CGFloat = 0
    @State private var gestureOrigin: CGFloat?
    @State private var rowWidth: CGFloat = 0
    private let actionWidth: CGFloat = 80
    
    private struct Presentation: Hashable {
        let leading: String?
        let trailing: String?
        let allowsFullSwipe: Bool
        let isEnabled: Bool
    }
    
    private var presentation: Presentation {
        Presentation(leading: leading?.title, trailing: trailing?.title, allowsFullSwipe: allowsFullSwipe, isEnabled: isEnabled)
    }
    
    private var direction: CGFloat { layoutDirection == .leftToRight ? 1 : -1 }
    
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: allowsFullSwipe && isEnabled) {
                    actionButton(leading)
                } onPresentationChanged: { isPresented in
                    updatePresentation(isPresented)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: allowsFullSwipe && isEnabled) {
                    actionButton(trailing)
                } onPresentationChanged: { isPresented in
                    updatePresentation(isPresented)
                }
                // Dismiss a revealed action if a sync changes its meaning before the user releases.
                .id(presentation)
        } else {
            fallback(content)
        }
    }
    
    @ViewBuilder
    private func actionButton(_ action: InboxRowAction?) -> some View {
        if let action, isEnabled {
            Button(action: action.perform) {
                Label(action.title, icon: action.icon)
            }
            .tint(action.tint)
        }
    }
    
    private func fallback(_ content: Content) -> some View {
        content
            .overlay {
                if offset != 0 {
                    Color.clear.contentShape(Rectangle()).onTapGesture { close() }
                }
            }
            // Opposite logical insets move the row without changing its proposed width in either layout direction.
            .padding(.leading, offset)
            .padding(.trailing, -offset)
            .overlay(alignment: offset > 0 ? .leading : .trailing) {
                if offset != 0, let action = offset > 0 ? leading : trailing {
                    Button {
                        close()
                        action.perform()
                    } label: {
                        Label(action.title, icon: action.icon)
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.white)
                            .frame(width: max(44, abs(offset)))
                            .frame(minHeight: 44, maxHeight: .infinity)
                            .background(action.tint)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled || gestureOrigin != nil)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            .gesture(InboxRowPanGesture(leading: isEnabled && (leading != nil || offset < 0),
                                        trailing: isEnabled && (trailing != nil || offset > 0),
                                        rightToLeft: layoutDirection == .rightToLeft,
                                        handle: handle))
            .onChange(of: openRoomID) {
                if openRoomID != roomID, offset != 0 || gestureOrigin != nil { close() }
            }
            .onChange(of: presentation) {
                if openRoomID == roomID { close() }
            }
            .onDisappear {
                if openRoomID == roomID { close() }
            }
    }
    
    private func handle(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            openRoomID = roomID
            gestureOrigin = offset
        case .changed, .ended:
            guard let gestureOrigin, isEnabled, openRoomID == roomID else { return }
            let limit = allowsFullSwipe ? max(actionWidth, rowWidth * 0.8) : actionWidth
            offset = InboxSwipeDecision.dragOffset(origin: gestureOrigin,
                                                   translation: gesture.translation(in: nil).x * direction,
                                                   limit: limit,
                                                   leading: leading != nil,
                                                   trailing: trailing != nil)
            if gesture.state == .ended {
                finish(velocity: gesture.velocity(in: nil).x * direction)
            }
        case .cancelled, .failed:
            close()
        default:
            break
        }
    }
    
    private func finish(velocity: CGFloat) {
        switch InboxSwipeDecision.resolve(offset: offset, velocity: velocity, rowWidth: rowWidth, allowsFullSwipe: allowsFullSwipe) {
        case .close:
            close()
        case .reveal(let edge):
            gestureOrigin = nil
            withAnimation(reduceMotion ? nil : .snappy) {
                offset = edge == .leading ? actionWidth : -actionWidth
            }
        case .perform(let edge):
            let action = edge == .leading ? leading : trailing
            close()
            action?.perform()
        }
    }
    
    private func close() {
        gestureOrigin = nil
        withAnimation(reduceMotion ? nil : .snappy) { offset = 0 }
        updatePresentation(false)
    }
    
    private func updatePresentation(_ isPresented: Bool) {
        if isPresented {
            openRoomID = roomID
        } else if openRoomID == roomID {
            openRoomID = nil
        }
    }
}

private struct InboxRowPanGesture: UIGestureRecognizerRepresentable {
    let leading: Bool
    let trailing: Bool
    let rightToLeft: Bool
    let handle: (UIPanGestureRecognizer) -> Void
    
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }
    
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        updateUIGestureRecognizer(recognizer, context: context)
        return recognizer
    }
    
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = leading || trailing
        context.coordinator.leading = leading
        context.coordinator.trailing = trailing
        context.coordinator.rightToLeft = rightToLeft
    }
    
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        handle(recognizer)
    }
    
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var leading = false
        var trailing = false
        var rightToLeft = false
        
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            return InboxSwipeDecision.canBegin(velocity: pan.velocity(in: nil), rightToLeft: rightToLeft, leading: leading, trailing: trailing)
        }
    }
}

extension View {
    @ViewBuilder
    func inboxSwipeContainer() -> some View {
        if #available(iOS 27.0, *) {
            swipeActionsContainer()
        } else {
            self
        }
    }
}
