# Remembered inbox choices

[Beeper iOS 4.5.5](https://www.beeper.com/changelog/ios/4.5.5-39037) documents remembering the filter and Space. The public note does not specify a wire format or the lifetime of the preference. A Beeper Space groups conversations differently from a native Matrix Space.

## Fork decision

AccountSettings stores a Codable SavedInboxFilters record in the existing per-account preference store. It contains the destination (inbox, archive, drafts or a label UUID), an optional protocol ID and an ordered list of stable filter names. No preview, participant or query text is stored. Ordinary logout clears account preferences. Entering search or a native Matrix Space leaves the saved inbox scope alone.

A delayed network can rejoin the active scope when metadata arrives. Unavailable Low Priority and Invites filters can return after a capability change. Explicit user choices supersede deferred restoration. A failed label read preserves the destination with a retry action. Confirmed deletion falls back to Inbox. An unavailable archive service does not expose a nonfunctional folder. No server writes are needed.

## Acceptance

494 cases across 34 suites passed on the iPhone 17 simulator, iOS 27.0. Regression cases include initial Low Priority and label restoration, filters becoming available, delayed metadata, account isolation, invalid preferences, temporary Space selection and clearing. Three UI tests passed for restoration, labels with a network and the Unanswered filter with Unread and Networks. The new jelementSmokeUnanswered fixture seeds a saved selection using mock settings. It exercises startup and clearing. A full real-account process restart is still a device check.

[Restored](screenshots/restored-inbox.png) · [Dark](screenshots/restored-inbox-dark.png) · [Accessibility Extra Large](screenshots/restored-inbox-large.png) · [After Clear filters](screenshots/filters-cleared.png)
