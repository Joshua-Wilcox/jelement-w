# Beeper experience parity

Living research, delivery plan and handover for this personal Element X fork. Last updated: 11 December 2026. Product implementation has **not started**; the baseline pilot and research gates come first.

## Objective and boundaries

Make everyday messaging feel close to current Beeper iOS, with original code and assets. Prefer the experience over upstream merge convenience. Keep FLOE media, the verified local Rust SDK, transcription and summaries, recording pause/resume, per-chat backgrounds, local contact overrides, bridge DM presentation and the custom icon.

All branches and PRs belong to **Joshua-Wilcox/jelement-w**, remote `origin`. Never push to `upstream`, force-push, rewrite history, delete pre-existing branches, or merge `develop`. Preserve signing, bundle identifiers and entitlements unless a concrete feature needs a change. Never log user content or secrets. Bridge connection management is a late stretch goal.

## Resume here

1. Read this document, root `AGENTS.md`, recursive `.gitmodules` and available submodule contribution instructions. The only registered submodule is uninitialised `Enterprise`; no contribution file is available there.
2. Read `.agents/skills/tests/SKILL.md` before any test work and the concurrency skill for Swift concurrency work. No Xcode MCP tools or Apple UI skills are exposed in the initial session; use CLI tools for the unattended run without changing project configuration outside XcodeGen sources.
3. Check actual Git state and T3 delegate completion messages. Do not poll running delegates. Parent owns integration, shared files and generated-file regeneration. Children must use T3 `delegate_task` worktree isolation, never shell-created worktrees.
4. Run independent research, code audit and parent integration work in parallel. The pilot gates **build-dependent implementation**, not independent research. Complete research and the code audit before product implementation. At most **one child builds** at a time initially; research and review run alongside it.
5. Land foundations before dependent features. Review substantial/risky diffs independently. For visible changes, require simulator fixture screenshots in light, dark and large Dynamic Type, plus logic checks and accessibility review; a compiler pass is insufficient.

### Baseline and program state

