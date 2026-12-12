# S33 inbox preview feasibility

**Decision** — Keep the existing row actions without a conversation preview. At SDK revision `058d6ce64b4cfa815fc7e4074392243108f5e5a3`, a bounded read of the resident room cache cannot distinguish a safe original from a superseded one. The app also needs a coherent multi-process snapshot. No patch, exported symbol, generated binding or build input changes are proposed for this revision.

## A one-message counterexample

Paths below are relative to the pinned SDK. Under `crates/matrix-sdk/src/event_cache/`:

1. Compare two histories with the same joined room, sender, event ID and plain text original. In the second history only, the original arrives with an edit bundled in `unsigned.m.relations.m.replace`. There need be no standalone edit in the room chunk.
2. `persistence.rs:175–228,238–273` strips bundled relations from inserts and replacements before persistence, including decrypted events. The existing `caches/room/mod.rs:915–1007` test `test_write_to_storage_strips_bundled_relations` explicitly checks that the original body survives and the bundled edit disappears. The room post-processing path saves a bundled latest thread event separately, without a corresponding guarantee for bundled edits (`caches/room/state.rs:690–711`).
3. Shrinking can replace resident events with the last stored chunk (`caches/room/state.rs:395–449,475–493`). Both histories can now present the same single original to the reader. There need be no visible gap, unknown sender, malformed content or oversized event. Rejecting only visible edits, or even scanning every loaded event, still leaks the old body in the second history.

There is a second ambiguity even if a reader could recognise reloaded chunks. A replacement can be stored out of band without a room position. See `caches/room/mod.rs:530–549,745–795` for the edit fixture and separate saves. The SDK resolves relations through storage, accumulating and sorting a transitive closure (`persistence.rs:307–402`). Limiting the final output to five does not bound this work. The SQLite implementation collects and decodes matching rows before returning (`crates/matrix-sdk-sqlite/src/event_cache_store.rs:2003–2075`). A store query would also miss evidence that existed only in a discarded bundle.

Redactions have a similar ordering hazard. `maybe_apply_new_redaction` returns when the target is missing (`caches/room/state.rs:793–831`). A redaction received first cannot be ruled out by checking only the later original's shape. A reverse scan must never emit an original before accounting for prior invalidations, including ones beyond a gap or scan limit.

## Why a local lock is insufficient

The app selects `.multiProcess` in `ElementX/Sources/Services/Client/ClientFactory.swift:125`. Consider a second process committing a redaction after the first releases its lease. The first process can still have the old text in RAM.

- `EventCache::room` can initialise caches on a miss (`event_cache/mod.rs:507–516,833–868` under `crates/matrix-sdk/src/`). `RoomEventCache::events` clones all loaded events (`event_cache/caches/room/mod.rs:130–134`). A direct map lookup and bounded reverse chunk traversal would avoid both costs.
- The normal `StateLock::read` checks the store lock. A dirty generation can upgrade the read to a write, reload across rooms and publish updates (`event_cache/states/mod.rs:163–198,531–575`). The existing `test_reload_when_dirty` in `event_cache/caches/room/mod.rs:2133–2310` illustrates this observable behaviour.
- `EventCacheStoreLock::lock` uses a spin lock (`crates/matrix-sdk-base/src/event_cache/store/mod.rs:98–104`). Even one acquisition attempt without an existing holder can upsert a SQLite lease and spawn renewal (`crates/matrix-sdk-sqlite/src/event_cache_store.rs:738–769`, `crates/matrix-sdk-common/src/cross_process_lock.rs:376–460`). A local read guard bypasses generation discovery. The local dirty flag alone cannot detect another process taking ownership since the last acquisition. Borrowing an already-held clean lease would still leave the edit ambiguity.
- The standard ignore check reads account data and returns false on errors (`crates/matrix-sdk-base/src/client.rs:1304–1321`). A preview needs a verified current ignore set and must fail closed when it is unavailable.

## What would make a candidate viable

Existing cache writers would need to maintain bounded, account-scoped evidence of eligibility before stripping relations. Invalidate candidates on standalone or bundled replacements, ambiguous sender changes, redactions in either order, unresolved encrypted events, gaps, reloads, membership or ignore changes, and loss of cross-process freshness. Dropped evidence must invalidate dependent candidates. A fresh local projection alone cannot prove freshness across processes or recover previously stripped information. This requires a writer and invalidation design beyond a read-only accessor.

With those guarantees, the proposed UniFFI contract is synchronous `Room::cached_inbox_preview(&self) -> Vec<InboxPreviewItem>`, with record fields `event_id: String`, `sender_id: String`, `is_own: bool`, `body: String`. Swift would gain `cachedInboxPreview() -> [InboxPreviewItem]` with `eventId`, `senderId`, `isOwn` and `body`. Regenerate the Swift bindings and matching native library together and refresh generated room mocks if applicable. No such API exists from this investigation.

Before enabling it, require synthetic regressions for the following cases.

- Seven eligible resident messages yield the newest five in chronological order with correct ownership. Missing cache, contention, non-joined state and unknown ignore state yield empty without initialisation.
- Repeat the two histories above through shrink and reload. Cover detached edits, mismatched senders, redaction before and after the target, ignored senders, undecryptable events, gaps and a second process changing the generation. No superseded or ambiguous body may escape.
- Reject formatted messages, links, HTML, Matrix reply fallbacks, unsupported content and oversized inputs before unbounded decoding. Instrument event, chunk and byte budgets independently, including empty chunks and oversized newest events.
- Use spies that fail on any transport, store, lease, task, timer, timeline, subscription, receipt, member, media or decryption activity during the call. Verify no observable updates on both hit and miss.

This is a source analysis. The cited tests were inspected only. No SDK build or test was run.
