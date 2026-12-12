//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct TimelineItemMenu: View {
    @EnvironmentObject private var context: TimelineViewModel.Context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var reactionsFrame = CGRect.zero
    
    let item: EventBasedTimelineItemProtocol
    let actions: TimelineItemMenuActions
    var anchor: CGRect?
    var select: (TimelineMenuSelection) -> Void = { _ in }
    private let feedbackGenerator = UIImpactFeedbackGenerator(style: .heavy)
    
    var body: some View {
        if let anchor {
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let safeArea = CGRect(x: layoutDirection == .rightToLeft ? insets.trailing : insets.leading,
                                      y: insets.top,
                                      width: proxy.size.width - insets.leading - insets.trailing,
                                      height: proxy.size.height - insets.top - insets.bottom)
                let origin = proxy.frame(in: .global).origin
                let localAnchor = anchor.offsetBy(dx: -origin.x, dy: -origin.y)
                if !item.requiresMenuSheet,
                   let layout = TimelineMenuLayout(anchor: localAnchor, safeArea: safeArea, typeSize: dynamicTypeSize) {
                    floatingMenu(in: layout.bounds)
                } else {
                    ElementNavigationStack {
                        sheet
                            .toolbar {
                                Button(L10n.actionDone) { dismiss() }
                            }
                    }
                }
            }
            .accessibilityAction(.escape) { dismiss() }
        } else {
            sheet
        }
    }
    
    private func floatingMenu(in bounds: CGRect) -> some View {
        ZStack {
            Button { dismiss() } label: {
                Color.black.opacity(0.42)
            }
            .buttonStyle(.plain)
            .ignoresSafeArea()
            .accessibilityLabel(L10n.actionDismiss)
            .accessibilityIdentifier("timeline-menu-dismiss")
            .keyboardShortcut(.cancelAction)
            
            VStack(alignment: item.isOutgoing ? .trailing : .leading, spacing: 10) {
                if actions.canShowReactionPicker || !actions.reactions.isEmpty {
                    reactionsSection
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(6)
                        .background(Color.compound.bgCanvasDefault, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                }
                
                liftedMessage
                
                if !actions.actions.isEmpty || !actions.secondaryActions.isEmpty {
                    ScrollView {
                        actionRows
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: min(bounds.width, 292))
                    .frame(maxHeight: CGFloat(actions.actions.count + actions.secondaryActions.count) * 60 + 1)
                    .background(Color.compound.bgCanvasDefault)
                    .clipShape(.rect(cornerRadius: 22))
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
                    .accessibilityIdentifier("timeline-menu-actions")
                }
            }
            .frame(width: bounds.width, height: bounds.height, alignment: item.isOutgoing ? .topTrailing : .topLeading)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.94, anchor: item.isOutgoing ? .topTrailing : .topLeading)
            .opacity(appeared ? 1 : 0)
            .onAppear {
                withAnimation(.easeOut(duration: 0.16).disabledDuringTests()) { appeared = true }
            }
            .environment(\.layoutDirection, layoutDirection)
            .position(x: bounds.midX, y: bounds.midY)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.timelineItemActionMenu)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
    
    private var liftedMessage: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(item.sender.disambiguatedDisplayName ?? item.sender.id)
                    .font(.compound.bodySMSemibold)
                Text(item.localizedSendInfo)
                    .font(.compound.bodyXS)
                    .layoutPriority(1)
            }
            .lineLimit(1)
            Text(verbatim: String(item.menuPreview.prefix(400)))
                .font(.compound.bodyMD)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(item.isOutgoing ? .white : Color.compound.textPrimary)
        .padding(.horizontal, JelementStyle.Conversation.horizontalInset)
        .padding(.vertical, 10)
        .background(item.isOutgoing ? JelementStyle.Conversation.outgoing : JelementStyle.Conversation.incoming,
                    in: RoundedRectangle(cornerRadius: JelementStyle.Conversation.bubbleRadius))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-menu-preview")
    }
    
    private var sheet: some View {
        ScrollView {
            VStack(spacing: 8) {
                messagePreview
                    .padding(.horizontal, 16)
                    .padding(.top, 32.0)
                    .padding(.bottom, 4.0)
                    .frame(idealWidth: 300.0)
                
                Divider()
                    .background(Color.compound.bgSubtlePrimary)
                
                if actions.canShowReactionPicker || !actions.reactions.isEmpty {
                    reactionsSection
                    
                    Divider()
                        .background(Color.compound.bgSubtlePrimary)
                }
                
                actionRows
            }
        }
        .accessibilityIdentifier(A11yIdentifiers.roomScreen.timelineItemActionMenu)
        .presentationSizing(.page)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.compound.bgCanvasDefault)
        .presentationDragIndicator(.visible)
    }
    
    private var actionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            viewsForActions(actions.actions)
            if !actions.actions.isEmpty, !actions.secondaryActions.isEmpty {
                Divider()
            }
            viewsForActions(actions.secondaryActions)
        }
    }
    
    private var messagePreview: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 0.0) {
                LoadableAvatarImage(url: item.sender.avatarURL,
                                    name: item.sender.displayName,
                                    contentID: item.sender.id,
                                    avatarSize: .user(on: .timeline),
                                    mediaProvider: context.mediaProvider)
                    .accessibilityHidden(true)
                
                Spacer(minLength: 8.0)
                
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.sender.displayName ?? item.sender.id)
                        .font(.compound.bodySMSemibold)
                        .foregroundColor(.compound.textPrimary)
                        .textSelection(.enabled)
                    
                    Text(verbatim: item.menuPreview)
                        .font(.compound.bodyMD)
                        .foregroundColor(.compound.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                
                Spacer(minLength: 16.0)
                
                Text(item.timestamp.formattedTime())
                    .font(.compound.bodyXS)
                    .foregroundColor(.compound.textSecondary)
            }
            .accessibilityElement(children: .combine)
            
            if case let .sendingFailed(.verifiedUser(failure)) = item.properties.deliveryStatus {
                Divider()
                    .padding(.horizontal, -16)
                
                VerifiedUserSendFailureView(failure: failure,
                                            members: context.viewState.members,
                                            ownUserID: context.viewState.ownUserID) {
                    select(.sendInfo)
                }
                .padding(.bottom, 8)
            } else if let authenticity = item.properties.encryptionAuthenticity {
                Label(authenticity.message, icon: authenticity.icon, iconSize: .small, relativeTo: .compound.bodySMSemibold)
                    .font(.compound.bodySMSemibold)
                    .foregroundStyle(authenticity.foregroundStyle)
            }
        }
    }
    
    private var reactionsSection: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    ForEach(actions.reactions, id: \.key) {
                        reactionButton(for: $0.key)
                    }
                }
                .padding(.horizontal)
                .frame(minWidth: reactionsFrame.width, maxWidth: .infinity, alignment: .center)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .readFrame($reactionsFrame)
            .overlay {
                if horizontalSizeClass == .compact {
                    LinearGradient(stops: [.init(color: .clear, location: 0.0),
                                           .init(color: .clear, location: 0.9),
                                           .init(color: .compound.bgCanvasDefault, location: 1.0)],
                                   startPoint: .leading,
                                   endPoint: .trailing)
                        .allowsHitTesting(false)
                }
            }
            
            if actions.canShowReactionPicker {
                Button {
                    select(.picker)
                } label: {
                    CompoundIcon(\.reactionAdd, size: .medium, relativeTo: .compound.headingLG)
                        .foregroundColor(.compound.iconSecondary)
                        .padding(10)
                }
                .accessibilityLabel(L10n.actionReact)
                .accessibilityIdentifier("timeline-menu-picker")
            }
        }
    }
    
    private func reactionButton(for emoji: String) -> some View {
        Button {
            feedbackGenerator.impactOccurred()
            select(.reaction(emoji))
        } label: {
            Text(emoji)
                .font(.compound.headingLG)
                .padding(8)
                .frame(minWidth: JelementStyle.minimumHitSize, minHeight: JelementStyle.minimumHitSize)
                .background(Circle()
                    .foregroundColor(reactionBackgroundColor(for: emoji)))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(hasReacted(to: emoji) ? L10n.a11yRemoveReaction(emoji) : L10n.a11yAddReaction(emoji))
    }
    
    private func hasReacted(to emoji: String) -> Bool {
        if let reaction = item.properties.reactions.first(where: { $0.key == emoji }),
           reaction.isHighlighted {
            return true
        }
        return false
    }
    
    private func reactionBackgroundColor(for emoji: String) -> Color {
        hasReacted(to: emoji) ? .compound.bgActionPrimaryRest : .clear
    }
    
    private func viewsForActions(_ actions: [TimelineItemMenuAction]) -> some View {
        ForEach(actions, id: \.self) { action in
            Button(role: action.isDestructive ? .destructive : nil) {
                select(.action(action))
            } label: {
                action.label
            }
            .buttonStyle(.menuSheet)
        }
    }
}

