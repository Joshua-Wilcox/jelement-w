//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct PinnedItemsBannerView: View {
    let state: PinnedEventsBannerState
    
    let onMainButtonTap: () -> Void
    let onViewAllButtonTap: () -> Void
    
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    var body: some View {
        HStack(spacing: 0) {
            mainButton
            viewAllButton
        }
        .buttonStyle(.plain)
        .disabled(state.isLoading)
        .padding(.vertical, 4)
        .background(Color.compound.bgCanvasDefault)
    }
    
    private var mainButton: some View {
        Button(action: onMainButtonTap) {
            HStack(spacing: 8) {
                if state.count > 1, !dynamicTypeSize.isAccessibilitySize {
                    PinnedItemsIndicatorView(pinIndex: state.selectedPinnedIndex, pinsCount: state.count)
                }
                CompoundIcon(\.pinSolid, size: .small, relativeTo: .compound.bodyMD)
                    .foregroundStyle(Color.compound.iconSecondaryAlpha)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                content
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(state.displayedMessage))
        .accessibilityValue(state.count > 1 ? String(state.bannerIndicatorDescription.characters) : L10n.commonPinned)
    }
    
    private var viewAllButton: some View {
        Button(action: onViewAllButtonTap) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    CompoundIcon(\.listBulleted)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                } else {
                    Text(L10n.screenRoomPinnedBannerViewAllButtonTitle)
                        .font(.compound.bodyMDSemibold)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.compound.textActionAccent)
            .opacity(state.isLoading ? 0 : 1)
            .overlay {
                if state.isLoading {
                    ProgressView()
                }
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .layoutPriority(1)
        .accessibilityLabel(L10n.screenRoomPinnedBannerViewAllButtonTitle)
        .accessibilityValue(L10n.commonPinned)
        .accessibilityShowsLargeContentViewer {
            Text(L10n.screenRoomPinnedBannerViewAllButtonTitle)
        }
    }
    
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.count > 1 {
                Text(state.bannerIndicatorDescription)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textActionAccent)
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            Text(state.displayedMessage)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        }
    }
}

struct PinnedItemsBannerView_Previews: PreviewProvider, TestablePreview {
    static var attributedContent: AttributedString {
        var boldPart = AttributedString("Image:")
        boldPart.bold()
        var finalString = boldPart + " content.png"
        // This should be ignored when presented
        finalString.font = .headline
        return finalString
    }
    
    static var previews: some View {
        VStack(spacing: 20) {
            PinnedItemsBannerView(state: .loaded(state: .init(pinnedEventContents: ["1": "Content",
                                                                                    "2": "2",
                                                                                    "3": "3"],
                selectedPinnedEventID: "1")),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
            PinnedItemsBannerView(state: .loaded(state: .init(pinnedEventContents: ["1": "Very very very very long content here",
                                                                                    "2": "2"],
                selectedPinnedEventID: "1")),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
            PinnedItemsBannerView(state: .loaded(state: .init(pinnedEventContents: ["1": attributedContent],
                                                              selectedPinnedEventID: "1")),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
            PinnedItemsBannerView(state: .loading(numbersOfEvents: 5),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
        }
        .padding()
        .background(.gray)
        .previewLayout(.sizeThatFits)
        
        VStack(spacing: 12) {
            PinnedItemsBannerView(state: .loaded(state: .init(pinnedEventContents: ["1": "Can we meet by the station?"],
                                                              selectedPinnedEventID: "1")),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
            PinnedItemsBannerView(state: .loaded(state: .init(pinnedEventContents: ["1": attributedContent, "2": "Can we meet by the station?"],
                                                              selectedPinnedEventID: "2")),
                                  onMainButtonTap: { },
                                  onViewAllButtonTap: { })
        }
        .frame(width: 320)
        .dynamicTypeSize(.accessibility3)
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Narrow accessibility sizes")
    }
}
