# Typing on visible chats

[Beeper iOS 4.3.13](https://www.beeper.com/changelog/ios/4.3.13-29729) confirms typing indicators on pinned chats. A compact three-dot bubble for pins and a blue Typing… line for ordinary chats are fork design choices. The name, unread and mention badges stay visible. Pending or failed sends, tombstones and local drafts take precedence over typing.

## Listener lifetime

The existing classic and sliding sync services deliver ephemeral updates. In SDK `058d6ce64`, `crates/matrix-sdk/src/room/mod.rs` removes the current user from the latest typing set. `bindings/matrix-sdk-ffi/src/room/mod.rs` exposes that set per room. A session-owned `InboxTypingService` converts it to presence or absence. It stores no user IDs, performs no member lookup, creates no timelines, and sends no read receipts or outgoing typing activity. The archive and metadata readers stay unchanged.

A separate observable viewport keeps typing changes out of room-list sorting and summary mapping. It forwards measured joined IDs only while Home is visible, its scene is active, the ordinary window is unlocked and Share presence allows it. Deactivation removes subscriptions and displayed indicators. Membership changes re-evaluate eligibility even when cell geometry is unchanged.

The SDK has no aggregated Swift observer. The accepted cost is a Swift consumer and a Rust task for each distinct active room, up to 30 across all windows. Interleaving keeps one window from consuming the entire budget. Additions wait 300 ms to avoid churn while scrolling. Missing handles can retry on the next existing sync. Removal is immediate and old callbacks cannot change replacement state. Empty updates clear at once. One monotonic timer expires an indicator after 30 seconds without a refresh. There is no replay on scrolling into view, and a client that never refreshes can disappear early.

## Acceptance

The iPhone 17 simulator on iOS 27.0 passed 685 tests across 51 focused suites. The cases cover late callbacks, expiry, retry, maximum active listeners, multiple windows, membership replacement, opt-out and scene changes. The smoke fixture exercises active pins, a regular chat and a draft with simultaneous incoming activity. The pin-order and combined label/network flows passed alongside it. The final typing UI passed in light, dark and Accessibility Extra Large. The generated accessibility audit for the indicator passed.

Use `UI_TESTS_SCREEN=jelementSmokeTyping` and run `JelementFeatureSmokeTests/testVisibleTyping`. Check the pin bubble and the text row while preserving the draft and unread badges. No real account was connected. Manual VoiceOver, iPad lifecycle, bridge timing, lock-screen transitions, power measurement and iOS 27.2 reference snapshots remain outstanding.

### Inspected synthetic captures

[Light](screenshots/typing-light.png) · [Dark](screenshots/typing-dark.png) · [Accessibility Extra Large](screenshots/typing-large.png) · [Scrolled at large type](screenshots/typing-row-large.png). The first pass used both dots and Typing… in an ordinary row. The final pass uses a single label and retains the dots for pins.
