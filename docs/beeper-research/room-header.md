# Conversation title and pinned messages

The [June iOS redesign](https://blog.beeper.com/2026/06/23/beeper-june/) and [iPhone gallery](https://apps.apple.com/us/app/beeper-every-chat-in-one-app/id6499013100) show a centred avatar above a small name capsule. The fork uses the native principal toolbar and glass shape on iOS 26 or later. The name moves alongside the avatar on compact-height displays, at larger text sizes and on older systems. iPad keeps the existing toolbar role and alignment. The larger content viewer includes status and trust indicators.

Pinned messages retain their room-level actions. Tapping the main banner focuses the shown message and advances the banner to the previous pin. The separate View All action uses a labelled list symbol at accessibility sizes. A reserved inset keeps the oldest event below the banner, including when the list cannot scroll any farther. Date badges appear for manual scrolling. Blue shading and a leading mark identify a jump target without changing the row height.

## Evidence

iPhone 17, iOS 27.0, synthetic `jelementSmokeTimelineAppearance`. A first test exposed a missing event lookup in the fixture. The next run cycled pins successfully but the screenshots showed the first message behind the banner. After fixing the inset and highlight, `testRoomHeaderAndPinnedMessages` passed in all three configurations and both jumps were visually checked. The contact and navigation tests opened Details, changed and reset a local contact, then checked member navigation on the stacked title before the inset fix. The integrated app passed 514 focused unit cases in 37 suites after that change, including the banner, room and timeline suites.

| Standard | Dark | Accessibility Extra Large |
| --- | --- | --- |
| [Title and pins](screenshots/room-header.png) | [Oldest target](screenshots/room-header-dark.png) | [Larger text](screenshots/room-header-large.png) |

The pin test checks that View All is hittable. Its downstream list route, cancelled back gestures, simultaneous call and location banners, physical VoiceOver, landscape and narrow phones still need device coverage. An existing TODO on the cancelled-pop workaround remains. The canonical iOS 27.2 preview baselines require that runtime.
