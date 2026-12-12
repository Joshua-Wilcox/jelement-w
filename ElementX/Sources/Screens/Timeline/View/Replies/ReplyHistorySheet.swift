//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct LinkedReplyView: View {
    @ObservedObject var context: TimelineViewModel.Context
    let placement: TimelineReplyViewPlacement
    let details: TimelineItemReplyDetails
    var maxWidth: CGFloat?
    var fromThreadedMessage = false
    
    var body: some View {
        HStack(spacing: 4) {
            if context.viewState.timelineKind != .pinned, !context.viewState.messageSelection.isActive {
                Button {
                    context.send(viewAction: .focusOnEventID(details.eventID))
                } label: {
                    quote
                        .frame(minHeight: JelementStyle.minimumHitSize)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(UntranslatedL10n.a11yJumpToOriginalMessageIos)
                
                if context.viewState.replyHistoryIndex.canExpand(details.eventID, fromThreadedMessage: fromThreadedMessage) {
                    Button {
                        context.send(viewAction: .showReplyHistory(details.eventID))
                    } label: {
                        let size = JelementStyle.minimumHitSize
                        VStack(spacing: 0) {
                            CompoundIcon(\.history, size: .xSmall, relativeTo: .compound.bodySM)
                            if let count = context.viewState.replyHistoryIndex.loadedCount(from: details.eventID) {
                                Text(count, format: .number)
                                    .font(.compound.bodyXSSemibold)
                                    .monospacedDigit()
                            }
                        }
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundStyle(JelementStyle.accent)
                        .frame(width: size, height: size)
                        .background(Color.compound.bgCanvasDefault, in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)
                    .accessibilityLabel(UntranslatedL10n.screenTimelineReplyHistoryIos)
                    .accessibilityShowsLargeContentViewer {
                        Label(UntranslatedL10n.screenTimelineReplyHistoryIos, icon: \.history)
                    }
                    .accessibilityHidden(placement == .timeline)
                }
            } else {
                quote
            }
        }
    }
    
    private var quote: some View {
        TimelineReplyView(placement: placement,
                          timelineItemReplyDetails: context.viewState.replyHistoryIndex.currentQuote(details),
                          maxWidth: maxWidth)
    }
}

struct ReplyHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var context: TimelineViewModel.Context
    let history: ReplyHistory
    
    var body: some View {
        let chain = history.chain(in: context.viewState.replyHistoryIndex)
        ElementNavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(chain.entries) { entry in
                        row(entry)
                    }
                    if chain.lookup != nil {
                        ProgressView().frame(maxWidth: .infinity)
                            .accessibilityLabel(UntranslatedL10n.screenTimelineReplyHistoryIos)
                    } else if let page = chain.nextPage {
                        Button(L10n.actionLoadMore) { history.loadMore(page) }
                            .buttonStyle(.compound(.secondary))
                            .accessibilityIdentifier("replyHistory.loadMore")
                    } else if chain.unavailable || chain.truncated {
                        Text(chain.truncated ? UntranslatedL10n.screenTimelineReplyHistoryLimitIos : UntranslatedL10n.screenTimelineReplyHistoryUnavailableIos)
                            .font(.compound.bodySM)
                            .foregroundStyle(Color.compound.textSecondary)
                            .padding(.vertical)
                    }
                }
                .padding()
            }
            .background(Color.compound.bgCanvasDefault)
            .navigationTitle(UntranslatedL10n.screenTimelineReplyHistoryIos)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.actionDone) { dismiss() }
                }
            }
        }
        .task(id: chain.lookup) {
            if let lookup = chain.lookup {
                await history.load(lookup)
            }
        }
    }
    
    private func row(_ entry: ReplyHistory.Entry) -> some View {
        Button {
            context.send(viewAction: .focusOnEventID(entry.id))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                CompoundIcon(\.reply, size: .small, relativeTo: .compound.bodyMD)
                    .foregroundStyle(JelementStyle.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let sender = entry.sender {
                        Text(sender)
                            .font(.compound.bodySMSemibold)
                            .foregroundStyle(JelementStyle.accent)
                    }
                    Text(context.viewState.buildMessagePreview(formattedBody: entry.formattedBody, plainBody: entry.body))
                        .font(.compound.bodyMD)
                        .foregroundStyle(Color.compound.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 4)
                    if entry.isMetadataOnly {
                        Text(UntranslatedL10n.screenTimelineReplyHistoryPreviewIos)
                            .font(.compound.bodySM)
                            .foregroundStyle(Color.compound.textSecondary)
                    }
                    if entry.edited {
                        Text(L10n.commonEditedSuffix)
                            .font(.compound.bodyXS)
                            .foregroundStyle(Color.compound.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CompoundIcon(\.chevronRight, size: .small, relativeTo: .compound.bodyMD)
                    .foregroundStyle(Color.compound.iconSecondary)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(UntranslatedL10n.a11yJumpToOriginalMessageIos)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 32) }
    }
}

struct ReplyHistorySheet_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        ReplyHistorySheet(context: model.context, history: history)
            .previewDisplayName("Linked replies")
        
        ReplyHistorySheet(context: model.context, history: history)
            .environment(\.dynamicTypeSize, .accessibility3)
            .environment(\.colorScheme, .dark)
            .previewDisplayName("Linked replies at accessibility size")
        
        MessageComposerReplyHeader(replyDetails: .loaded(sender: last.sender, eventID: "$order", eventContent: .message(.text(last.content)))) { }
            .padding()
            .environmentObject(model.context)
            .environment(\.timelineContext, model.context)
            .previewDisplayName("Replying to a reply")
        
        ReplyHistorySheet(context: pagedModel.context, history: ReplyHistory(startID: "$order", room: pagedRoom))
            .previewDisplayName("Earlier replies outside the timeline")
        
        ReplyHistorySheet(context: removedModel.context, history: history)
            .previewDisplayName("Removed ancestor")
    }
    
    private static let messages = ReplyHistorySmokeFixture.messages
    private static let last = messages[4]
    private static let history = ReplyHistory(startID: "$order", room: JoinedRoomProxyMock(.init()))
    private static let model = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: messages)))
    private static let pagedRoom = JoinedRoomProxyMock(.init())
    private static let pagedModel = TimelineViewModel.mock(timelineController: .init(.init(timelineItems: ReplyHistorySmokeFixture.pagedMessages(in: pagedRoom))),
                                                           roomProxy: pagedRoom)
    private static let removedModel: TimelineViewModel = {
        let third = messages[2]
        let removed = RedactedRoomTimelineItem(id: third.id, body: L10n.commonMessageRemoved, timestamp: .mock,
                                               isOutgoing: false, isEditable: false, canBeRepliedTo: false, sender: third.sender)
        return .mock(timelineController: .init(.init(timelineItems: [removed, messages[3], last])))
    }()
}
