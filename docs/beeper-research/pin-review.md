# Inbox and pin grid acceptance

The reference is the current [iPhone gallery and inbox guide](ios-experience.md) together with [iPad and interaction corrections](ios-evidence-review.md). The iPhone composition uses three large circular portraits across, short names, small count or mention details, a floating unread snippet and a plain canvas. This implementation uses original avatar colours, native blue controls, separators under the text and a discoverable row of filters. At accessibility sizes each pin becomes a horizontal row. The regular list puts dates below the name to avoid squeezing longer titles.

| Light | Dark | Accessibility Extra Large | Regular list at Accessibility Extra Large |
| --- | --- | --- | --- |
| ![Light grid](screenshots/pins-light.png) | ![Dark grid](screenshots/pins-dark.png) | ![Stacked pins](screenshots/pins-large.png) | ![Dates below untruncated titles](screenshots/unpinned-large.png) |

All screenshots use synthetic rooms, iPhone 17, iOS 27.0, `jelementSmokeInbox` and `jelementSmokeSession`. Inspected light, dark and Accessibility Extra Large for both. They predate Menu, labels and folder navigation.

* Membership uses Matrix favourites. Drag order stays in account settings. Neither Beeper drag order nor the exact ordering of new pins has been verified across clients.
* Keep visibility subscriptions independent of the pagination range. An empty viewport clears subscriptions. Extra pins are a separate projection over the complete index. The regression test uses 5,000 rooms and checks publication counts, not frame time.
* 238 Swift tests passed across 17 suites, followed by five passing UI flows in JelementFeatureSmokeTests. These covered pin movement via the menu, filtering, Low Priority and back, global search, contact override and session navigation.
* Check manual drag, VoiceOver, iPad widths and a live account with favourite updates from two devices. Simulator CLI runs used the pilot recipe. The 27.0 runtime does not replace 27.2 golden comparisons.
