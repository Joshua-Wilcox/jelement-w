# Beeper experience parity

Living research, delivery plan and handover for this personal Element X fork. Updated **12 December 2026**. The programme is active. See the [current delivery table](#delivery-sequence-and-status) for integrated changes, open work and verification.

## Objective, boundaries and resumption

Make daily messaging close to current Beeper iOS, with original code and assets. Prefer experience over upstream merge convenience. Preserve FLOE media, the pinned local Rust SDK, transcription and summaries, recording pause/resume, backgrounds, local contacts, bridge DM presentation and the custom icon. Bridge login/management is late stretch work.

All pushes and PRs target **Joshua-Wilcox/jelement-w**, `origin`. Never push upstream, rewrite/force history, delete pre-existing branches or merge `develop`. Keep signing, bundle identifiers and entitlements. Never log content or secrets. Parent integrates and regenerates shared outputs. Children use T3 `delegate_task`, `isolation: worktree`; no shell-created child checkouts. Independent research/review/source work runs alongside one build. Follow each delegate's `next`, never poll a running task.

A fresh agent should read this document, [code audit](beeper-research/fork-audit.md), [state contracts](beeper-research/state-protocols.md), [independent evidence review](beeper-research/ios-evidence-review.md), and [pilot recipe](beeper-research/worktree-pilot.md). The [iOS experience report](beeper-research/ios-experience.md) is detailed supporting research; its original claims were corrected by the independent review. Then inspect actual Git/PR/delegate state. Read root `AGENTS.md`, recursively walk `.gitmodules` and any submodule `CONTRIBUTING.md`. `Enterprise` is the sole registered app submodule and is uninitialized. Use the `tests` skill for all tests/mocks/previews and concurrency skill for async Swift. No Xcode MCP/Apple UI skill was exposed, so this run uses CLI tools.

### Repository and build state

| Item | Verified state |
| --- | --- |
| Required starting HEAD | `maintenance/beeper-media-compatibility`, `fc4e64a8f132b2b7283094c818635a000603162b`, initially 14 commits ahead of origin/develop and clean |
| Starting maintenance PR | No open PR, checked fork-explicitly on 11 December |
| Integration | `beeper-ux/integration`, created at that HEAD, tracking `origin/beeper-ux/integration` |
| SDK | `matrix-rust-components-swift -> .sdk-build/matrix-rust-sdk-bounded-media`, Rust `058d6ce64b4cfa815fc7e4074392243108f5e5a3`, components 26.12.02. Existing FLOE and Ruma support plus [bounded video posters](../Tools/SDKPatches/BeeperFLOE/video-poster.md). Original FLOE-only checkout retained. |
| SDK validation | The preparation helper verified both arm64 slices on the linked dependency. See the [upgrade commands](../Tools/SDKPatches/BeeperFLOE/video-poster.md#update-an-existing-installation). Unchanged upstream revision, crypto patch, lock and dependency list. |
| Pilot | [PR #25](https://github.com/Joshua-Wilcox/jelement-w/pull/25) merged, report `0247a9b7c`, merge `065850eaf`; build-for-testing 415.61 seconds |
| Pilot runtime | iPhone 17/iOS 27.0; direct mock launch rendered. One contact-override XCTest passed after direct install; first XCTest attempt stalled before executing cases and was cancelled |
| Code audit | [PR #26](https://github.com/Joshua-Wilcox/jelement-w/pull/26) merged, report `80da3d3ff`, merge `ee53a5724`; source audit, not product tests |
| Providers | Codex usable. Claude Sonnet 5.5 on Bedrock returned 403 model unavailable; independent review was rerun with Codex GPT-6.2-Astra. No silent fallback |
| Build concurrency/disk | One build/simulator owner at a time. About 12 GiB free at the start of delivery. Reuse program-owned caches serially; do not allocate 8 GiB per child or delete pre-existing build artifacts |
| CI limitation | PR26 Enterprise checkout fails before tests because its token is missing. Normal Tests fails before tests: runner has no local matrix-rust-components-swift package. Codecov separately rejects its missing token. Generic snapshot-mismatch CI text does not establish actual failing snapshots. No claim of green remote CI |

## Resumed programme · 12 December 2026

The 11 December pause and phone installation below are historical. The four product PRs open at restart have all merged into `beeper-ux/integration`. There is still no open maintenance PR. Keep the installation checkpoint `11c3557b2` reproducible. The primary goal is now the everyday iOS interface. No new work will merge into develop. One builder runs alongside independent implementation and review checkouts on GPT-6.3 Astra, default service tier and low or medium reasoning.

### Reference update and revised order

The [iOS release log](https://www.beeper.com/changelog/ios) still lists 4.5.5 (39037) first. It remembers the current filter and space. The preceding release describes media icons in pins. The [inbox guide](https://help.beeper.com/en_US/quick-references/inbox-tips-and-tricks-all-apps-guide) confirms long-press Pin and drag reordering. The [label guide](https://help.beeper.com/en_US/quick-references/how-to-create-and-manage-labels) puts iOS label creation in the lower navigator, starts with selecting chats and finishes with a name, colour and icon. The title menu edits or deletes a label without deleting chats. Inspect the iPhone second and iPad fifth App Store images in the [preserved research checkout](https://github.com/Joshua-Wilcox/jelement-w/tree/11c3557b2f4690d54c586a9988b85ca54251aa79/docs/beeper-research/paused-wip/references). The images are research only. The menu, spacing and dark colours in this fork are original design decisions.

| Priority and ownership | Current evidence and implementation target | Acceptance |
| --- | --- | --- |
| P0 · integration | Conversation, priority, archive engine and draft index passed focused local verification and merged. A passing login or static parse is insufficient. | Exercise sparse pins, delayed priority echoes, late keys, cross-window edits, voice reply cancellation and restoration. |
| P0 · Home and navigation | Flat inset-free canvas, quiet blue active controls, compose action, larger pinned avatars in three columns at common phone widths. Source `isFavourite` from the SDK. Keep accessible names, drag ordering and non-drag alternatives. | No duplicated chats, no unread badge loss. Latent pins must not break paging, search or re-invites. Reopen after changing order. |
| P0 · Labels, filters and menu | Replace the prominent Spaces destination with inbox organisation, retaining access to Matrix spaces. Support pin, unread, direct, group, draft, Low Priority and network scopes. Preserve full-index search. Implement editable device-local labels behind an account-scoped store until the custom Space contract is proved. | Long-press assignment, multi-room picker, rename, colour, symbol, deletion and offline relaunch. Label changes never mutate chat membership. |
| P0 · Trust investigation | User reports repeated sender/device ownership warnings on matrix.beeper.com. A bridge cause is a hypothesis. Trace the pinned Rust error and actual display before choosing any remedy. | Never suppress a real warning or infer trust from the homeserver or a ghost account name. No raw events in diagnostics. |
| P1 · Video | User reports a missing first frame. Inspect thumbnail and no-thumbnail Matrix video paths, including FLOE attachments, content scanning and download preferences. | Real locally generated video preview, reuse, failure, cancellation, dark and large type. Never initiate unbounded full-media downloads just to draw a poster. |
| P1 · Replies | Show prior ancestors when replying and reading. This is a user-requested interaction. Existing quote focus alone is not a chain. | Ordered ancestors, jump target, unavailable, redacted and cyclic ancestry, long-chain bounds and privacy. |
| P1 · Voice | Baseline `VoiceMessageSummarizer` explicitly selects passage IDs and returns source text. Replace that operation with short, grounded synthesis in the speaker's language. Preserve requests, uncertainty, negation and corrections. | No fabricated decisions, no raw transcript logging, offline operation, long notes and cancellation. Evaluate actual model output separately on a compatible phone. |
| P2 · Rest of inventory | Preserve the source and implementation inventory below. Address remaining chat, composer, search, notification and detail improvements in daily-use order. | Keep unverified server contracts out of production writes. |

**Apple Intelligence decision.** [Apple's framework/API comparison](https://developer.apple.com/documentation/FoundationModels/adding-server-side-intelligence-with-private-cloud-compute) confirms a larger context window and stronger reasoning for the server model on iOS 27. [Apple's eligibility rules](https://developer.apple.com/private-cloud-compute/) require Small Business Program membership, a download threshold and an assigned managed entitlement. This personal build has no such entitlement. The first improvement will use the existing on-device Apple Intelligence path. Do not send a transcript to a service or alter provisioning. Consider an explicit opt-in PCC mode only after eligibility and on-device quality are evaluated.

## Evidence and visual reference

**Observed (O)** means an inspected publisher image/frame or explicit primary text; **inferred (I)** is our design/policy, not a verified contract. **High (H)** is current direct evidence; **medium (M)** is older/platform-limited; **low (L)** is an open hypothesis. Neither publisher screenshots nor source code establishes a successful live bridge round-trip. Unless an integrated change below says otherwise, fork facts are source-audited at required baseline `fc4e64a8f` with current deltas tracked in the delivery table.

| ID | Source and date | Use and limitations |
| --- | --- | --- |
| S01 | [Beeper iOS inbox guide](https://help.beeper.com/en_US/ios/beeper-ios-managing-your-inbox) | Explicit behaviour; some linked GIFs date from December 2024, so not a reliable current layout reference. |
| S02 | [Beeper iOS settings guide](https://help.beeper.com/en_US/ios/beeper-ios-app-settings) | Current text includes expanded swipe choices and return-to-send. Linked Preferences screenshot is dated 7 December 2026. |
| S03 | [Cross-platform inbox guide](https://help.beeper.com/en_US/quick-references/inbox-tips-and-tricks-all-apps-guide) | Cross-check iOS-specific bulk actions, labels and text-draft sync. Platform qualifiers matter. |
| S04 | [App Store listing](https://apps.apple.com/us/app/beeper-every-chat-in-one-app/id6499013100), refreshed 7 December 2026 | iTunes lookup independently reports version **4.5.5**, release timestamp `2026-12-07T21:30:21Z`. Marketing images demonstrate layouts, not interaction timing. |
| S05 | [iOS 4.5.5 changelog](https://www.beeper.com/changelog/ios/4.5.5-39037), 7 December 2026 | Current reference release; translation action and several timeline/voice fixes. |
| S06 | [June iOS redesign](https://blog.beeper.com/2026/06/23/beeper-june/), 23 June 2026 | [Inspected UI montage](https://blog.beeper.com/wp-content/uploads/2026/06/ios-ux.png): chat density, header, composer, media panel and bulk actions. |
| S07 | [2026 blog archive](https://blog.beeper.com/2026/) | Finds dated posts on labels/merging, request folders, sounds and other additions; cite individual posts in final inventory where available. |
| S08 | [Beeper server account-data implementation](https://github.com/beeper/synapse/blob/41717268d184439e375ff783c1379eb27231dc1e/synapse/rest/client/account_data.py#L323), pinned source | Primary evidence for archive writes, explicit unread and batch archive; does not prove client-side folder classification. Read with fork-explicit GitHub API when web fetch failed. |
| S09 | [Send Later guide](https://help.beeper.com/beeper-plus/send-later-getting-started-guide) | iOS uses plus then Schedule; pending schedule is device-local and requires that device connected/running. Android long-press-send is not iOS proof. |
| S10 | [Incognito guide](https://help.beeper.com/en_US/beeper-plus/incognito-mode-getting-started-guide) | Settings are per device; explicit read/reply syncs. Typing setting is separate. A chat-menu submenu is observed in S33; inheritance and effects remain unknown. |
| S11 | [Chat Reminders guide](https://help.beeper.com/beeper-plus/chat-reminders-getting-started-guide) | Cross-device reminder, optional archive, reply-sensitive versus regardless behaviour. Corroborated Matrix candidates are recorded below; hosted round-trip is unverified. |
| S12 | [Start a New Chat on iOS](https://help.beeper.com/en_US/ios/beeper-ios-start-a-new-chat) | Name/number lookup followed by available-network selection; network capability restrictions apply. |
| S13 | [Getting Started on iOS](https://help.beeper.com/en_US/ios/beeper-mobile-getting-started-guide) | Explicit confirmation that swiping left in a conversation reveals timestamps. |
| S14 | [Focus modes and Labels](https://help.beeper.com/en_US/ios/beeper-ios-using-focus-modes-with-beeper) | Additional missing feature: label-based Focus Filters on iPhone/iPad. P3 after core messaging. |
| S15 | [Per-chat notification sounds](https://help.beeper.com/en_US/ios/how-do-i-set-a-notification-sound-for-a-chat-on-beeper-ios) | Silent retains notification/count; differs from mute. Merged chat has one sound. |
| S16 | [Translate on iOS](https://help.beeper.com/en_US/ios/how-to-translate-a-message-on-beeper-ios) | Additional current feature: Apple translation sheet for selectable message text/captions, from 4.5.5. |
| S17 | [mautrix account-data types](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/accountdata.go) and [event names](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/type.go) | Primary confirmation of favourite/low-priority tag names and order, explicit-unread content, and `com.beeper.mute` milliseconds/forever semantics. |
| S18 | [mautrix mute implementation](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/matrix/intent.go#L810) and [feature flags](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/versions.go) | Prefer account-data mute only when advertised; otherwise room push-rule fallback. Do not equate a tag with a notification policy. |
| S19 | [Public homeserver capabilities](https://matrix.beeper.com/_matrix/client/versions), unauthenticated HTTP 200 at `2026-12-11T10:14:54Z` | Reports Matrix through v1.17 and only `com.beeper.msc4169`, `com.beeper.msc4446` among Beeper flags. Does **not** advertise `com.beeper.inbox_state` or `com.beeper.account_data_mute`. Absence does not prove a route unavailable; no account write was attempted. Raw public response in reference scratch directory. |

| S20 | [August feature announcement](https://blog.beeper.com/2026/08/10/beeper-august-2026/) | iOS labels, merge and mobile Spacebar; bubble colour customization in its Android section is not iOS proof. |
| S21 | [Requests announcement](https://blog.beeper.com/2026/02/13/beeper-january/) | Requests for supported networks; S03 confirms the current mobile bulk flow. |
| S22 | [October wrap-up](https://blog.beeper.com/2026/11/03/october-wrap-up/) | Multiple cloud accounts, iPad windows/keyboard/pointer, iOS galleries and camera video. |
| S23 | [iOS release index](https://www.beeper.com/changelog/ios) | Use individual release/build URLs in the independent review; do not attribute every historical fix to 4.5.5. |
| S27 | [Voice transcriptions](https://help.beeper.com/beeper-plus/voice-transcriptions) | iOS transcription and sync, not proof of fork-style summaries. |
| S30 | [Merge guide](https://help.beeper.com/en_US/beeper-plus/merge-chats-getting-started-guide) | Merge/unmerge, member-network routing and per-client default send network. |
| S33 | [iOS reminder demonstration](https://static.helpjuice.com/helpjuice_production/uploads/upload/image/13900/direct/1796656211707/CleanShot%202026-12-07%20at%2011.09.46%20AM.gif), dated 7 December | Frame 35 shows an inbox-row conversation preview and Incognito submenu. This is not a message long-press overlay. |
| S34 | [iOS 4.3.13 build 29729](https://www.beeper.com/changelog/ios/4.3.13-29729), 21 October | Swipe-to-reply, typing on pins and Archive All for loaded selected chats. Regular-row typing is still unconfirmed. |
| S35 | [iOS 4.3.9](https://www.beeper.com/changelog/ios/4.3.9-25288), 24 September, and [September wrap-up](https://blog.beeper.com/2026/10/02/september-wrap-up/) | Message bookmarks on iOS and private cross-device sync. Desktop Bookmark Space layout remains separate. |
| S36 | [iOS 4.3.5](https://www.beeper.com/changelog/ios/4.3.5-23679), 3 September, and [avatar guide](https://help.beeper.com/en_US/chat-networks/how-beeper-handles-avatar-updates-across-chat-networks) | Private custom names AND photos sync on iOS; wire storage remains unknown. |
| S37 | [iOS 4.3.8](https://www.beeper.com/changelog/ios/4.3.8-24778), 16 September | Draft previews, also visible in the current iPad gallery. |
| S38 | [iOS 4.2.0](https://www.beeper.com/changelog/ios/4.2.0-16859), 2 June | Composer drag/drop, HEIF/HEIC paste, searchable Chat Info members. |
| S39 | [iOS 4.1.17](https://www.beeper.com/changelog/ios/4.1.17-8646), 11 March, and [iOS 4.0.6](https://www.beeper.com/changelog/ios/4.0.6-10104), 31 May 2025 | Member read timestamps and historically shipped voice speed; current control/rates need a device check. |
| S40 | [iOS 4.1.11](https://www.beeper.com/changelog/ios/4.1.11-6314), [4.2.4](https://www.beeper.com/changelog/ios/4.2.4-18374), [4.5.5](https://www.beeper.com/changelog/ios/4.5.5-39037) | Unanswered exists independently of Unread. Self notes are excluded. Filter and Space are remembered. Persistence format and exact qualification remain unknown. |
| S41 | [Android 4.35](https://www.beeper.com/changelog/android/4.35.0), [4.52](https://www.beeper.com/changelog/android/4.52.0) | Android defaults to DMs, lets users include groups and excludes read-only rooms. Treat the same defaults on iOS as hypotheses. |
| S42 | [Bookmarks guide and recording](https://help.beeper.com/en_US/quick-references/bookmarks), [iOS 4.2.4](https://www.beeper.com/changelog/ios/4.2.4-18374) | Inspected frames at 60 fps. Shared media, files, links and audio confirmed in release notes. |
| S43 | [iOS message menu](https://static.helpjuice.com/helpjuice_production/uploads/upload/image/13900/direct/1790003676370/CleanShot%202026-09-21%20at%2011.13.30%20AM%402x.png) | A lifted captioned item on a dimmed announcement chat with a rounded menu below. Includes Bookmark. No reaction strip visible here. Writable-chat behaviour remains unverified. |

The [iOS Bookmarks recording](https://static.helpjuice.com/helpjuice_production/uploads/upload/image/13900/direct/1790004182975/Beeper%20iOS%20-%20Bookmarks.mp4) shows a grouped Chat Info layout. At frame 180, four equally sized shortcuts sit under a centred avatar, title and member subtitle. Below are a notification explanation, Media with four previews and See more, Labels with Edit, Bookmarks with count and Members. Frame 270 shows the collapsed header. Frame 450 shows the separate searchable bookmark list. These are direct observations of the September iOS presentation. The exact DM variant and any subsequent changes are unverified.

Reference assets are research-only under `/private/tmp/beeper-parity-references/`: `itunes.json`, seven `appstore-iphone-N.jpg`, seven `appstore-ipad-N.jpg`, `ios-ux-june-2026.png`, `preferences-2026-12.png`, pinned server source and public versions JSON. Parent inspected all fourteen App Store images and both stills. These must never ship as app artwork.

- **Inbox:** title/dropdown and compose; three-column/two-row pinned avatar grid in iPhone image 2; regular avatar rows with small network badge, bold name, two-line grey preview, group sender prefix, trailing time/count and quiet separators. Muted counts are grey. This is observed geometry, not an instruction to hard-code three columns on iPad.
- **Conversation:** blue outgoing/white text and pale neutral incoming/dark text, rounded corners, dense grouping, reaction chips at bubble edges, group sender/avatar/read detail. The inspected examples have **no tails**. Derive accessible original dark colours; no current dark inbox or clear message-menu overlay was inspected.
- **Composer/details:** separate round plus, compact text capsule, voice/send control, emoji completions above keyboard, media thumbnails and Photos/Camera/File actions. Chat Info has compact action tiles and shared media/labels. The June emoji panel is composer completion, not a lifted-message reaction bar.
- **iPad:** image 2 shows three columns (Spaces, Inbox, conversation); image 3 shows two columns, full-width keyboard and send-network popover. Headers are compact horizontal controls. Image 7 is Desktop left and iPad right; the iPad row has a blue **Draft:** prefix. Only the iPhone gallery's image 7 is Desktop-only. Listing release date does not establish each image's capture date.
- **Menus:** S33 shows an inbox-row conversation preview above a menu over a dimmed inbox, plus an Incognito submenu. S43 shows the message lifted above its actions on a dimmed announcement channel. Reaction placement in a writable chat, gesture timing and privacy inheritance remain unobserved.
- **Preferences:** System/Light/Dark, Minimal/Count inbox, network-icon display/colour, bridge labels, wallpaper, member-change/deleted-message controls. Android accent/bubble customization is not proof of iOS controls.

**Corrections:** mobile S03 explicitly lists Unread, Drafts, Unanswered, DMs and groups. A Drafts filter/search shortcut can coexist with S01 saying there is no dedicated folder. Archive returns on sent/received messages, reactions and manual unread. Swipe-to-reply, iOS bookmarks and synced private names/photos are confirmed. Swipe actions are configurable; menu customization is unconfirmed. Generic mute mention/reply exceptions conflict with the iOS sound guide's all-suppressed wording; Silent retains visual notifications. Preserve existing fork capabilities regardless of incomplete matching visuals.

## Inventory, current fork and gaps

Each row gives a verified source or explicit uncertainty, current inspected implementation, and remaining work. Sizes: **S** contained; **M** several layers; **L** substantial; **XL** new contract/architecture. Priority **P0** inbox, **P1** conversation/composer, **P2** secondary daily workflows, **P3** stretch. Detailed file links, paths and acceptance matrices are in the [code audit](beeper-research/fork-audit.md). Existing means a code path exists, not live-device validation.

### Inbox and chat list

| Item | Beeper evidence / confidence | Fork today: inspected code | Remaining gap / size / priority |
| --- | --- | --- | --- |
| Unified inbox/bridged DMs | O/H S01/S04 | ClientProxy classic sync + BeeperRoomMetadata + RoomSummary bridge/contact overlay | Preserve identity/cache/unknown metadata fallback. S/P0 |
| Network badge | O/H S02/S04 | `HomeScreenRoomCell` and pin avatars identify consistent `m.bridge` protocol data with an original initial on a stable colour. Ambiguous and unbridged rooms have no badge. | Verify live protocol names, bridge coverage and VoiceOver. S/P0 |
| Archive/restore/new activity | O/H S01/S03/S08 | #29 handles marker writes, explicit restore and qualified sent/received/reaction/unread activity on the classic Beeper session. Opaque sync tokens must be SDK-processed. | Home and Menu use confirmed placement. Finish swipe and device round trips. Incomplete or ambiguous encrypted history can delay automatic return. L/P0 |
| Archive read/bulk selection | O/H S03/S34 | Inbox title menu and [selection bar](beeper-research/select-chats.md) include pins and eligible rows. Archive, Unarchive, Mark as read, add to existing label. | All-read sweep, mute, Low Priority and reminders need separate support and explicit exclusions. M/P1 |
| Pinned chats | O/H S01/S04 | SDK favourite membership, responsive pin grid, unread teasers, exact visible subscriptions and paging | Check long lists and cross-device favourites. S/P0 |
| Pin order | O/H S03 drag reorder | Drag and menu reordering use account-local preferences. | Beeper favourites_order needs validation before shared reorder. M/P1 |
| Low Priority | O/H S01/S03/S17 | Enabled, separate SDK tag, restore action, preserved mute and full index in #31. | Verify live re-invites. S/P0 |
| Permanent/timed mute | O/H S01/S15/S18 | Room Details and Home expose the existing notification modes. Quick mute checks the current mode and directs custom choices to Settings. | Verify restoration on the server. Timed mute needs atomic expiry, policy and conflict evidence. S/L/P0 |
| Read/unread/unread filter | O/H S01/S03 | Home VM and SDK flags or receipts, counts or dot, activation from the row menu and leading swipe. | Confirm manual unread and private receipts on the real account. S/P0 |
| Configurable swipes | O/H S02 | Device preferences for both directions, full swipe and no action. Native iOS 27 stack interaction plus iOS 18.5–26 directional fallback. | Exercise both directions on hardware and validate older supported versions. M/P0 |
| Unread/DM/group filters | O/H S03 mobile section | Home exposes Unread, DMs, Groups, Pinned, Invites and Low Priority. Indexed conversations include direct overrides and manual unread. | Check badge policy and bridge-specific state after receipt sync. S/P0 |
| Remembered filters | O/H S40 for filter and Space. Local mapping inferred | AccountSettings.inboxSelection restores folder, network and compatible filter IDs. [Acceptance](beeper-research/inbox-restoration.md) | Verify account relaunch with real delayed sync. No remote preference format established. S/P1 |
| Network/account filters | O/H S02/S03/S04 | Menu and the Home chip use [protocol IDs](beeper-research/bridge-network.md). The chip combines with folders, type and read state. | A receiver/login is not proven by this field. Account filtering requires a verified mapping. L/P1 |
| Drafts/Unanswered filters | O/H S03 and S04 shortcut | #30 and #33 show confirmed main-room drafts in Home and a folder. [Unanswered](beeper-research/unanswered.md) uses the latest confirmed incoming DM independently of read state. | S40 confirms the iOS control and Note to Self exclusion. DM-only follows S41 as an inference. Verify V2 and FLOE peer IDs and ambiguous activity. M/P0 |
| Group preview/media icons | O/H S04/S34 | RoomMessageEventStringBuilder + HomeScreenRoom sender/media formatting | Refine density/type icon and preserve redaction/decryption/unsupported fallbacks. S/P0 |
| Draft row | O/H S37 + iPad7 | SDK local draft + protected account index in #30. Existing drafts populate on room open. Excludes edits, threads and attachments. | Blue draft preview, local scope. Verify on-device relaunch. S/P0 |
| Typing preview | O/H S34 **pins only**; regular rows L | JoinedRoomProxy typing only for open chat | Efficient all-room feed, expiry/privacy; no task/subscription per row. L/P0 |
| Sent/read/failure preview | O/M recent release fixes don't prove exact row glyphs | Home row has sending/failed; Matrix timeline receipts | Add only SDK-backed state, don't call server acceptance network delivery. M/P0 |
| Mute/pin/count/dot/time | O/H S04 | Mute/call/mention/count/dot/relative time; no pin glyph | Compact consistent hierarchy and Dynamic Type. S/P0 |
| Row long-press preview | O/H S33 | Actions on pins and chats. The summary contains one message. The SDK cache can lose bundled edits and preserve stale originals. | [Blocked on cache fidelity and freshness](beeper-research/inbox-preview.md). Opening a timeline risks implicit receipt changes. L/P1 |
| Global search | O/H S01/S04 | SearchScreen room/message index/backfill, local-name union, breadcrumbs | People/media categories/network scope, preserve complete index access. L/P2 |
| Requests | O/H S03/S21 | Bridge request booleans unprojected; ordinary invites distinct | Verified request detection/accept/delete/network rules; don't mislabel invites. L/P2 |
| Labels/Spaces | O/H S04/S20 | The Menu tab offers local per-account labels, picker, editor and Spaces. Labels are independent of Matrix Spaces. | Cross-client labels still need a verified write and encryption contract. L/P1 |
| Merged chats | O/H S20/S30 | No union container/routing | Preserve member IDs/receipts, merge/unmerge/default network. XL/P2 |

### Conversation and message interactions

| Item | Beeper evidence / confidence | Fork today: inspected code | Remaining gap / size / priority |
| --- | --- | --- | --- |
| Conversation title | O/H S04, S06 iPhone and iPad galleries | Stacked avatar and glass name in portrait, centred horizontal fallback for large text and landscape. iPad keeps its previous leading alignment. | Check long names with calls, status and trust badges, plus cancelled edge swipes. S/P1 |
| Compact native bubbles/grouping | O/H S04/S06; tails L | TimelineItemBubbledStylerView, shapes/group styler, sender avatar/name | Coherent blue/neutral tokens, tighter gaps and readable dark/wallpaper adaptation; preserve states. M/P1, active |
| Emoji-only messages | O/M montage, exact threshold L | SDK shouldBoost -> factory -> FormattedBodyText | Preserve boost, mixed emoji/large-text layout. S/P1 |
| Message long-press/reactions | O/H menu/reaction capabilities; overlay geometry L | LongPressWithFeedback -> TimelineItemMenu **sheet**, Mac menu | Explore anchored presentation after geometry/interaction design; keep permissions/actions/picker. L/P1 |
| Swipe reply/quote jump | O/H S34; exact thresholds I | Swipe-to-reply, direct tap and highlighted focus preserved. Linked quotes and composer show a history button and a count for complete chains. [Checks](beeper-research/reply-history.md). | User-requested ancestry. Check real off-window edits, redactions, thread replies and swipe arbitration. S/P1 |
| Reaction chips/people | O/H chips; people layout M | TimelineReactionsView + ReactionsSummaryView + effects | Compact chips/readable counts and picker state; Reduce Motion. S/P1 |
| Sending/sent/delivered/read/retry | O/H release/docs; network meaning varies | TimelineDeliveryStatusView, error/retry actions, SDK receipts | Restyle; native delivered semantics need bridge capability, no guessed checks. M/L/P1 |
| Group read avatars/times | O/H S06/S39 | TimelineReadReceiptsView + summary people | Preserve group count/names/timestamps/privacy; exact network support device-only. S/P1 |
| Typing/floating date | O/H S01/S06 | TypingIndicatorView, table typing row, FloatingDateBadge | Compact styling/privacy expiry; no behavior regression. S/P1 |
| Sideways timestamps | O/H S13 | Inline/overlay send-info, right-swipe reply, table gestures | Add leftward reveal without stealing back/scroll/selection; accessible timestamp remains. M/P1 |
| First unread/bottom navigation | O/H guide/releases; count semantics M | scrollToReadMarker loads/focuses event; new-message **boolean** and controls | Style existing jump; count only with complete definition, preserve detached history. M/P1 |
| Media albums/viewer | O/H S22 | Gallery factory/grid, timeline media preview, QuickLook source transitions | Grouped gallery/zoom polish and bridged grouping validation. M/P1 |
| Inline video | O/H media capability, exact autoplay L | [First-frame and thumbnail handling](beeper-research/video-posters.md) in conversations, galleries and shared media. Tap to open the viewer. | Inline playback would need explicit audio, data and lifecycle policies. L/P2 |
| GIF/sticker/link/file display | O/H docs/releases | GIF image renderer, stickers, optional link cards, files | Preserve loads/scanning/FLOE/captions; tune original styling. S/P1 |
| Voice waveform/speed/transcript | O/H S27; historical speed S39 M | Waveform, playback speed and transcript in Timeline and Files. [Summary first, timed transcript on request](beeper-research/voice-synthesis.md#reading-a-voice-note). | Check VoiceOver and live playback on device. S/P1 |
| Voice summaries | Beeper parity L; required fork feature | Local Apple Intelligence paraphrases and checks proposals against the source. Chronological reductions handle long notes. [Synthetic evaluation](beeper-research/voice-synthesis.md). | Model quality varies by language, device and input. Verify live recognition separately. M/P1 |
| Edit/delete/copy/forward | O/H current menu/releases | Menu provider + TimelineInteractionHandler | Retain permissions/caption/full source/error feedback; no remove-for-all confusion. S/P1 |
| Select multiple/messages pins | O/M requested, precise Beeper scope varies | Ordered forwarding selection, pins banner/timeline | Preserve; bulk copy/delete need independent semantics, room favourite != message pin. M/P1 |
| Bookmarks/remove from Beeper | O/H S35, iOS4.4.4 | No published bookmark wire format or Beeper-only hide contract found. S42 and S43 show the two lists and the private message action. | Add an account-local ordered index and explicit jumps. Keep shared room pins and message redaction independent. M/P1 |
| In-chat search | O/H Chat Info Search S06 | Global result can focus event; FFI search has no scoped query | Complete room-scoped query, not filtering a single global page. L/P1/P2 |
| Bridge/system noise | O/H settings + releases | TimelineController collapse, state string builder, notice/redacted rows | Separate optional membership/deleted noise from security events. M/P1 |
| Disappearing messages | O/H expiry grouping; timer controls M | No interoperable timer settings; normal redaction/location expiry exist | Capability, units, authority, history; never a cosmetic timer. XL/P2/P3 |
| Haptics/spring animation | I for exact feel; publisher fixes O/M | Feedback primitives, live-row animation, Reduce Motion guards | Tune measured transitions, no animations on historical/cache refresh. M/P1 |

### Composer

| Item | Beeper evidence / confidence | Fork today: inspected code | Remaining gap / size / priority |
| --- | --- | --- | --- |
| Rounded compact input | O/H S06 | ComposerToolbar and MessageComposer use a rounded field, separate plus, and blue round send and voice controls. | Test hardware keyboards, IME and dictation with long input. S/P1 |
| Photos/camera/files/location/poll | O/H Photos/Camera/File; polls current, exact location menu M | RoomAttachmentPicker + feature-gated location/poll + coordinator uploads | Reuse routes; optional recent photos panel with limited/denied permissions. M/P1 |
| Paste/drag images/files | O/H S38 | MessageComposerTextField.paste, TimelineView drop, provider handler | Preserve one/many/HEIF/provider failures/focus. S/P1 |
| GIF/sticker/emoji pickers | O/H emoji completion + GIF search; iOS stickers M | Mention completion, reaction emoji picker; GIF/sticker display | Composer emoji completion first, provider/capability-backed GIF/sticker send later. M/L/P1/P2 |
| Mentions | O/H montage/releases | CompletionSuggestionService/toolbar: user/room/audience IDs | Style, local-name lookup, don't replace IDs with display names. S/P1 |
| Hold/tap record + pause/resume | O/H voice; pause exact Beeper iOS L | Tap to record, pause, scrub preview, resume, send or delete. The recording timer and waveform stack at accessibility sizes. | Hardware capture, VoiceOver seeking and hold-to-lock need separate checks. M/P1 |
| Draft persistence/preview/sync | O/H S03/S37 | ComposerDraftService SDK-local room/thread rich draft store | Local index and rows in place. Encrypted draft sync still needs a verified contract and cryptography. M/XL/P0/P1 |
| Send Later | O/H S09 iOS plus->Schedule | Immediate send only | Durable device schedule, relaunch/offline/missed state; device must run/online. L/P2 |
| Reply/edit banners | O/H S06/release | Composer headers reserve their own close control and wrap the title. | Keep editing and focus stable while traversing reply history. S/P1 |
| Return-to-send | O/H S02 default off; hardware separate | Return/Shift-Return/Escape/Cmd-Return handlers exist | Preference must cover plain/rich/soft/hardware input without breaking IME. M/P2 |

### Chat details and app

| Item | Beeper evidence / confidence | Fork today: inspected code | Remaining gap / size / priority |
| --- | --- | --- | --- |
| Reminders/snooze | O/H S11/S33; 'snooze until last' L | No chat reminder scheduler/store | Candidate formats below; cancellation/delivery/account scope. L/P2 |
| Incognito/typing privacy | O/H per-device S10; submenu S33 O/H, effect L | AccountSettings.sharePresence couples receipts/presence/typing; private receipts still alter read state | Independent local policy/typing, explicit read/reply semantics; no guessed per-chat sync. M/P2 |
| Participants/details | O/H S06/S38 | RoomDetailsScreen, member roles/list/pins/notifications | Calm shared action/detail layout, existing member search. M/P2 |
| Shared media/files/links | O/H S06/S04 search | MediaEventsTimelineScreen media/files; no links catalogue | Paginated links index; preserve voice in Files/FLOE viewer. M/L/P2 |
| Private names/photos | O/H S36 sync | LocalContactStore independent name/photo/reset, header/search overlays | Preserve local identities; Beeper shared store unknown. L/P2 |
| Backgrounds | O/H S02/S06 | ChatBackgroundStore scoped room/account, RoomScreen transparency | Contrast in both themes; preserve reset/reopen behavior. S/P1 |
| Network/account information | O/H S02/S04 | Beeper DM type/contact, Matrix account settings | Verified m.bridge network/receiver first; bridge status directory candidate. M/L/P2 |
| New chat via network/phone/username | O/H S12 | Matrix StartChat/UserDiscoveryService, no bridge contact creation | Provisioning/capability-backed network chooser/lookup, no unsupported fake send. XL/P2 |
| Notes to Self | L current iOS destination unverified | No special self-chat destination found | Research supported self-room and identity semantics before shortcut. M/P2 |
| Appearance/theme/text/icon | O/H S02 theme/wallpaper; accent/bubble options iOS L | System, light and dark with Dynamic Type and the existing Jelement icon. Shared action tokens use adaptive blue. Semantic success, warning, danger and identity colours remain. | User-selectable accent and bubble options have thin iOS evidence. M/P2 |
| Notifications/sounds/actions | O/H S15 | NotificationSettingsProxy/NSE content; UN reply/default/mark-read routes | Account-scoped local contact/network cache for NSE, per-chat sound contract. L/P2 |
| Privacy/app lock | M exact current Beeper layout | Existing AppLockService/settings/lock flow | Preserve security, integrate calm settings and device check. S/P2 |
| Accounts/status | O/H S22 multi-cloud | Root account add/switch, Matrix status; no external bridge directory | Don't confuse Matrix presence with bridge health. L/P2 |
| iPad columns/windows/keyboard | O/H S04/S22 | NavigationSplitCoordinator, detached rooms, Cmd-K, settings and composer shortcuts. A neutral chat prompt replaces the branded session detail placeholder. | Verify keyboard shortcuts, multiple windows and narrow/wide columns. M/P1 |
| Fast cached startup/scroll | O/M performance fixes; cache-first architecture I | Cached list states/SDK store, deferred providers, off-main summarization/cache | Profile large inbox/history, no per-row network, avoid stale rebuilds. M/P0 |
| Bridge login/management/Focus | O/H S02/S14 | No bridge provisioning/Focus workflow | Behind messaging, labels/OS API prerequisites. XL/P3 |

## State compatibility and storage

The [protocol report](beeper-research/state-protocols.md) pins primary source versions, fields/units/routes, independent candidates, uncertainties and a transport test matrix. These distinctions control implementation. No private Beeper account was accessed or mutated during research.

| State | Exact discoverable format | Delivery policy and unresolved points |
| --- | --- | --- |
| Favourite/Low Priority | Room `m.tag`: `{"tags":{"m.favourite":{"order":0.25},"m.lowpriority":{}}}`; tag presence membership, optional numerical order0–1. Existing SDK tag setters remove the opposite tag sequentially | Use SDK once, preserve unrelated tags. Standard tag rank does not prove Beeper drag rank. Never infer push policy from low priority |
| Beeper pin ordering | Corroborated independent client **global** `com.beeper.favourites_order`, `{"Inbox":[roomID,...]}` | No pinned Beeper/mautrix producer found. Do not upload guessed ranks. Stable local/source ordering until compatible adapter verified |
| Archive marker | Room `com.beeper.inbox.done`: `{"updated_ts":unixMS,"at_ts":unixMS,"at_order":optional signed64}` | Marker separate from effective folder. Live qualifying new message/reaction/manual-unread can resurface without ambient writes; exclude edits/state/redaction/backfill. Exact order-zero/equal/suborder precedence unresolved |
| Archive route | PUT `/_matrix/client/unstable/com.beeper.inbox/user/{userID}/rooms/{roomID}/inbox_state`, body `done:{at_delta?:milliseconds,at_order?:int64}`, optional `marked_unread:bool`, `read_markers` | Server samples time once, writes updated_ts and at_ts=now+delta. Omission leaves state; `done:{}` archives now, null does not unarchive. Fields written sequentially; partial success possible |
| Batch/restore | POST `/_matrix/client/unstable/com.beeper.inbox/batch_archive` with `room_ids:[...]`, same marker clock, per-room nontransactional. Generic v3 room accountdata PUT `{}` clears marker; corroborated client uses it to restore | Batch method is POST despite stale server docstring. No receipt/manual unread change. Empty restore semantics primary generic storage + corroborated client, hosted round-trip untested. Don't use a public archive receipt with different visibility |
| Manual unread/read | Room `m.marked_unread:{unread:bool}`; combined inbox route adds server `ts`. `m.fully_read:{event_id}`; `m.read` vs `m.read.private` receipts | SDK operations exist and clear manual unread as applicable. Mark unread preserves read position. Private receipts still change own read state. Incognito must gate incidental reads rather than merely switch receipt kind |
| Mute/timer | Room `com.beeper.mute:{muted_until:int64}`: negative forever,0/omitted unmute, positive Unix-ms deadline | Primary mautrix uses only with `com.beeper.account_data_mute`; otherwise room push-rule actions[]/delete. No guaranteed suspended-app expiry in fallback. Keep existing SDK notifications. Public versions lacks this flag, not proof route absent |
| Reminder | Corroborated room `com.beeper.chats.reminder:{remind_at_ms:int64,dismiss_on_incoming_message:bool}`, clear `{}`; one client adds remind_at_client | Backend fire/cancel, APNs and metadata ownership unverified. If local adapter implemented, explicitly device-only and account scoped; don't pretend sync |
| Snooze | Corroborated room `com.beeper.chats.snoozed:{snoozed_until_ms:int64}`, clear `{}` | Desktop API additionally projects userSnoozedAt. Raw field/last-used semantics unknown. Prefer isolated local abstraction until verified |
| Draft | Existing SDK state-store ComposerDraft(roomID,threadRoot), **local**. Corroborated shared room `com.beeper.draft`: clear revision/device_id/ts, contents[] of message content, optional send_room_id/send_later | Encrypted candidate uses SSSS secret `dev.zirco.msc4483.account_data.key`, encrypted ciphertext/iv/mac. Never upload plaintext as fallback. Tombstone revision+device_id without contents. Preserve rich/reply/edit/thread local drafts |
| Draft CAS | Primary generic accountdata supports `?com.beeper.expect_revision_id=...`,409 `COM.BEEPER.REVISION_ID_MISMATCH` with current_content | Crypto/hosted conflicts require tests; preserve local text on conflict. Missing/nonstring stored revision accepts expectation; don't equate local store with synced drafts |
| Labels | Corroborated private `m.space`, creation `com.beeper.label:true`, m.room.name, custom label.color{color_index}, label.icon{icon}, label.inbox_visibility{visibility}; muted state; m.space.child membership via[]/{} | Combined inbox/mute/ownership/deletion rules unverified. Preserve unknown data. Existing Matrix Spaces are not automatically labels |
| Merged chats | Corroborated private room type/create flag `com.beeper.union`, m.space.child members, name/avatar, derive_dm_sender_names{enabled:true} | Preserve actual member message IDs/network/receipts/routing. Default network per device documented. Parent deletion/conflicts/union precedence unverified |
| Custom names/photos/bookmarks | Product sync confirmed; exact primary storage not established | Keep current local contact override abstraction and existing message pins. Don't label either as Beeper shared customizations/bookmarks |
| Incognito | Documented **per-device** preference; row submenu observed | Local account/device preference abstraction. Per-chat override inheritance/clear behavior unknown; separate typing preference from presence/read sharing |
| Bridge metadata | Primary `m.bridge` / `uk.half-shot.bridge`: bridgebot, protocol{id,displayname,avatar_url?}, optional network/channel; channel.fi.mau.receiver optional login; room_type.v2 distinguishes dm/group_dm/space | Deduplicate equivalent legacy/modern events by provenance; protocol != account/workspace. Network-only badge on ambiguity, no personal remote identifiers for attribution |
| Bridge capabilities/status | Primary com.beeper.room_features flags/limits; support levels−2 reject,−1 drop,0 unsupported/fallback,1 partial,2 full. Provisioning whoami logins/network and bridge status types known | Hosted directory/global com.beeper.bridge_state wrapper only corroborated. Unknown != unsupported. External archive capability != Beeper inbox archive |
| Account inbox visibility | Corroborated global com.beeper.chat_list_rules visibility keys all/dmOnly/none with historical/versioned account keys | Key construction/precedence with archive/labels unverified. No guessed shared writes |

Beeper Desktop's local API supplies archive/read/unread/PATCH flags, reminders/snooze, labels/merge/account projections and sort keys. It is **loopback**, not a Matrix wire schema or an iPhone dependency. Pinned API and all candidate links are in the protocol report. Format adapters must isolate unknown shared schemas and permit replacement; local fallback must be honestly labelled. Known formats can be implemented with fixtures and real-device checks remaining, rather than treating missing account access as universal prohibition. A focused independent archive feasibility review is resolving the actual minimum slice.

## Architecture, performance and ownership

- Four provider roles: main Home (invites/knocks), alternate joined pickers, independent global search, static complete index (`.max` on every homeserver). Beeper classic lists use `.max`; normal main/alternate/search use100-item paging. Preserve this. A Home folder must not remove entries from static/search/picker indices. Local contact-name search ORs canonical-room IDs with SDK name search; keep original names searchable too.
- #31 limits the Low Priority exclusion to the main list and joined rooms. The complete index includes those chats for override-only searches, breadcrumbs, pickers and local filters. Tagged invitations and knocks remain visible.
- The summary provider serialises notification refreshes and SDK diffs. Regression coverage includes a reset arriving while rebuilding notification details. Home waits for a tag echo in the full index before offering an opposing write, with bounded recovery.
- Shared state belongs to one session service/reducer, not per-row tasks. Account scope by homeserver+user+room, preserve missing vs explicit empty, remove left rooms, reject cancelled generations, and atomically persist cursor with state/filter revision. Don't compare opaque sync tokens or device clocks as server revisions.
- #29 uses a [session-owned projection](beeper-research/archive-correctness.md) for archive markers and raw activity. Advance only from an SDK-processed anchor with projection coverage. Uncertain history keeps the last confirmed placement. Never compare preview dates to make this decision.
- Home uses a ScrollView and LazyVStack. #32 separates measured sparse visible IDs from page boundaries. #35 uses the native iOS 27 swipe container and a directional fallback on iOS 18.5–26. Test both paths, including RTL and gestures interrupted by a remote update.
- Shared fork tokens live in `ElementX/Sources/Other/SwiftUI/Style/JelementStyle.swift`. Keep Compound defaults for other controls. Critical scanning, verification and failure cues take precedence over the accent.
- Generated strings/mocks/preview registrations are regenerated after merges, never manually conflict-merged. Parent owns central Home/RoomSummary handoffs and shared Untranslated strings. No new networking in rows, no expensive whole-list work on every frame, no content/secret logging.

## Delivery sequence and status

| Slice | Owner / current status | Completion and verification gate |
| --- | --- | --- |
| Baseline/pilot | Done, merged PR25 | Verified both SDK slices, compile, direct simulator launch, selected contact test retry; startup stall remains recorded |
| Source/code research | Done, audit merged PR26; synthesis merged PR27 | Current iPhone/iPad/images/help/releases and primary protocols + independent corrections; no live account writes |
| Priority/read/pin foundation | [#31](https://github.com/Joshua-Wilcox/jelement-w/pull/31) merged `9b39692c9`, head `18ff00667` | Includes full-index/override fixes, tag-echo gating and retained invites/knocks. 93 tests in 8 combined suites passed on the phone source branch including pin preferences. Original light UI round-trip passed. Accessibility clips names on baseline. |
| Conversation | [#28](https://github.com/Joshua-Wilcox/jelement-w/pull/28) merged `d5dc169eb`, head `7c9af642b` | 165 combined tests in 10 suites passed. [Three simulator captures and limitations](beeper-research/conversation-review.md). No matching 27.2 golden runtime. |
| Bridge warnings | [Diagnosis](beeper-research/sender-device-diagnosis.md) integrated `c5fbd47fd` | The upstream mautrix FAQ explains this exact warning for a shared bridge encryption device. The Rust SDK detects different users. A specific account attribution needs a bridged/native comparison. Trust checks unchanged. |
| Archive | [#29](https://github.com/Joshua-Wilcox/jelement-w/pull/29) merged `6402c9a33`, head `091329cd0` | Fixed initial replay and bounded reconciliation starvation. [Evidence and limitations](beeper-research/archive-correctness.md). Two local runs of 260 tests in 13 suites passed. Home reads the service. Hosted round trips remain open. |
| Draft index | [#30](https://github.com/Joshua-Wilcox/jelement-w/pull/30) merged `50270a7b8`, head `6f98d876d` | 165 tests in six suites passed, repeated within #29. [Competing-window ownership](beeper-research/draft-correctness.md). Per-session conflict recovery holds only the latest losing plain text per scope. |
| Home and pins | [#32](https://github.com/Joshua-Wilcox/jelement-w/pull/32) merged `86c670a46`, head `2c7e34a95` | [Pin acceptance and screenshots](beeper-research/pin-review.md). 238 unit tests and five UI tests passed. Preferences shipped with #35. |
| Folders and Menu | [#33](https://github.com/Joshua-Wilcox/jelement-w/pull/33) merged `57485571d`, head `a9bdb629d` | [Acceptance, fixtures and screenshots](beeper-research/folders-review.md). 276 tests, four iPhone UI flows, then two repeated flows and a dedicated iPad sidebar test after independent review. One iPhone cold-launch timeout before increasing the initial wait. |
| Labels | Included in Folders and Menu | Picker and editor with protected storage recovery, stale edit reload and explicit membership checks. The simulator created and opened a label, including a separate fixture with a Low Priority member. |
| Inbox controls | [#35](https://github.com/Joshua-Wilcox/jelement-w/pull/35) merged `3ec5b222e`, head `5e578302e` | [Swipe tests and screenshots](beeper-research/swipe-review.md) cover 371 tests in 27 suites and four iPhone flows including tap-to-confirm, full swipe, mute and folder restore. Hardware and older OS checks remain. |
| Voice synthesis | [#42](https://github.com/Joshua-Wilcox/jelement-w/pull/42) merged `d617d45f7`, head `d6df91b7d` | [On-device evaluation](beeper-research/voice-synthesis.md). 564 cases in 39 suites, two UI tests. 21 tuning examples and eight new synthetic notes passed the live Mac keyword checks. Real recordings still need device assessment. |
| Voice summary presentation | [#43](https://github.com/Joshua-Wilcox/jelement-w/pull/43) merged `8fdae0280`, head `9cccc6d8b` | [Summary-first layout and checks](beeper-research/voice-synthesis.md#reading-a-voice-note). 564 cases and four UI flows, disclosure repeated in dark and large type. |
| Video posters | Ready for integration | [Native first frames, remote posters and evidence](beeper-research/video-posters.md). SDK helper 18, Rust 39 and iOS 675 tests passed. Both slices verified. Covered reveal passed three appearances and generated accessibility audits passed. |
| Networks | [#34](https://github.com/Joshua-Wilcox/jelement-w/pull/34) merged `49518a050`, head `16156221c` | [Bridge identity and limitations](beeper-research/bridge-network.md). 291 unit tests across 23 suites, plus network intersection, menu and pin-order UI flows. The screenshots cover light, dark and large text. No inferred accounts. |
| Reply history | [#41](https://github.com/Joshua-Wilcox/jelement-w/pull/41) merged `c19516766`, head `969fb7468` | [Screenshots and checks](beeper-research/reply-history.md). 526 cases in 38 suites and four UI runs. Edits and known redactions survive focus jumps while replying. Raw off-window events show sender and time. Main-room traversal stops at threaded messages. |
| Composer polish | [#36](https://github.com/Joshua-Wilcox/jelement-w/pull/36) merged `131a51086`, head `f8a71fddb` | [Composer and iPad acceptance](beeper-research/appearance-review.md). 475 tests three times. Direct initial scrubbing and explicit send isolation passed in all three iPhone variants. |
| Unanswered | [#37](https://github.com/Joshua-Wilcox/jelement-w/pull/37) merged `eef5aabfc`, head `aa20c1f19` | [Evidence](beeper-research/unanswered.md). 483 cases in 34 suites, four light UI flows and Unanswered in dark and accessibility text. Real bridge peers still need device confirmation. |
| Chat header | [#40](https://github.com/Joshua-Wilcox/jelement-w/pull/40) merged `e252a3692`, head `6c04137d6` | [Room title, pin navigation and focus](beeper-research/room-header.md). 514 unit cases in 37 suites, three pin runs plus profile and contact checks. |
| Remember selections | [#38](https://github.com/Joshua-Wilcox/jelement-w/pull/38) merged `be8089a01`, head `4d4d95944` | [Acceptance](beeper-research/inbox-restoration.md). 494 cases in 34 suites and three UI cases. Checked light, dark and large text. |
| Select Chats | [#39](https://github.com/Joshua-Wilcox/jelement-w/pull/39) merged `f68f654f9`, head `26fa19171` | [Evidence](beeper-research/select-chats.md). 508 unit cases in 36 suites and seven UI runs. Includes a fix for dynamic colour resolution off the main actor. |
| Visible typing | In development | SDK listeners scoped to the measured viewport, with expiry and privacy gating. |
| Local room search | In development | Rust candidate has joined-room filtering before pagination. Sixteen search tests passed, including cancellation, missing results and revocation. Swift integration pending. |
| Chat Info | In development | Ground the header, actions, labels, media and members in S42. Preserve profile overrides, wallpaper, pins and trust cues. |
| Bookmarks | In development | S35 and S42 confirm private sync, long press, Search and Chat Info. No public schema found. Keep IDs and save time on this device, display only current previews, and open originals on request. |
| Search/details/settings | Then P2 | Complete scoped search/API gaps, coherent details/local features, privacy/notification improvements as supported |
| Reminders/merge/send later | P2/P3, not started | Independent verified adapters and durable delivery semantics; no decorative stubs |
| Integration/final PR | Parent, pending | Fresh reviews of risky changes, regenerate/build/test/render combined result, final integration->origin/develop PR **left unmerged** |

### Verification recipe and evidence

[Pilot recipe](beeper-research/worktree-pilot.md) contains commands and cache paths. Parent initially verified root local SDK both slices. A fresh T3 child may have a real clean nested SDK directory rather than the warmed package: check its own CONTRIBUTING/status, preserve it with a task-owned move, link root warmed SDK with prepare_sdk.py, verify, generate XcodeGen; restore the preserved nested checkout before handback. Use the verified SDK. Rebuild both slices in a separate checkout only when a reviewed SDK patch changes. A stock package lacks the fork APIs. `swift run tools setup-project` unnecessarily invokes installers here.

Serial delivery uses `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/{DerivedData,SourcePackages,PackageCache}` with distinct result/log paths, rather than copying per child. Device UUID **D2CEFA79-0F69-42BD-BC48-67E730AD0D29**, iPhone17/iOS27.0. Build jobs4, parallel testing NO. Only slot owner may build/install/boot/modify this simulator. Golden preview snapshots expect27.2; host27.0 cannot establish golden parity. Existing `/private/tmp/jelement-upstream-build` is pre-existing and must not be deleted.

For every visible slice: direct mock fixture in light/dark and accessibility text size, inspect actual rendered content, compare screenshot-backed hierarchy above, exercise key actions, record paths and real logic tests. Parent's early `/private/tmp/beeper-baseline-visuals.ppuz50ek` capture loop used 1.5 s after launch and produced blank statusbar-only images; **invalid evidence**, do not count those twelve captures as UI validation. Use deterministic readiness/bounded content wait. Pilot's original inbox screenshot is valid. Add TestablePreview main states, labels/hit targets/Reduce Motion, fixture cases for errors/unknown metadata/grouping/overflow and large lists. Avoid tests that just assert colour constants.

Use actual SDK-provider mocks for independent search/paging/static-index cases; simplified smoke adapters alone cannot prove them. Test read/tag/mute error and partial writes; stale sync after local write; two accounts; no per-row requests; backfill/edits/reaction/manual-unread archive classification; viewport/source mapping at sparse pages and normal 100-room page boundaries. Fresh independent reviewer sees diff+brief, not author's reasoning. Parent fixes small findings.

## Decisions log

- 12 December. Select individual chats deliberately, including pins. Confirm multi-chat remote actions and stop at the first failure. Never send a receipt to clear a manual mark alone. Recheck membership after suspension. A partial write cannot be rolled back safely.
- 12 December. Persist the chosen inbox scope per account. Suspend temporarily unavailable filters until they become available or the user chooses a new scope. Treat search and native Matrix Spaces as temporary. Beeper Spaces and Matrix Spaces have different meanings.
- 12 December. Unanswered is a separate filter from Unread. Use observable direction, writable peer membership and the full index. Keep unread dots independent of this classification. A label read failure takes precedence over a filter empty state.
- 12 December. Use a full swipe to mark read or unread on the leading edge. The trailing action archives or restores a chat on the Beeper session. Matrix sessions without the archive service use pin or unpin there. Both edges, full swipe, pin layout and network badges use local device preferences. Preserve the stored choice when switching accounts or disabling Low Priority.
- 12 December. Use the advertised protocol ID only when matching bridge metadata agrees. Hide ambiguous badges. The globe scopes the current folder. Selecting another folder clears the network and the title always names the folder. Manual marks, mute policy and the all-activity preference determine which dots appear in the indexed unread results.
- 12 December. Separate the space browser subscription from Menu. Dismiss it before releasing a selected detail pane to prevent a second dismissal during navigation. Archive displays a loading or unresolved state when evidence is missing. Retry protected label reads from the title or Menu.

- 12 December. The avatar still opens settings. Use the title menu for quick switches and the second tab for labels, direct filters, Spaces and settings. Explicit custom labels and Drafts use the complete index, including Low Priority and archived chats. Inbox excludes confirmed archive membership. Keep invites and knocks visible. Archive and manual-unread failures retain the last confirmed state and report partial success separately.
- 12 December. Local labels live in `InboxLabels.plist` in session data. A protected atomic file holds a UUID, name, icon, colour and a set of room IDs per label. An editor cannot overwrite a changed or unreadable file. Existing missing members survive partial sync. Toggling only changes the label, never the room membership. Data stays on this installation and follows the local session lifetime.
- 12 December. [#32 checks](https://github.com/Joshua-Wilcox/jelement-w/pull/32/checks) reached a package resolution error on the ordinary runner and a missing checkout token on Enterprise. The authoritative local runs use the patched SDK and mock data. Do not count these runs as green hosted checks.

| Date | Decision and reason |
| --- | --- |
| 12 Dec | Restart authorised. Verified origin has four open programme PRs only. Keep a single Xcode slot with isolated T3 code work and independent reviews. The runner lacks the local SDK and Enterprise secrets. Use recorded local results without claiming hosted success. |
| 11 Dec | Required maintenance HEAD is the base, not origin/develop; preserve all14 commits and leave integration PR for user |
| 11 Dec | Research/pilot independent work parallel; user correctly challenged idle waiting. One building child, active parent integration/review/research alongside it |
| 11 Dec | Existing codex remote ideas all ancestors of baseline; no reimplementation. Copilot low-priority commit a4883e2a5 inspected, useful shape only; don't import old generated mocks or redundant opposite-tag writes |
| 11 Dec | Independent review corrected iPad, bookmarks, swipe reply, synced private photos, filters, menu and release attribution before scope decisions |
| 11 Dec | Tail-less rounded bubbles match inspected stills; accessible original dark theme inferred. Preserve all existing gestures/fork voice features |
| 11 Dec | Low-priority membership and notification policy remain separate; do not clobber existing mute/custom push rules |
| 11 Dec | Unknown protocols isolated/local and honestly labelled; Desktop API fields are not room account-data contracts |
| 11 Dec | Public capability absence is uncertainty, not proof of unavailable routes. Archive feasibility review challenges unnecessary account-verification gates |
| 11 Dec | Claude Bedrock403 replaced with explicitly chosen Codex reviewer; record provider failure instead of claiming its review occurred |
| 11 Dec | Reuse program build caches serially because disk is nearly full. Invalid fast-launch screenshots rejected |

- The new voice path uses on-device Foundation Models only. Evaluation and failure limits are in [voice synthesis](beeper-research/voice-synthesis.md). No change to signing or entitlements.
- A repeat audit of the [public Desktop API](https://github.com/beeper/desktop-api-go/blob/0caa2fc01fb1208d3ec234398b0e8d9e72d3fb67/chat.go) and [CLI](https://github.com/beeper/cli/tree/c38b214aaf7fa79f52fcf7ea7570e961bd2490fc) still did not establish a shared pin-order or writable label contract. Favourite membership syncs. Reordering and label edits remain local.

## On-device checks, user-only inputs and remaining risks

No credential is currently required for independent implementation. Keep unanswered questions here and continue unrelated work.

- Validate archive/pin/priority/read/mute **both directions** alongside Beeper apps, including sent/received/reaction/manual-unread returns, backfill, equal/zero/missing order, explicit restore and errors. Confirm current hosted feature behavior; public versions alone insufficient.
- Check ordinary muted messages, intentional mentions, replies and calls on WhatsApp/Signal/Telegram/etc separately; Silent vs mute, timed expiry, notification counts and native receipt/delivered semantics vary by network.
- Confirm incognito global/row submenu inheritance, explicit read/reply effects, typing-off expiry and read-on-preview privacy. A private receipt is not 'remain unread'.
- Select a pin and a chat in a test label. Confirm Archive and Unarchive from the other client, compare both receipt modes and interrupt a batch. Verify VoiceOver selection, cancellation, and switching tabs on iPad.
- Select a label and network, quit and reopen, then switch accounts. Verify the original account recovers its selection after sync and that a deliberate return to Inbox clears it.
- For Unanswered, compare an incoming DM before and after reading it, a sent reply, a reaction, a failed send, a service event and a chat with yourself across iOS and this fork. Test known bridged peers and group membership changes.
- Exercise real FLOE thumbnails/full media and ordinary Matrix media, voice transcription/model availability/summary boundaries, record pause->resume->preview->send/delete, permission failures and earpiece routing.
- Check local names/photos reset independently, original/override searches across excluded folders, backgrounds/contrast/relaunch and account isolation; no claim of synced custom override until adapter exists.
- Validate swipes/vertical scroll/back navigation/RTL/VoiceOver/reduced motion, large text, iPad narrow/wide columns, split selection, detached windows and keyboard shortcuts. Exact Beeper dark palette/menu timing/haptics remain uncertain.
- Evaluate thousands of rooms/long histories/offline cache start, background/resume/second-device updates, battery and scrolling. Simulator fixtures are synthetic, not a real Beeper performance benchmark.
- CI secrets/runner configuration remain outside product implementation; record normal Tests package-resolution failure and unavailable Enterprise/Codecov tokens. No credentials in logs or documents.
- Unknown shared bookmark/customization/reminder/draft/label/merge semantics and bridged new-chat APIs remain work, not shipped parity. Send Later requires originating device running/online; no silent background-delivery promise.

## Historical phone checkpoint — 11 December 2026

The user explicitly paused wider delivery. No new agents or features are authorized until resumed. All delegates stopped; completed archive/draft repair commits are preserved. The final relation-classification research was interrupted cleanly with no uncommitted work.

| Work | Exact preserved head | Status |
| --- | --- | --- |
| PR28, t3/conversation-appearance | bc969795f6d6d3eb111414fb3ce634475df51e3c | Open; compact bubbles/reactions and parent review fixes included in phone branch |
| PR29, t3/beeper-archive-projection | e727ec32f136202748a98a92010e33c6a9d5d6fb | HELD, not merged; fresh review still has placement/retry/encrypted-classification defects |
| PR30, t3/local-draft-preview-index | dce01b609d909d3630452dbe72b9b174e5d659e8 | HELD, not merged; cross-window identical retyping, repeated restoration invalidation and cancelled voice-reply persistence remain |
| PR31, t3/inbox-low-priority-actions | 234b4e3c309ef4d3e59403a2c74c7909b4fdb4e3 | Open; original foundation passed58 focused unit tests and2 light UI cases |
| beeper-ux/inbox-foundation-review-base | 7fdfe087c1a201c0390ed2c21a5ee6c030e29032 | Parent tag-echo/invite/knock repairs preserved on origin; included in phone branch |
| beeper-ux/inbox-presentation | 11c3557b2f4690d54c586a9988b85ca54251aa79 | Phone checkpoint; includes PR28+PR31+7fd repairs and the test-macro correction; no PR29/30 |

All four PRs have failing hosted Tests/Enterprise checks from the known missing runner SDK and credentials. No green remote CI claim. The first combined simulator app compiled, but its unit-test build stopped on the new key-path #expect diagnostic, now corrected to a closure. The new parent repairs have not received a passing combined unit run. Dark/large Home rendered; dark/AX interactive startup stalled. Golden snapshots require27.2.

Useful scratch and evidence are committed on origin/beeper-ux/inbox-presentation under docs/beeper-research/paused-wip: unintegrated swipe prototypes (.swift.txt, outside app targets), public reference images/metadata,58-test summary and synthetic Home screenshots, plus exact held-review findings. No swipe/grid/draft/archive feature should be inferred from saved prototypes or unreachable preview components. Treat all /private/tmp caches and full build logs as disposable on reboot. The local .sdk-build/matrix-rust-sdk is unchanged and both native slices verified. Signing/team/bundle IDs/entitlements unchanged.

### Historical resume instructions (superseded 12 December)

1. Fetch origin and read this pause section plus the saved held-review-findings.md from origin/beeper-ux/inbox-presentation. Check actual branch/PR heads before editing.
2. Keep PR29/30 held. Resolve the six archive and three draft re-check cases with deterministic tests, then build/test before merge. Relation-aware SDK classification research is incomplete; no Rust change has been made.
3. For inbox work, start from origin/beeper-ux/inbox-presentation; it contains7fd and the #expect closure correction. Run XcodeGen and regenerate Sourcery/SwiftGen after stacking. Finish focused unit and runtime checks before publishing the remaining presentation work.
4. Restore build caches if absent: follow worktree-pilot.md, link/verify the persistent local FLOE SDK, then regenerate the project. Reuse one build slot. Do not assume /private/tmp products still exist.
5. Resume the broader goal only on user instruction. Never merge develop or push upstream; integration currently contains research only, and held features remain excluded.

### Phone delivery verified

`ElementX`, Debug, iOS device build succeeded at phone branch commit11c3557b2f4690d54c586a9988b85ca54251aa79 using the verified local FLOE device slice and unchanged signing. Installed successfully on Josh’s iPhone15ProMax, bundle com.joshwilcox.elementx. The retry used the program DerivedData/SourcePackages after the older cache failed stale YbridOgg/YbridOpus module resolution. App launch was requested without console capture. All simulators were shut down. Device build success is not a claim of live cross-client behavior or a passing combined unit run.

Checked-out branch for Xcode Cmd+R is beeper-ux/inbox-presentation. Visible changes: blue/neutral compact tail-free conversation bubbles, wrapping reactions/larger targets, Low Priority filter/context actions and failure-aware inbox read/favourite operations with7fd tag confirmation fixes. The unintegrated pin grid, swipe preferences, archive and draft previews are not reachable delivered features.

Launch result: installation succeeded, but automatic launch was denied because the iPhone was locked. Unlock the iPhone and open the existing custom-icon app. No phone passcode was requested or entered. Final workspace is clean on the phone branch; no simulator is booted.
