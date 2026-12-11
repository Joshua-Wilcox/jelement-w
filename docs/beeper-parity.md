# Beeper experience parity

Living research, delivery plan and handover for this personal Element X fork. Last updated: 11 December 2026. Product implementation has **not started**; the baseline pilot and research gates come first.

## Objective and boundaries

Make everyday messaging feel close to current Beeper iOS, with original code and assets. Prefer the experience over upstream merge convenience. Keep FLOE media, the verified local Rust SDK, transcription and summaries, recording pause/resume, per-chat backgrounds, local contact overrides, bridge DM presentation and the custom icon.

All branches and PRs belong to **Joshua-Wilcox/jelement-w**, remote `origin`. Never push to `upstream`, force-push, rewrite history, delete pre-existing branches, or merge `develop`. Preserve signing, bundle identifiers and entitlements unless a concrete feature needs a change. Never log user content or secrets. Bridge connection management is a late stretch goal.

## Resume here

1. Read this document, root `AGENTS.md`, recursive `.gitmodules` and available submodule contribution instructions. The only registered submodule is uninitialised `Enterprise`; no contribution file is available there.
2. Read `.agents/skills/tests/SKILL.md` before any test work and the concurrency skill for Swift concurrency work. No Xcode MCP tools or Apple UI skills are exposed in the initial session; use CLI tools for the unattended run without changing project configuration outside XcodeGen sources.
3. Check actual Git state and T3 delegate completion messages. Do not poll running delegates. Parent owns integration, shared files and generated-file regeneration. Children must use T3 `delegate_task` worktree isolation, never shell-created worktrees.
4. Finish the pilot end to end before fanning out. Then complete independent research streams and the code audit before product implementation. At most **one child builds** at a time initially; research and review can run alongside it.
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
| Pilot | Codex `gpt-6.2-sol`, high reasoning, isolated T3 checkout; recipe/report owned at `docs/beeper-research/worktree-pilot.md` |

Pilot task ID: `node:delegated-task:command%3Amcp%3Af20d6f7b-2992-4c84-adff-00692a6c95cd%3Adelegate-task%3A9c70f0b4-6acf-4700-b4d8-ca6e0f2e62b0`. Completion wakes the parent; do not poll it. The pilot makes documentation changes only, proves fresh-checkout SDK reuse, build and mock launch, and reports assumptions separately.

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

Public reference images were downloaded outside the app at `/private/tmp/beeper-parity-references/`: seven `appstore-iphone-N.jpg` images, `ios-ux-june-2026.png`, `preferences-2026-12.png`, and source metadata `itunes.json`. These are research-only, not assets to ship. Parent visually inspected all seven App Store images and both primary-source UI images.

### Current visual observations

- App Store image 2: small Inbox title with dropdown, compose control at top right, **three-column/two-row grid of pinned avatars**, then rows with contact avatar, small network badge, bold name, grey two-line preview, trailing timestamp and count. Group previews include a sender prefix. Muted counts use grey; active unread counts use the accent. (Observed, high; S04.)
- Image 6: account/folder selector includes Inbox, Archive, Reminders, Send Later, Low Priority and individual network accounts. Labels have an icon/colour editor (image 5). Image 7 is a desktop reference and shows a blue draft prefix; do not silently call that iOS proof. (Observed, high for visible platforms; S04.)
- Conversation image 3 and S06: blue outgoing and pale-grey incoming bubbles, generous rounded corners, compact gaps, reactions overlapping a bubble edge, centred contact header. **No visible bubble tails in these examples**; the user's tail hypothesis remains unconfirmed. S06 shows sender names and avatars for group messages and separate read text below a group. (Observed, high.)
- S06 composer: separate circular plus control, a rounded text capsule, waveform/record control, send arrow when text is present, and a compact emoji suggestion strip above the keyboard. Media panel shows recent thumbnails and labelled photo/camera/file actions. (Observed, high.)
- S02 Preferences screenshot: minimal/count inbox modes, show/colour network icons, bridge labels, system/light/dark themes, chat wallpaper, optional member-name-change display and optional hiding of deleted messages. (Observed, high.)

