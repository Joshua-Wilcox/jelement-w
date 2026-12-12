# In-chat search with the pinned local SDK

The Swift app uses a fresh search service per room query. Use the [SDK helper](README.md) and the full patch manifest, including `room-search.patch`, with `058d6ce64b4cfa815fc7e4074392243108f5e5a3`. Older FLOE and video-only frameworks do not expose this API. The lockfile and media patches are unchanged. The local command for a fresh installation, from the app checkout, is

```sh
sdk=".sdk-build/matrix-rust-sdk-search-release"
helper="Tools/SDKPatches/BeeperFLOE/prepare_sdk.py"
python3 "$helper" build --sdk-dir "$sdk" --all-ios --no-link
python3 "$helper" link --sdk-dir "$sdk" --require-slice simulator --require-slice device
python3 "$helper" verify --require-slice simulator --require-slice device
sourcery --sources "$sdk/bindings/apple/generated/swift" \
  --templates Tools/Sourcery/SDKAutoMockable.stencil \
  --output Components/SDKMocks/Sources/Generated/SDKGeneratedMocks.swift
xcodegen generate --spec project.yml
```

For a fully prepared offline SDK, use the [same compiler settings](video-poster.md#update-an-existing-installation) as the video build. Keep the older SDK checkout intact to run earlier branches. Always use a symlink for the app’s ignored dependency and verify the linked slices before building.

## Contract and limitations

`try client.roomSearchService(roomId: id)` rejects unknown or unjoined rooms. It selects the room before opening Tantivy indexes or creating page cursors. Global queries use a different instance. The service performs local matching and never sends the search string to a server. On a cache miss the SDK can fetch an individual event by room and event ID. Index and event errors become fixed error categories. The UI never logs queries or raw server responses.

The SDK skips individually missing events when the server returns HTTP 404 with Matrix `M_NOT_FOUND`. It continues past empty pages, preserves order and propagates other failures. The sheet exposes Load more for an unresolved or partially rendered page and restarts a failed query on Retry. Backfill and decryption determine coverage. An empty search cannot establish the absence of a message in the full account history.

The service rechecks membership before publication, watches the room, and revokes results on leave or a gap in the membership stream. Revocation clears the current list and interrupts pending pages. Subscribing again gives an empty snapshot. A fresh search is needed after rejoining. The UI filters room IDs, rejects stale callbacks and dismisses before jumping to an explicit selection. It calls `cancelRoomSearch()` on replacement and teardown because Swift task cancellation alone cannot interrupt an outstanding UniFFI future. No search-specific timeline, automated receipt or global breadcrumb is created.

## Edits and redactions

The index points to the latest valid replacement. A room-scoped hit uses its rendered text and timestamp, with the original event ID for navigation. On selection the normal room route looks up that original and resolves its thread root. Retain the replacement ID separately for invalidation.

Room sync invalidates redactions. The search index publishes batches of changed IDs without bodies through the same path used by late decryption. Only a different validated version or removal invalidates a hit, so a replacement by the wrong sender cannot hide a result. An outstanding page checks both IDs before publication. Replacing the query starts a new search. A changed match can disappear until the next query. A missed update or over 4,096 tracked changes ends that search conservatively. Changes are visible only once the client receives and processes them.

Index mutation subscriptions are scoped to the requested room before buffering. Two windows can follow the same room. An unrelated room filling its own queue cannot invalidate this search. Losing updates in the selected room still clears results. Channels without a consumer are pruned at the next subscription.

For a valid Matrix replacement, the searchable message comes from `m.new_content`, including filenames and captions. The outer body can contain different text intended for clients without edit support. The bundled index uses the SDK’s existing one-time backfill with a new marker to update previously indexed edits. That first pass costs local work on accounts with large caches. History that the device no longer has may remain incomplete.

## iPhone flow

From a joined chat, tap the title, then Search. The sheet shows indexed-history limits. Literal matches use the original spelling and a short excerpt. Indexed matches without a literal substring retain a plain preview. Search results open in the existing main timeline or thread. A failed search offers Retry. Swiping down closes the sheet without selecting a chat. When the search field has focus, its native close control exits text entry before Cancel dismisses the sheet.

[Light](../../../docs/beeper-research/screenshots/room-search.png) · [Dark](../../../docs/beeper-research/screenshots/room-search-dark.png) · [Large text](../../../docs/beeper-research/screenshots/room-search-large.png) · [Original](../../../docs/beeper-research/screenshots/room-search-jump.png) · [Reply](../../../docs/beeper-research/screenshots/room-search-thread.png)

## Regression checks

From the patched Rust checkout with a warm Cargo registry, these two commands passed 12 and 18 tests respectively.

```sh
rustup run stable cargo test --locked --offline -p matrix-sdk-ui --lib --features experimental-search search_service::
rustup run stable cargo test --locked --offline -p matrix-sdk --lib --features experimental-search -- message_search:: search_index::
```

Coverage includes competing global results, room-only pagination, explicit interruption during an index wait, replacement, revocation with existing hits, a missing result among 23 matches, a wholly missing page, non-recoverable errors, two observers alongside 65 updates to a different room, and edits whose legacy fallback disagrees with the displayed text. The simulator uses synthetic hits. Live classic-sync history coverage, bridge edits and remote event permissions require device checks.

The synthetic iPhone 17 fixture `jelementSmokeChatInfo` exposes one local hit then another on Load more. Only the expected original ID and correct thread root produce the respective target content in the timeline factory. Run `JelementFeatureSmokeTests/testRoomSearchFromInfo`, `testRoomSearchDismissWithoutOpeningChat` and `testRoomSearchOpensThreadReply`. All three passed in light, dark and Accessibility Extra Large on the iOS 27.0 simulator. These interactions test routing with a mock search service. Separate Rust tests exercise a local index with synthetic Matrix rooms, including an edited reply and ordinary message, wrong-sender edit, redaction, index-only mutation delivery, query replacement and disappearing membership. They do not simulate real late key arrival.
