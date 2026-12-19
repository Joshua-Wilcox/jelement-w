# Linked reply history

The [iOS release](https://www.beeper.com/changelog/ios/4.3.13-29729) supports swipe-to-reply. The history affordance and sheet below are a design for this fork based on the requested workflow. The exact Beeper ancestry interface remains unverified.

## Behaviour

Tap the quote for the normal focus and highlight. Tap the adjacent history icon for linked messages, closest reply first. A number appears only for a complete, loaded chain. The same control appears above the composer as soon as a reply has ancestry. Individual rows in the sheet jump to their messages. Draft text and reply target remain in place. VoiceOver actions are also available on grouped bubbles.

The index uses loaded event IDs. It retains known removals across focus changes and the latest observed edit to the active composer target when the old window disappears. It stores no second persistent copy. Tapping history permits up to four missing-event lookups and 32 unique links, with cycle, removal and decryption stops. Raw remote events may predate edits, so a missing live body becomes sender and date with a jump target. The SDK may omit real thread parents or supply fallback links. Main-room traversal stops at threaded messages. Explicit in-thread links from a thread-focused timeline can still be followed.

## Simulator evidence

On an iPhone 17, iOS 27.0, run `UITests/JelementFeatureSmokeTests/testReplyHistoryPreservesComposer` or open `UI_TESTS_SCREEN=jelementSmokeReplyHistory`. Swipe the latest item, enter draft text, open the five-message chain, jump to the oldest message and check the original target and typed text remain. The automated flow passed in light, dark and Accessibility Extra Large. These are synthetic conversations.

| Composer | Dark history | Large text | Draft after jump |
| --- | --- | --- | --- |
| ![Composer](screenshots/reply-composer.png) | ![History](screenshots/reply-chain-dark.png) | ![Accessibility](screenshots/reply-chain-large.png) | ![Jump](screenshots/reply-jump.png) |

The combined Xcode run passed 526 tests in 38 suites. Two independent source reviews informed tests for redacted quotes, ambiguous thread relationships and edited composer targets. Check delayed edits or redactions received while viewing other windows, real bridge ancestry, receipts after explicit jumps, VoiceOver, reduced motion and an interactive back swipe on device. Golden reference generation needs the project snapshot runtime.