## Inventory and fork gap audit

Sizes: S = small contained change, M = several related layers, L = substantial service/UI work, XL = new protocol or major architecture. Priorities: P0 daily inbox, P1 conversation/composer, P2 search/details/settings, P3 stretch. This table is preliminary until research and the code audit finish. An unchecked hypothesis is not a promised implementation.

| Item | Beeper evidence / confidence | Fork today: inspected code | Gap / size / priority |
| --- | --- | --- | --- |
| Unified list and bridge DMs | S04 / high | `ClientProxy` classic sync for matrix.beeper.com; `BeeperRoomMetadata` classifies bridge DMs; `RoomSummary` applies contact overrides | Preserve classifications and contact identity; add verified network metadata. M / P0 |
| Network/avatar badge | S04 image 2; S02 / high | `HomeScreenRoomCell.avatar` renders `RoomAvatarImage` only; metadata currently keeps bridgebot and room type, not protocol/account | Extend metadata and small original badge component. M / P0 |
| Archive and new-message return | S01, S03 / high for behaviour | Home actions/model have read/favourite only; no archive field in `RoomSummary` | Research wire format first, then synced inbox/archive model and actions. L / P0 |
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
| Archive | Room account data `com.beeper.inbox.done`; content and timestamp rules unknown | No app model yet; inspect SDK raw account-data API or existing metadata sync sidecar. |
| Pin | `m.tag` with `m.favourite`; ordering must be checked | `isFavourite` and SDK set-favourite calls exist. |
| Low priority | `m.tag` with `m.lowpriority`; mute policy distinct from tag | Filter exists; remote implementation branch available for inspection. |
| Mark unread | Matrix explicit-unread account data, exact unstable/stable type pending | Existing SDK mark unread/read proxy methods. |
| Mute/timed mute | Push rules plus possible Beeper timer state; unknown | Existing notification mode. |
| Reminders/snooze | Unknown | No implementation authorised from guessed schema. |
| Drafts | Current Beeper text drafts sync (S03); exact encrypted/plain schema unknown | Audit storage and SDK APIs. |
| Labels/merged chats | Unknown | Must preserve room/contact identity if added. |
| Incognito | Unknown global/per-room server state | Audit receipt/typing controls before proposing writes. |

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

The pilot will add the tested link/setup/build/test/fixture recipe, timings, simulator choices and artifact paths. Do not rebuild or mutate the warmed SDK from parallel children. The SDK's ignored/untracked patch files are intentional and must not be cleaned. Generated files must be regenerated after integration, never merged manually.

### Status

| Workstream | State | Verification / PR |
| --- | --- | --- |
| Baseline integrity and SDK | Complete read-only audit | Clean app tree; correct remotes/base; SDK verification passed; no maintenance PR |
| Fresh-worktree pilot | Running | T3 child; no product edits |
| Parent initial visual research | In progress | Current listing metadata and 9 images inspected; primary help/blog/changelog read |
| Parallel deep research and fork audit | Waiting for pilot | No implementation started |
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

## User/device checks and unresolved decisions

- No real Beeper account/device behaviour has been tested in this program. Cross-client archive, pin ordering, low-priority mentions, explicit unread, mute, reminders and draft compatibility require on-device round-trip checks after implementation.
- Confirm native network delivery/read semantics and notifications with actual bridged chats; synthetic fixtures cannot prove these.
- Preserve and recheck transcription/summaries, recording pause/resume, contact override reset/search, backgrounds across relaunch, custom icon and FLOE attachments on device.
- Credentials or private Beeper protocol access, if required, are a blocker for that feature only. Record the exact missing capability and continue independent work; no new credential is currently required.
