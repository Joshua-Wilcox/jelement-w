# Room search candidate

Apply at the bounded-media SDK root on `058d6ce64b4cfa815fc7e4074392243108f5e5a3`. Expected Swift API after regenerating UniFFI bindings is `func roomSearchService(roomId: String) throws -> SearchService`. Create one service per view and retain its existing subscription handles.

The factory accepts only known joined rooms. Each query narrows the joined-room snapshot before opening indexes, creating cursors or resolving hits. The service checks membership again on query, pagination and before publishing a page. No index means no matches. History coverage depends on existing local indexing and backfill. This patch starts no sync, history requests or receipts.

Matching uses local Tantivy only. Existing `build_events` calls `Room::load_or_fetch_event` for each hit. A missing or unavailable cache can lead to `Room::event` issuing `GET /_matrix/client/v3/rooms/{roomId}/event/{eventId}`. Only the IDs enter that request. Sender lookup uses `get_member_no_sync`. The Swift proxy logs failures, so both services replace index errors (which may echo query text) with a fixed FFI error. Global ranking and pagination are unchanged.

## Scoped behaviour

- The service listens to local room information and room sync updates. Membership loss permanently revokes that service, clears its results, interrupts a pending page and sets idle with the end reached. Create a fresh service after rejoining. The watcher holds a weak reference and aborts on drop.
- Apply the existing Swift result callbacks in order. A live listener receives `.clear` when populated results are revoked. A new listener receives `.reset(values: [])`. Discard queued UI work from an old view or query. Callbacks already handed to Swift cannot be withdrawn.
- Scoped event resolution skips HTTP 404 with Matrix `M_NOT_FOUND`, preserving the order of the other hits. Other errors propagate. Pages with no renderable hits advance automatically. Global search retains its existing event failure behaviour.
- Dropping a scoped page future restores its suspended stream and idle state. Resume with `paginate()`. Replacing the query invalidates older pages and their cleanup. After an event load error, use `setQuery` to restart.

## Focused tests

Run the `matrix-sdk-ui` suite with `experimental-search` enabled, filtered to `search_service::tests`. The candidate includes these cases.

- `test_room_search_paginates_independently_of_global_search`
- `test_room_search_rejects_unavailable_scope`
- `test_room_search_revokes_populated_and_pending_results`
- `test_room_search_cancellation_and_replacement`
- `test_room_search_skips_missing_events_in_order` expects 19 then 22 visible results from 23 matches and checks the global error.
- `test_room_search_continues_after_missing_page`
- `test_room_search_propagates_other_load_errors`
- Existing `test_search_pagination` and `test_search_resets_on_query_change`

This AI-assisted candidate is for the local fork. Formatting and patch application checks do not establish compilation, passing tests or generated Swift behaviour.
