# Select Chats

[Beeper’s mobile guide](https://help.beeper.com/en_US/quick-references/inbox-tips-and-tricks-all-apps-guide) documents Select Chats in the iOS inbox dropdown and a bottom bar for Archive, Low Priority, read, mute and reminders. It describes a separate workflow for Requests. The fork uses the same entry point. Adding to an existing label from selection is a fork convenience. Bulk mute, priority, reminders, Requests and an automatic sweep of read chats are separate work.

## Behaviour

- Choose Select Chats in the title menu. Tap a pin or joined room to toggle its checkmark. Cancel, backgrounding, leaving Home or changing scope ends selection. Unavailable rooms and requests have no selection action.
- The bar offers Archive or Unarchive according to confirmed placement, Mark as read for visible unread indications and the available local labels. A label write adds the selection to the latest known membership without removing other members. It rejects stale state or storage failure.
- Multiple selected chats require confirmation before remote changes. Recheck eligibility and apply in order. Stop at the first failure. A pending archive can re-enter the service for authoritative readback. An active write or initial catch-up still prevents submission. Cancellation stops subsequent calls and cannot recall a committed server write.
- A manual mark alone needs no message receipt. With actual unread activity, recheck the selection and label after clearing the flag and read the receipt privacy setting at dispatch. Report partial success separately. An intervening cancellation cannot advance an older batch into a new selection.

## Verification

Independent review caught a stale selection before a receipt, unreachable retry for unconfirmed archives and silent partial read failures. Tests exercise each path. During UI testing all three cases initially exited when SwiftUI resolved a dynamic colour from a background render queue. JelementStyle now constructs a sendable resolver outside the main actor. JelementStyleTests resolves both appearances in a detached task.

508 cases in 36 suites passed, then three iPhone 17, iOS 27.0 UI tests passed on jelementSmokeInbox. The UI selected a pin plus an ordinary row, confirmed Archive and Unarchive, added two chats to Weekend and cleared a manual mark. The archive round trip and adding to a label also passed in dark mode and at Accessibility Extra Large. The action bar floats above the scrolling list.

[Selection](screenshots/select-chats.png) · [Confirmation](screenshots/select-confirm.png) · [Dark](screenshots/select-dark.png) · [Add to label](screenshots/select-label.png) · [Weekend](screenshots/select-label-result.png) · [Large text](screenshots/select-large.png) · [Large confirmation](screenshots/select-confirm-large.png)

Device acceptance still includes real account receipts, remote state changes, lifecycle interruption and VoiceOver. The mock cannot establish any of these.