private struct VerifiedUserSendFailureView: View {
    let failure: TimelineItemSendFailure.VerifiedUser
    let action: () -> Void
    
    private let memberDisplayName: String
    private let isYou: Bool
    
    init(failure: TimelineItemSendFailure.VerifiedUser,
         members: [String: RoomMemberState],
         ownUserID: String,
         action: @escaping () -> Void) {
        self.failure = failure
        self.action = action
        
        let userIDs = failure.affectedUserIDs
        memberDisplayName = userIDs.first.map { members[$0]?.displayName ?? $0 } ?? ""
        isYou = ownUserID == userIDs.first
    }
    
    var title: String {
        switch failure {
        case .hasUnsignedDevice:
            isYou ? L10n.screenTimelineItemMenuSendFailureYouUnsignedDevice : L10n.screenTimelineItemMenuSendFailureUnsignedDevice(memberDisplayName)
        case .changedIdentity:
            L10n.screenTimelineItemMenuSendFailureChangedIdentity(memberDisplayName)
        }
    }
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Label(title, icon: \.errorSolid, iconSize: .small, relativeTo: .compound.bodySMSemibold)
                    .font(.compound.bodySMSemibold)
                    .foregroundStyle(.compound.textCriticalPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ListRowAccessory.navigationLink
            }
        }
    }
}

