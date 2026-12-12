# Bridged direct chats

## What regressed

On 12 December the user reported that the installed [#46 build](https://github.com/Joshua-Wilcox/jelement-w/commit/5529d097972a3c20e7715ef9577ad64f0c24868c) showed one-to-one conversations as a three-person chat, including a bridge bot. The recipient appeared with a “+ 2 others” suffix and Direct chats appeared empty. This report establishes the user-visible failure. The account’s raw state and sync traffic remain unobserved.

Two independent failure paths exist.

1. [The original contact overlay](https://github.com/Joshua-Wilcox/jelement-w/commit/c0f4fb745) survived the FLOE baseline. When [Archive joined the classic sync reader](https://github.com/Joshua-Wilcox/jelement-w/commit/da8f618c4), a fresh session could wait for an SDK position and then a witnessed archive snapshot before publishing contact metadata. An unmatched first response followed by a missing witness left even a correctly typed DM hidden. Partial refreshes could also replace the hydrated roster. The SDK’s ordinary two-member rule alone cannot resolve this case.
2. [Mautrix explains](https://docs.mau.fi/bridges/general/troubleshooting.html#why-is-the-bridge-bot-in-direct-chats) why a bot can join private rooms and why updating the user’s [Matrix direct chat mapping](https://spec.matrix.org/v1.17/client-server-api/#direct-messaging) can be unavailable. The older [Beeper LinkedIn bridge](https://github.com/beeper/linkedin/blob/cb3783855b79af7ec0df14af0c7e8dce18faff93/linkedin_matrix/portal.py#L721-L739) declares the bot and creator without a modern direct type. It [joins its bot for encrypted DMs](https://github.com/beeper/linkedin/blob/cb3783855b79af7ec0df14af0c7e8dce18faff93/linkedin_matrix/portal.py#L620-L624). Requiring a v2 DM marker or a precise account mapping misses this older shape even when sync succeeds.

## Startup and reconciliation

The foreground session can request only bridge state, functional members, membership and the direct mapping before an SDK anchor is available. An already queued cold archive read can supply these fields. A slow or failed initial read allows an independent state-only request. The identity request uses the existing scoped transport, no presence updates and no room message types. Its token never advances [Archive coverage](archive-correctness.md). Publishing a recipient cannot enable Archive writes.

Retain unchanged room metadata through partial diffs. A complete joined snapshot prunes departed rooms. Explicit leaves, replacement state and direct mapping clears still apply. A result for a room changed by a newer SDK callback during a read must not expose an obsolete recipient. Account changes and cancellation invalidate outstanding responses. No new profile store, timeline, receipt or membership writes.

A retry keeps the original read generation when combining an incremental response with a later full-state barrier. If the SDK changed the room in between, set the new recipient aside and request fresh membership. A barrier containing only an empty room object cannot clear that obligation. A delayed state-only read retries transient errors on the same backoff as the main reader. The service checks cancellation and the session again after both requests have unwound.

The first simulator run against the initial repair reproduced all four review cases. An HTTP 503 blocked the fallback, a late response published after stop, an incremental change crossed a newer SDK update and an empty barrier lost the pending refresh. The regressions use gated synthetic responses, account restart and a replacement recipient. No hosted account data enters these tests.

## Reproduction

Use the [local FLOE build recipe](worktree-pilot.md). Run `BeeperInboxServiceTests`, `BeeperInboxTransportTests`, `BeeperInboxProjectionTests`, `RoomSummaryProviderTests` and `BeeperRoomMetadataTests` with the other Home and room suites. The transport fixtures are synthetic. Gate the first read, omit the SDK token, diverge the tokens, omit the archive witness, return a partial refresh, introduce an extra member, leave and rejoin without a full roster, and cancel a pending read. Check both publication order and the refusal to advance the archive checkpoint.

The revised startup change passed 243 tests in 14 suites on the isolated iPhone 17 simulator running iOS 27.0. Both Chat Info shortcuts and room details to member navigation passed with mock data after the revision. The exact-roster change is tracked separately.

On a newer installed build, check a previously affected chat after a cold launch and after returning from the background. It should show the recipient and personal nickname or photo if configured, appear once in DMs and stay out of Groups. Compare against an ordinary Matrix group and a known bridge group. Confirm Chat Info still exposes actual membership and warnings. No message, account identifier, screenshot or token is needed for this check.
