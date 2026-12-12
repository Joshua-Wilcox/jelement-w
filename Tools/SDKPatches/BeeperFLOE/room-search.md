# Room search candidate

Apply at the bounded-media SDK root on `058d6ce64b4cfa815fc7e4074392243108f5e5a3`. Expected Swift API after regenerating UniFFI bindings is `func roomSearchService(roomId: String) throws -> SearchService`. Create one service per view and retain its existing subscription handles.

The factory accepts only known joined rooms. Each query narrows the joined-room snapshot before opening indexes, creating cursors or resolving hits. The service checks membership again on query, pagination and before publishing a page. No index means no matches. History coverage depends on existing local indexing and backfill. This patch starts no sync, history requests or receipts.

Matching uses local Tantivy only. Existing `build_events` calls `Room::load_or_fetch_event` for each hit. A missing or unavailable cache can lead to `Room::event` issuing `GET /_matrix/client/v3/rooms/{roomId}/event/{eventId}`. Only the IDs enter that request. Sender lookup uses `get_member_no_sync`. The Swift proxy logs failures, so both services replace index errors (which may echo query text) with a fixed FFI error. Global ranking and pagination are unchanged.

Cancellation retains the SDK's existing behaviour. Dropping a page future during loading can leave the service loading until a new query resets it. Dispose of the view's own service and subscriptions on exit. Leaving a room does not retrospectively clear already delivered results.

## Focused tests

Run with `matrix-sdk-ui` and `experimental-search` enabled.

- `search_service::tests::test_room_search_paginates_independently_of_global_search`
- `search_service::tests::test_room_search_rejects_unavailable_scope`
- `search_service::tests::test_search_pagination` (existing)
- `search_service::tests::test_search_resets_on_query_change` (existing)
