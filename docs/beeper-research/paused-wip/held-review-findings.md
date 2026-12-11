# Held correctness findings at pause

## PR29 at e727ec32f136202748a98a92010e33c6a9d5d6fb

Fresh source re-check still requests changes. Fix and test before merge:

1. A full-state snapshot records an event as seen without live provenance; the later exact live interval skips it, so timestamp-only archives can fail to return.
2. Supported archive PUT and ambiguous restore readbacks must carry the pre-PUT room revision. A lagging GET must not overwrite a newer synced choice.
3. A displaced encrypted event can starve when replay cannot obtain a slot among 12 undecryptable candidates; rotate or directly attempt it within bounds.
4. Unrelated plaintext SDK anchors can consume the entire late-key retry allowance; replenish or tie retries to relevant evidence.
5. A marker write revision must not suppress an in-flight leave. Track membership independently and evict across restart.
6. Decrypted `m.replace` is lost by the ordinary Swift event conversion. Relation-aware proof is still required; no text-body heuristic or unsafe FFI inspection.

The interrupted relation-path research found a possible exact remote event-ID match through the SDK timeline and a sync callback exposing decrypted relation JSON. This is an **unverified research lead**, not a delivered adapter. It was cancelled at the user's pause request. Pinned SDK/FLOE source remains unchanged.

## PR30 at dce01b609d909d3630452dbe72b9b174e5d659e8

Fresh source re-check still requests changes:

1. Two toolbars restore the same text; B deletes/retypes identical text and closes while A sends. B's save guard skips the new storage revision, so A can clear the canonical draft. Test two toolbars, not only the sending editor.
2. Two writes can invalidate restoration twice; retrying only once can leave an untouched editor blank. Continue bounded/cancellable restoration while active and untouched.
3. Cancel an empty reply while recording, then leave/reopen: the nil-save guard can leave the old reply target persisted. Persist explicit cancellation against the owned revision.

Ordinary competing-edit conflicts also retain the losing text only while that editor is open; immediate Back can hide feedback and discard its unsaved text. This limitation is documented and must be evaluated before release. No app build or unit execution of either held PR is claimed.