private extension EncryptionAuthenticity {
    var foregroundStyle: SwiftUI.Color {
        switch color {
        case .red: .compound.textCriticalPrimary
        case .gray: .compound.textSecondary
        }
    }
}

// MARK: - Previews

struct TimelineItemMenu_Previews: PreviewProvider, TestablePreview {
    enum ItemType { case incomingText, outgoingMedia, outgoingMediaWithCaption }
    
    static let viewModel = TimelineViewModel.mock
    static let (item, actions) = makeActions()
    static let (backupItem, _) = makeActions(authenticity: .notGuaranteed(color: .gray))
    static let (unsignedItem, _) = makeActions(authenticity: .unsignedDevice(color: .red))
    static let (unencryptedItem, _) = makeActions(authenticity: .sentInClear(color: .red))
    static let (unknownFailureItem, _) = makeActions(deliveryStatus: .sendingFailed(.unknown(reason: nil)))
    static let (identityChangedItem, _) = makeActions(deliveryStatus: .sendingFailed(.verifiedUser(.changedIdentity(users: [
        "@alice:matrix.org"
    ]))))
    static let (unsignedDevicesItem, _) = makeActions(deliveryStatus: .sendingFailed(.verifiedUser(.hasUnsignedDevice(devices: [
        "@alice:matrix.org": ["DEVICE1", "DEVICE2"]
    ]))))
    static let (ownUnsignedDevicesItem, _) = makeActions(deliveryStatus: .sendingFailed(.verifiedUser(.hasUnsignedDevice(devices: [
        RoomMemberProxyMock.mockMe.userID: ["DEVICE1"]
    ]))))
    
