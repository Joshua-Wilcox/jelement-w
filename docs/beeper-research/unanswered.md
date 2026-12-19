# Unanswered DMs

[Beeper iOS 4.1.11](https://www.beeper.com/changelog/ios/4.1.11-6314) separates Unanswered from Unread. [4.2.4](https://www.beeper.com/changelog/ios/4.2.4-18374) excludes self chats. DM-only and writable-room rules follow [Android 4.35](https://www.beeper.com/changelog/android/4.35.0) and [4.52](https://www.beeper.com/changelog/android/4.52.0) as a local approximation. The exact iOS predicate is unknown.

The existing [latest event](https://github.com/matrix-org/matrix-rust-sdk/blob/058d6ce64b4cfa815fc7e4074392243108f5e5a3/crates/matrix-sdk-ui/src/timeline/latest_event.rs#L87-L168) supplies remote ownership and typed content. Only incoming, unedited text, emotes, location and media (including voice) qualify. Own remote messages and confirmed local sends are outgoing. Pending or failed sends, notices, edits, reactions, state, undecryptable and unsupported content give no direction. The SDK can skip activity or fold it into an earlier event. If the previous message is obscured, the chat can disappear until the summary changes. No history lookup or server write is involved.

[RoomInfo](https://github.com/matrix-org/matrix-rust-sdk/blob/058d6ce64b4cfa815fc7e4074392243108f5e5a3/bindings/matrix-sdk-ffi/src/room/room_info.rs#L55-L125) supplies membership, service members, successor and cached power levels. Require a joined peer beyond known active service members. Reject known send restrictions using the composer's encryption rule. Missing power levels allow inclusion. Stale membership, unidentified bots and bridge-side restrictions can affect accuracy. A resolved bridged DM requires the sender to match its peer.

Home filters the full static index after presentation overrides. Folder, network, archive and Low Priority boundaries still apply. Search suspends the filter and choosing a native Space clears it. No filter persistence is added.

## Integration

The real provider test exercises a joined DM, service-only membership, a bridged contact, a different sender behind the same portal, an outgoing reply and a service notice. A label failure while filtering now keeps Retry accessible. Choosing Unanswered uses the complete static provider. The adapter never asks the server for a list of unanswered chats or sends a read receipt.

Use the fixture `UI_TESTS_SCREEN=jelementSmokeInbox` and choose Unanswered. The same incoming chat can remain after reading or drafting a reply. With Unread active as well, only incoming DMs that also have an unread indication remain. With Origin selected, the draft preview on the matching DM is preserved.

[Two incoming DMs](screenshots/unanswered-home.png) · [With Unread](screenshots/unanswered-unread.png) · [With a network](screenshots/unanswered-network.png) · [Dark mode](screenshots/unanswered-dark.png)

## Integration checks

483 cases passed across 34 suites on iPhone 17, iOS 27.0, including provider sender classification and the label read failure while Unanswered is active. Four UI tests passed together for Low Priority, networks and labels, pin order and Unanswered. The last flow passed separately in dark mode and at [accessibility text size](screenshots/unanswered-large.png). The large-text run initially scrolled past a chip and revealed that deactivating a filter left Networks offscreen. The strip now returns to its leading edge on either change. Both the standard and large-text interaction passed again.

These are synthetic conversations. Verify resolved peers, missing power levels, failed sends and the self room with the actual bridges. The pinned iOS 27.2 snapshot runtime was unavailable.
