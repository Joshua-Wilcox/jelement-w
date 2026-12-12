# Swipe actions and inbox preferences

The [iOS settings guide](https://help.beeper.com/en_US/ios/beeper-ios-app-settings) documents configurable actions on both sides of each chat. The [inbox walkthrough](https://help.beeper.com/en_US/ios/beeper-ios-managing-your-inbox) describes the read, archive and mute shortcuts. The check on 12 December 2026 also found pin, priority, snooze and reminder choices in Settings. Exact physical defaults and internal storage are unverified.

## Decisions

- In Settings → Inbox choose read/unread, pin/unpin, move to/from Low Priority, mute/unmute, archive/restore or no action for each direction. A leading swipe defaults to read state. Trailing defaults to archive or pin when the session cannot archive. Labels follow the current writing direction. Pin layout, network badges and the option to require a tap are device preferences in AppSettings. Switching accounts preserves stored choices.
- The current row model drives the action button, context menu and VoiceOver choices. Use native swipe actions in the iOS 27 stack and a directional pan on earlier releases. Close the presentation on meaning or availability changes. Pinned avatars retain their long-press menu and drag ordering.
- Recheck effective notification mode before every write. Unmute uses the SDK recovery method. Home refuses to replace a custom non-muted policy. A stale row offers the reverse action using the fetched mode. No new server rules or timers, snooze or reminders are sent.
- Independent source review flagged stale mode handling and native action invalidation. Both paths were changed. A server update arriving during a physical swipe still needs hardware verification.

## Checks

The local iOS 27.0 simulator ran 371 focused tests in 27 suites twice on the two successive builds. The second run covers the reversed notification action. The synthetic iPhone flow used a measured drag across 84% of the row, checked the manual unread action, muted and unmuted, archived, opened Archive and restored to Inbox. A separate flow changed Settings and verified that the avatar grid became ordinary rows. Short system swipes and taps on the setting label were unreliable in the initial UI test. The test now targets the visible switch and deliberately distinguishes a full drag from a reveal.

Use `jelementSmokeInboxPreferences` and `jelementSmokeInbox` with `UI_TESTS_SCREEN`. All captured names and messages are fixture data.

On hardware check iOS 18.5–26, Arabic or Hebrew, VoiceOver, Reduce Motion, navigation back and vertical scroll, simultaneous remote changes, and restoration of the previous notification mode. iOS 27.2 snapshot references need their matching runtime.

Turning off full swipe left the row on screen until a tap committed Archive. XCTest initially looked only for buttons. The iOS 27 stack instead presents a control identified by its accessible label. The final test locates the label and checks removal only after tapping it. The first large-text rendering truncated the choices in Compound's inline picker. Larger text now uses a wrapping, two-line menu layout. Compared with the iOS guides, this preserves separate directional choices and the long-press route. The exact switch layout and colours are fork choices.

| Reveal | Hold | Large text |
| --- | --- | --- |
| ![Archive awaits a tap](screenshots/swipe-archive.png) | ![Chat actions](screenshots/swipe-mute.png) | ![Swipe choices](screenshots/swipe-settings-large.png) |