| Item | Verified state |
| --- | --- |
| Starting branch | `maintenance/beeper-media-compatibility` |
| Required base HEAD | `fc4e64a8f132b2b7283094c818635a000603162b` |
| Baseline relative to `origin/develop` | 14 commits ahead, initially clean checkout |
| Maintenance PR | None open, checked with fork-explicit GitHub query on 11 December |
| Integration branch | `beeper-ux/integration`, created at the required base; no tracking of `develop` |
| SDK | `matrix-rust-components-swift -> .sdk-build/matrix-rust-sdk`, pinned HEAD `058d6ce64b4cfa815fc7e4074392243108f5e5a3`; deliberately dirty with tracked FLOE patches |
| SDK verification | `prepare_sdk.py verify` passed, both `ios-arm64-simulator` and `ios-arm64` slices |
| Available providers | Codex, Claude, Grok Build and OpenCode reported callable. Antigravity unauthenticated; fx/Kiro/Muse/Pi disabled. No failed provider selection yet. |
| Pilot | Complete: Codex `gpt-6.2-sol`, high reasoning; [report](beeper-research/worktree-pilot.md), merged [PR #25](https://github.com/Joshua-Wilcox/jelement-w/pull/25) |

Pilot task ID: `node:delegated-task:command%3Amcp%3Af20d6f7b-2992-4c84-adff-00692a6c95cd%3Adelegate-task%3A9c70f0b4-6acf-4700-b4d8-ca6e0f2e62b0`, complete. Branch `t3/beeper-worktree-pilot`, report commit `0247a9b7c`, integration merge `065850eaf`. Parent independently read the build log, passing XCTest summary and rendered screenshot. Build took 415.61 seconds; direct mock launch succeeded on iPhone 17/iOS 27.0. One local-contact XCTest passed on retry; the first invocation stalled before any case ran. No dark/large-text or product-change validation is claimed by this pilot.

## Evidence rules and references

**Observed** means visible in an inspected screenshot/video frame or explicit primary-source text; it does not mean tested on a real Beeper account. **Inferred** identifies a design conclusion or likely implementation, never a confirmed protocol. Confidence: high = current, direct primary evidence; medium = explicit but older/platform-ambiguous evidence; low = unconfirmed hypothesis. SDK/code facts use the current checkout. Public source access date: 11 December 2026.

| ID | Source and date | Use and limitations |
| --- | --- | --- |
| S01 | [Beeper iOS inbox guide](https://help.beeper.com/en_US/ios/beeper-ios-managing-your-inbox) | Explicit behaviour; some linked GIFs date from December 2024, so not a reliable current layout reference. |
| S02 | [Beeper iOS settings guide](https://help.beeper.com/en_US/ios/beeper-ios-app-settings) | Current text includes expanded swipe choices and return-to-send. Linked Preferences screenshot is dated 7 December 2026. |
| S03 | [Cross-platform inbox guide](https://help.beeper.com/inbox-tips-and-tricks-all-apps-guide) | Cross-check iOS-specific bulk actions, labels and text-draft sync. Platform qualifiers matter. |
| S04 | [App Store listing](https://apps.apple.com/us/app/beeper-every-chat-in-one-app/id6499013100), refreshed 7 December 2026 | iTunes lookup independently reports version **4.5.5**, release timestamp `2026-12-07T21:30:21Z`. Marketing images demonstrate layouts, not interaction timing. |
| S05 | [iOS 4.5.5 changelog](https://www.beeper.com/changelog/ios/4.5.5-39037), 7 December 2026 | Current reference release; translation action and several timeline/voice fixes. |
| S06 | [June iOS redesign](https://blog.beeper.com/2026/06/23/beeper-june/), 23 June 2026 | [Inspected UI montage](https://blog.beeper.com/wp-content/uploads/2026/06/ios-ux.png): chat density, header, composer, media panel and bulk actions. |
| S07 | [2026 blog archive](https://blog.beeper.com/2026/) | Finds dated posts on labels/merging, request folders, sounds and other additions; cite individual posts in final inventory where available. |
| S08 | [Beeper server account-data implementation](https://github.com/beeper/synapse/blob/41717268d184439e375ff783c1379eb27231dc1e/synapse/rest/client/account_data.py#L323), pinned source | Primary evidence for archive writes, explicit unread and batch archive; does not prove client-side folder classification. Read with fork-explicit GitHub API when web fetch failed. |
| S09 | [Send Later guide](https://help.beeper.com/beeper-plus/send-later-getting-started-guide) | iOS uses plus then Schedule; pending schedule is device-local and requires that device connected/running. Android long-press-send is not iOS proof. |
| S10 | [Incognito guide](https://help.beeper.com/en_US/beeper-plus/incognito-mode-getting-started-guide) | Settings are per device; explicit read/reply syncs. Typing setting is separate. No current evidence for per-chat iOS incognito. |
| S11 | [Chat Reminders guide](https://help.beeper.com/beeper-plus/chat-reminders-getting-started-guide) | Cross-device reminder, optional archive, reply-sensitive versus regardless behaviour. Matrix wire schema still unknown. |
| S12 | [Start a New Chat on iOS](https://help.beeper.com/en_US/ios/beeper-ios-start-a-new-chat) | Name/number lookup followed by available-network selection; network capability restrictions apply. |
| S13 | [Getting Started on iOS](https://help.beeper.com/en_US/ios/beeper-mobile-getting-started-guide) | Explicit confirmation that swiping left in a conversation reveals timestamps. |
| S14 | [Focus modes and Labels](https://help.beeper.com/en_US/ios/beeper-ios-using-focus-modes-with-beeper) | Additional missing feature: label-based Focus Filters on iPhone/iPad. P3 after core messaging. |
| S15 | [Per-chat notification sounds](https://help.beeper.com/en_US/ios/how-do-i-set-a-notification-sound-for-a-chat-on-beeper-ios) | Silent retains notification/count; differs from mute. Merged chat has one sound. |
| S16 | [Translate on iOS](https://help.beeper.com/en_US/ios/how-to-translate-a-message-on-beeper-ios) | Additional current feature: Apple translation sheet for selectable message text/captions, from 4.5.5. |
| S17 | [mautrix account-data types](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/accountdata.go) and [event names](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/type.go) | Primary confirmation of favourite/low-priority tag names and order, explicit-unread content, and `com.beeper.mute` milliseconds/forever semantics. |
| S18 | [mautrix mute implementation](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/matrix/intent.go#L810) and [feature flags](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/versions.go) | Prefer account-data mute only when advertised; otherwise room push-rule fallback. Do not equate a tag with a notification policy. |
| S19 | [Public homeserver capabilities](https://matrix.beeper.com/_matrix/client/versions), unauthenticated HTTP 200 at `2026-12-11T10:14:54Z` | Reports Matrix through v1.17 and only `com.beeper.msc4169`, `com.beeper.msc4446` among Beeper flags. Does **not** advertise `com.beeper.inbox_state` or `com.beeper.account_data_mute`. Absence does not prove a route unavailable; no account write was attempted. Raw public response in reference scratch directory. |

Public reference images were downloaded outside the app at `/private/tmp/beeper-parity-references/`: seven `appstore-iphone-N.jpg` images, seven `appstore-ipad-N.jpg` images, `ios-ux-june-2026.png`, `preferences-2026-12.png`, and source metadata `itunes.json`. These are research-only, not assets to ship. Parent visually inspected all fourteen App Store images and both primary-source UI images. The iPad URLs were present in the original iTunes response and were missed by the first UI research pass; the parent closed this evidence gap independently.

### Current visual observations

- App Store image 2: small Inbox title with dropdown, compose control at top right, **three-column/two-row grid of pinned avatars**, then rows with contact avatar, small network badge, bold name, grey two-line preview, trailing timestamp and count. Group previews include a sender prefix. Muted counts use grey; active unread counts use the accent. (Observed, high; S04.)
- Image 6: account/folder selector includes Inbox, Archive, Reminders, Send Later, Low Priority and individual network accounts. Labels have an icon/colour editor (image 5). Image 7 is a desktop reference and shows a blue draft prefix; do not silently call that iOS proof. (Observed, high for visible platforms; S04.)
- Conversation image 3 and S06: blue outgoing and pale-grey incoming bubbles, generous rounded corners, compact gaps, reactions overlapping a bubble edge, centred contact header. **No visible bubble tails in these examples**; the user's tail hypothesis remains unconfirmed. S06 shows sender names and avatars for group messages and separate read text below a group. (Observed, high.)
- S06 composer: separate circular plus control, a rounded text capsule, waveform/record control, send arrow when text is present, and a compact emoji suggestion strip above the keyboard. Media panel shows recent thumbnails and labelled photo/camera/file actions. (Observed, high.)
- S02 Preferences screenshot: minimal/count inbox modes, show/colour network icons, bridge labels, system/light/dark themes, chat wallpaper, optional member-name-change display and optional hiding of deleted messages. (Observed, high.)
- iPad gallery image 2: **three columns** for Spaces/accounts, Inbox/pins/rows and the conversation. Image 3 also shows a two-column state with network-switch popover and full-width keyboard. Image 5 shows label membership and icon/colour editing sheets. Image 6 shows an account choice popover. Image 7 combines Desktop (left) and iPad (right); the iPad list itself visibly has a blue Draft prefix. The iPhone gallery's image 7 remains Desktop-only. (Observed, high; S04 and its `ipadScreenshotUrls`.)
- iPad conversation headers are compact horizontal controls with contact name/avatar, expansion control, ellipsis and a search field; they differ from the large centred iPhone contact treatment. Do not impose the iPhone header on wide layouts. (Observed, high; iPad images 2–3.)

### Conflicting or incomplete evidence

- S01 says iOS has no dedicated Drafts folder, but current App Store iPhone image 4 visibly offers a Drafts search shortcut. Record that shortcut as observed and the blanket exclusion as likely stale; do not repeat the exclusion as current fact.
- Older subscription FAQ text limits cloud accounts to one per network; October 2026 blog/current listing explicitly advertise multiple cloud accounts. Use the newer dated evidence for capability planning.
- Mute descriptions vary between suppressing all notifications and allowing mentions/replies. Implement no assumed Beeper notification policy without checking current bridge/server rules and document live verification needs.
- Public marketing images cannot establish transition timing, context-menu blur, haptics, VoiceOver behaviour or large-text layout. Those require additional visual sources or explicit uncertainty.
- Current cross-platform inbox guide S03 explicitly expands archive return to received **or sent** messages, reactions and manual unread. The narrower older iOS paragraph is incomplete; implementation must investigate the full activity rule. S03's Unread/Drafts/Unanswered/Groups list appears under a Desktop heading, so it cannot alone establish every filter on iOS.
- Missing exact Beeper visuals are not a reason to remove useful existing fork behaviour or block a complete accessible original implementation of a confirmed capability. Preserve swipe reply and fork-only voice features regardless of whether their Beeper equivalents were visually confirmed.

### Existing remote ideas reviewed

All six `origin/codex/*` branches (bridge DMs, sliding sync, icon, contact overrides, backgrounds and voice summaries) are already ancestors of the required baseline. No duplicate implementation is needed.

`origin/copilot/add-low-priority-context-menu-action` has one unmerged commit, `a4883e2a5`. Its diff was inspected: it propagates `isLowPriority`, wraps `setIsLowPriority`, and adds a home context action, but does not implement archive, network badges, a pin grid or Beeper mute policy. It also manually removes opposite tags despite the pinned Rust SDK already doing that in `Room::set_is_favourite`/`set_is_low_priority`. Adapt the useful shape after research; do not merge its old generated mocks or introduce redundant tag writes and log-only failures.

## Inventory and fork gap audit

Sizes: S = small contained change, M = several related layers, L = substantial service/UI work, XL = new protocol or major architecture. Priorities: P0 daily inbox, P1 conversation/composer, P2 search/details/settings, P3 stretch. This table is preliminary until research and the code audit finish. An unchecked hypothesis is not a promised implementation.

| Item | Beeper evidence / confidence | Fork today: inspected code | Gap / size / priority |
| --- | --- | --- | --- |
| Unified list and bridge DMs | S04 / high | `ClientProxy` classic sync for matrix.beeper.com; `BeeperRoomMetadata` classifies bridge DMs; `RoomSummary` applies contact overrides | Preserve classifications and contact identity; add verified network metadata. M / P0 |
| Network/avatar badge | S04 image 2; S02 / high | `HomeScreenRoomCell.avatar` renders `RoomAvatarImage` only; metadata currently keeps bridgebot and room type, not protocol/account | Extend metadata and small original badge component. M / P0 |
| Archive and new-activity return | S01, S03 / high for documented behaviour: sent/received messages, reactions and explicit unread | Home actions/model have read/favourite only; no archive field in `RoomSummary` | Research wire format/activity ordering first, then synced inbox/archive model and actions. L / P0 |
| Pins | S01 and S04 / high | `isFavourite` mapped to SDK and a filter; room context menu favourites; no pinned avatar grid | Keep `m.favourite` compatibility, add top section with accessible compact states. M / P0 |
| Low priority | S01, S03 / high | Filter exists in `RoomListFilterModels`; SDK `.nonLowPriority` default; context-menu write is only on remote idea branch | Review existing branch, add write plus correct notification policy. M / P0 |
| Read/unread | S01 / high | Home context menu and view-model operations already exist; unread/mentions filters exist | Add swipes and coherent row treatment without breaking explicit unread. M / P0 |
| Swipe preferences | S02 / high | No swipe actions in inspected `HomeScreenRoomList` | Configurable leading/trailing actions, error presentation in VM. M / P0 |
| Rich row | S04 image 2 / high | Relative timestamp; two preview lines; mute/call/mention/count/dot; sending/failed status exist | Pin treatment, network, drafts and typing; sent/read only when SDK evidence supports it. L / P0 |
| People/group/network/account filters | S01/S04 / high | People, rooms, unread, mentions, favourites, invites, low-priority SDK filters exist | Network/account filtering and cleaner folder navigation. M / P0 |
| Context preview | User hypothesis, source pending / low | Room list has context menu but no preview closure | Confirm privacy/preview behaviour, then design. M / P1 |
| Dense rounded conversation | S04 image 3/S06 / high | Timeline styling audit pending | Blue/neutral fork tokens and compact grouping; no unverified tails. M / P1 |
| Composer/media panel | S06 / high | Detailed composer audit pending | Preserve existing recording/transcription; style after inbox foundation. M / P1 |
| Global search | S01/S04 image 4 / high | Dedicated global-search flow exists (home model note); detailed audit pending | Classify content/network gaps before implementation. L / P2 |
| Labels and merged chats | S04/S07 / high | Audit pending | Added to inventory because absent from starting list; wire protocol and room identity need research. XL / P2 |
| Persisted drafts | S03 text sync; S04 iPhone Drafts shortcut / high | `ComposerDraftService` uses joined-room save/load/clear; Rust `room/mod.rs` stores `ComposerDraft` in the **local state store**, not room account data | Existing persistence must survive. Add list projection; synced Beeper schema still required. M/L / P0/P1 |
| Incognito | S10 / high | `RoomScreenViewModel` selects public/private read receipts using `AccountSettings.sharePresence`; detailed typing/explicit-read audit pending | Separate privacy controls and clear behaviour; no invented per-chat server setting. M / P2 |
| Horizontal timestamps | S13 / high | Detailed timeline gesture audit pending | Confirm gesture conflict with existing swipe-reply before changing it. M / P1 |
| New chat network choice | S12 / high | Start-chat flow audit pending | Phone/name/network lookup gap depends on bridge APIs. L / P2 |

### Full research coverage still required

Each item below must become an evidence-backed row with current code location, gap, size and priority (or an explicitly rejected hypothesis):

- Inbox: auto-unarchive semantics, archive-read bulk action, pin ordering/grid, low-priority mention notifications, timed mute, all swipe choices, unread-only, per-account/network filters, media preview icons, local/synced drafts, typing previews, last-message sent/read states, pinned/muted glyphs, timestamps, context preview, global people/message search, requests, labels, merged chats, snooze-until-last.
- Conversation: grouping, tails (unconfirmed), sender names/avatars, emoji-only sizing, blurred long-press/reactions/menu, swipe reply, quote jump/highlight, reaction people, delivery/read states and retry, group receipts, typing, floating date, horizontal timestamp reveal, unread jump/button/count, image albums/viewer transitions, inline video/GIF/sticker/link/file content, voice waveform/speed/transcription/summaries, edit/delete/forward/copy/multiselect/pins/chat search, Matrix/bridge notice suppression, disappearing timers, haptics/reduced motion and send/receive animations.
- Composer: attachment choices (photos/camera/files/location/poll), paste/drag images, GIF/sticker/emoji pickers, mentions, hold-to-record/pause/resume, draft persistence and sync, send later entry point, reply/edit banners, keyboard behaviour.
- Chat/app: reminders/snooze, global/per-chat incognito, participants/media/links/files/network/account/nicknames/contact overrides/backgrounds in details, network-selecting new chat with phone/username lookup, Notes to Self, theme/accent/bubbles/text/icon, notification sounds and actions/contact/network identity, privacy/app lock, account status, iPad columns/shortcuts, cache-first launch/performance, bridge management last.

## Server state compatibility

**Do not implement guessed Beeper payloads.** Confirm types, endpoint scope, JSON fields/units, deletion semantics and interaction rules from pinned Beeper/mautrix source. Document exactly which clients/formats were inspected. If undiscoverable, use a small local per-account abstraction and visibly record the lack of round-trip support; never claim local state syncs.

| State | Hypothesis awaiting source verification | Existing fork/SDK route |
| --- | --- | --- |
| Archive | **S08 confirmed:** room account data `com.beeper.inbox.done`, `updated_ts` and `at_ts` in milliseconds; optional `at_order`. Server inbox endpoint creates `at_ts = serverNow + done.at_delta` (default 0). Effective classification and unarchive rules still require client/source evidence. | Swift FFI exposes only typed fully-read/marked-unread/tag room account data, no arbitrary room account-data getter/writer. Consider extending existing metadata sidecar, without a new SDK rebuild. |
| Pin | **S17 confirmed:** `m.tag` content `{"tags":{"m.favourite":{"order":number}}}`; optional order | Pinned Rust `room/mod.rs` confirms `set_is_favourite(true, tag_order)` sets favourite and removes low-priority tag. Client-specific tie-breaking still needs research. |
| Low priority | **S17 confirmed:** same tags map with `m.lowpriority`; notification policy distinct from tag | Pinned Rust confirms set-low-priority removes favourite. Filter exists; remote implementation branch inspected. |
| Mark unread | **S08 confirmed:** room account data `m.marked_unread`, `{"unread": bool, "ts": serverNow}` through inbox endpoint. | SDK `set_unread_flag` writes `MarkedUnreadEventContent`; reads stable and unstable types. Confirm compatibility with server timestamp handling. |
| Mute/timed mute | **S17/S18 confirmed:** room `com.beeper.mute` content `{"muted_until": int64}`; negative = forever, 0/empty = unmuted, future Unix milliseconds = timed mute. S18 uses this only with `com.beeper.account_data_mute`; otherwise creates/removes a room push rule with empty actions. | Existing SDK notification mode is push-rule based; inspect low-priority mention policy and avoid overwriting an explicitly muted room. S19 does not advertise the custom mute flag. |
| Reminders/snooze | Unknown | No implementation authorised from guessed schema. |
| Drafts | Current Beeper text drafts sync (S03); exact encrypted/plain schema unknown | Audit storage and SDK APIs. |
| Labels/merged chats | Unknown | Must preserve room/contact identity if added. |
| Incognito | **S10 confirmed:** per-device preference, not a shared server flag. Explicit read and reply have network effects. | `AccountSettings.sharePresence` currently gates both typing and public receipts; private receipts still update local Matrix read state. Full Beeper-equivalent semantics remain to audit. |

S08 server routes: `PUT /_matrix/client/unstable/com.beeper.inbox/user/{userID}/rooms/{roomID}/inbox_state` accepts `done`, `marked_unread` and `read_markers`. `POST /_matrix/client/unstable/com.beeper.inbox/batch_archive` takes `{"room_ids": [...]}` and writes one server timestamp to each room. The latter's docstring says PUT but the actual handler is **POST**; follow executable code. These are source observations, not assertions that this account's deployed server exposes them.

## Delivery sequence and ownership

1. Pilot, research, code audit and a concrete parity plan. No product edits before this gate.
2. Inbox state foundation: real formats, caching and sync, model propagation and logic tests. Independent review before dependent UI.
3. Inbox UI: folder/filter controls, pin section, rows/network metadata, swipe/context actions and preferences. Parent serialises edits to central home files, `Untranslated.strings`, generated strings/mocks and project sources.
4. Conversation appearance and complete interactions, preserving voice/media/backgrounds. Shared fork styling goes in one clearly named directory.
5. Composer, then search/details/settings. Finish a useful feature before starting another. Record unsupported server/SDK requirements and move to independent work.
6. Combined build/tests and visual/accessibility inspection, then final integration-to-`develop` PR, left for the user.

## Worktree and verification recipe

Read [pinned local SDK instructions](../Tools/SDKPatches/BeeperFLOE/README.md). Parent verification command passed:

```sh
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py verify
```

The [pilot report](beeper-research/worktree-pilot.md) contains the tested link/setup/build/test/fixture recipe, timings, simulator choices and artifact paths. Do not rebuild or mutate the warmed SDK from parallel children. The SDK's ignored/untracked patch files are intentional and must not be cleaned. Generated files must be regenerated after integration, never merged manually.

Disk capacity measured after the pilot: **12 GiB available**, with 5.3 GiB in the program's pilot DerivedData and a pre-existing 10 GiB `/private/tmp/jelement-upstream-build` that this program does not own. Do not delete pre-existing caches. Later building children must reserve a single serial build slot and reuse program-owned package/build caches or remove only explicitly disposable program output after retaining test/visual evidence. Do not allocate a new 8 GiB build/cache copy for every child.

Installed host: Xcode 27.0, simulator iOS 27.0. Snapshot helpers expect iOS 27.2, so screenshots on this host are runtime evidence, not matching golden snapshot tests. Deployment target remains iOS 18.5.

### Active parallel research

Three independent T3 children have sole ownership of separate reports; synthesise them into this document before product work:

1. `docs/beeper-research/ios-experience.md`: current iOS visual/feature inventory, deeper screenshot/video evidence, every starting hypothesis, missing features, platform/date conflicts. Reuse inspected scratch images and S01–S16; seek dark/iPad references and distinguish observed timing from inference. A lighter research model is appropriate.
2. `docs/beeper-research/state-protocols.md`: pinned Beeper/mautrix schemas, endpoints, archive return/order/deletion rules, tags/order, unread, mute/low-priority interactions, drafts/reminders/labels/merged chats, bridge protocol/account identity/capabilities. S08/S17–S19 are starting evidence, not conclusions to rubber-stamp. Use a stronger model for protocol judgement. Do not mistake Desktop loopback API schemas for Matrix storage schemas.
3. `docs/beeper-research/fork-audit.md`: current source audit for every feature group, preservation map, concrete file ownership/dependency plan, test/fixture opportunities, performance constraints. Beeper providers already load `.max` pages under classic sync; non-Beeper lists use 100-item pages. Preserve full-list filtering/search and do not add per-row network requests. No build needed; pilot owns that resource. Use a strong code-reading model.

Children read repository instructions themselves, make no product edits, commit report-only work, report verified versus inferred separately, and return checkout/branch/SHA. Parent opens fork-only workstream PRs targeting integration, merges without rebasing/squashing, regenerates shared outputs as needed and owns the main parity document.

| Report | Model/reasoning | T3 task suffix | State |
| --- | --- | --- | --- |
| iOS experience | Codex `gpt-6-luna`, high | `fbe97ea5-cf3e-493d-862c-6e231a478acf` | Report returned: `a32452d7b`, independent evidence review pending |
| State protocols | Codex `gpt-6.2-sol`, high | `0087090c-932f-434a-bc6e-0f6e57e5b0d2` | Running |
| Fork audit | Codex `gpt-6.2-sol`, high | `d696ba38-0009-4717-a397-8d012d201a2e` | Running |
| iOS evidence review | Codex `gpt-6.2-astra`, high | `fbf2c123-41cf-49eb-9143-9db7d16071dc` | Running; fresh review of source/platform claims |

Claude Sonnet 5.5 review attempt (`4ed240c4-6874-414a-8f09-23bfd39bb0a1`) failed before doing work: Bedrock HTTP 403, model unavailable to this account. Failed task was cancelled/closed and replaced with the Codex review above; no Claude-authored results are used. Initial provider discovery advertised availability but did not prove this account's model entitlement.

Full task IDs use `node:delegated-task:command%3Amcp%3Af20d6f7b-2992-4c84-adff-00692a6c95cd%3Adelegate-task%3A` plus the suffix. Completion wakes the parent; do not poll. While delegates research, the parent validates source claims and returned artifacts, integrates completed reports, prepares ownership/acceptance briefs, and investigates independent integration constraints. A waiting build is not a reason for parent inactivity.

### Parent integration checks and implementation acceptance

| Area | Requirement / evidence to collect |
| --- | --- |
| Swipe implementation | `HomeScreenContent` uses `ScrollView`/`LazyVStack`. Installed SDK confirms iOS 27 adds container swipe APIs, while older OSs need a working alternative. [Apple's current API guidance](https://developer.apple.com/documentation/updates/swiftui) supports scroll/stack/grid containers with the new overload. Verify vertical scroll, row tap, long-press, both directions, full swipe, VoiceOver equivalent actions and reduced motion. |
| Visible ranges | Current `sendVisibleRange` estimates room indices from total scroll height divided by room count. A pin grid/header and variable Dynamic Type row heights break this estimate; update the geometry/range strategy with the home layout, preserving non-Beeper pagination. |
| Archive activity | The current metadata sidecar excludes message events. Auto-return needs a verified SDK/server activity source, implementing S03's sent/received/reaction/unread behaviour and testing edits, notices, historical backfill and sparse sync separately. |
| Inbox state | Test account isolation, cached launch, full lists beyond 100 entries, folder/search combinations, network filters, reordering, stale sync echoes, server failures, retry and cancellation; no success-looking UI on failed writes. |
| Preservation | Pin contact identity to canonical user ID, keep local override/reset/search semantics, retain background room/account scoping, FLOE package resolution, complete-source voice summaries and recording pause/resume. |
| Visual fixtures | Direct-launch inbox with pins, network/group rows, drafts, typing, muted/read/unread/failed states; archive and low priority; conversation groups/reactions/reply/voice/media; composer empty/text/reply/edit/recording. Capture light, dark, accessibility text size and iPad where the host permits. Main states get `PreviewProvider` plus `TestablePreview`. |

### Status

| Workstream | State | Verification / PR |
| --- | --- | --- |
| Baseline integrity and SDK | Complete read-only audit | Clean app tree; correct remotes/base; SDK verification passed; no maintenance PR |
| Fresh-worktree pilot | Complete and integrated | [PR #25](https://github.com/Joshua-Wilcox/jelement-w/pull/25); build/direct mock launch; one XCTest passed after startup retry |
| Parent visual/source confirmation | In progress | Current listing metadata and 16 images inspected; primary help/blog/changelog/API guidance checked; iPad evidence gap corrected |
| Parallel deep research and fork audit | Protocol/audit/evidence-review delegates running | First iOS report returned; source corrections required before synthesis; no product implementation started |
| Product delivery/review/integration | Pending research | No claims of feature completion |

## Decisions log

| Date | Decision | Reason/evidence |
| --- | --- | --- |
| 11 Dec | Base integration on `fc4e64a8f`, not remote `develop` | Preserve the 14 required media/voice/SDK commits. |
| 11 Dec | Primary comparison is Beeper iOS 4.5.5; retain dated older sources as secondary | Current App Store lookup and 7 December changelog agree; old guide assets conflict with modern layout. |
| 11 Dec | Add Labels, merged chats, requests and newer swipe options to research | Current primary sources show features missing from the starting inventory. |
| 11 Dec | Do not add bubble tails based on memory | Inspected current examples show rounded bubbles without visible tails. |
| 11 Dec | Use original generic network identifiers/assets if needed | User forbids proprietary Beeper artwork/logos/name in the app. |
| 11 Dec | One building child initially; provider selection per task | Protect local SDK and simulator capacity; pilot proves recipe before fan-out. |
| 11 Dec | Research/audit run concurrently with pilot; parent keeps an independent verification/integration queue | User corrected unnecessary waiting. The pilot gates builds, not independent work. |
| 11 Dec | Reuse a serial program-owned build cache instead of copying per child | Host has 12 GiB free after pilot; preserve pre-existing caches and all evidence. |
| 11 Dec | Independently validate child claims before integrating them | Parent found missed current iPad references and an overbroad mobile-filter claim in the initial UI report. Fresh evidence review is running. |
| 11 Dec | Use Codex for independent evidence review after Claude access failure | Claude Sonnet 5.5 was advertised but its Bedrock call returned 403 before any work. |

## User/device checks and unresolved decisions

- No real Beeper account/device behaviour has been tested in this program. Cross-client archive, pin ordering, low-priority mentions, explicit unread, mute, reminders and draft compatibility require on-device round-trip checks after implementation.
- Confirm native network delivery/read semantics and notifications with actual bridged chats; synthetic fixtures cannot prove these.
- Preserve and recheck transcription/summaries, recording pause/resume, contact override reset/search, backgrounds across relaunch, custom icon and FLOE attachments on device.
- Credentials or private Beeper protocol access, if required, are a blocker for that feature only. Record the exact missing capability and continue independent work; no new credential is currently required.