    // Media
    
    static let (mediaItem, mediaItemActions) = makeActions(itemType: .outgoingMedia)
    static let (mediaItemWithCaption, mediaItemWithCaptionActions) = makeActions(itemType: .outgoingMediaWithCaption)
    
    static var previews: some View {
        TimelineItemMenu(item: item, actions: actions, anchor: CGRect(x: 18, y: 92, width: 190, height: 52))
            .environmentObject(viewModel.context)
            .previewDisplayName("Lifted message")
        
        TimelineItemMenu(item: mediaItem, actions: mediaItemActions, anchor: CGRect(x: 120, y: 520, width: 220, height: 160))
            .environmentObject(viewModel.context)
            .environment(\.layoutDirection, .rightToLeft)
            .previewDisplayName("Lifted media")
        
        TimelineItemMenu(item: item, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Normal")
        
        TimelineItemMenu(item: item, actions: actions)
            .environmentObject(viewModel.context)
            .environment(\._accessibilityShowButtonShapes, true)
            .previewDisplayName("Button shapes")
        
        TimelineItemMenu(item: backupItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Authenticity")
        
        TimelineItemMenu(item: unsignedItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Unsigned")
        
        TimelineItemMenu(item: unencryptedItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Unencrypted")
        
        TimelineItemMenu(item: unknownFailureItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Unknown failure")
        
        TimelineItemMenu(item: unsignedDevicesItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Unsigned Devices")
        
        TimelineItemMenu(item: ownUnsignedDevicesItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Own Unsigned Devices")
        
        TimelineItemMenu(item: identityChangedItem, actions: actions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Identity Changed")
        
        // Media
        
        TimelineItemMenu(item: mediaItem, actions: mediaItemActions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Media")
        
        TimelineItemMenu(item: mediaItemWithCaption, actions: mediaItemWithCaptionActions)
            .environmentObject(viewModel.context)
            .previewDisplayName("Media with Caption")
    }
    
    static func makeActions(itemType: ItemType = .incomingText,
                            authenticity: EncryptionAuthenticity? = nil,
                            deliveryStatus: TimelineItemDeliveryStatus? = nil) -> (EventBasedTimelineItemProtocol, TimelineItemMenuActions)! {
        guard var item = makeItem(itemType: itemType) else { return nil }
        let provider = TimelineItemMenuActionProvider(timelineItem: item,
                                                      canCurrentUserSendMessage: true,
                                                      canCurrentUserReact: true,
                                                      canCurrentUserRedactSelf: true,
                                                      canCurrentUserRedactOthers: false,
                                                      canCurrentUserPin: true,
                                                      pinnedEventIDs: [],
                                                      isViewSourceEnabled: true,
                                                      areThreadsEnabled: true,
                                                      timelineKind: .live,
                                                      emojiProvider: EmojiProvider(userSettings: .mock()))
        guard let actions = provider.makeActions() else { return nil }
        
        if var textItem = item as? TextRoomTimelineItem {
            if let authenticity {
                textItem.properties.encryptionAuthenticity = authenticity
            }
            
            if let deliveryStatus {
                textItem.properties.deliveryStatus = deliveryStatus
            }
            item = textItem
        }
        
        return (item, actions)
    }
    
    static func makeItem(itemType: ItemType) -> EventBasedTimelineItemProtocol? {
        switch itemType {
        case .incomingText:
            TimelineFixtures.singleMessageChunk.first as? EventBasedTimelineItemProtocol
        case .outgoingMedia:
            TimelineFixtures.mediaChunk[1] as? EventBasedTimelineItemProtocol
        case .outgoingMediaWithCaption:
            TimelineFixtures.mediaChunk[5] as? EventBasedTimelineItemProtocol
        }
    }
}
