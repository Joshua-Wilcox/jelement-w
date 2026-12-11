# Paused program checkpoints

Saved on 11 December 2026 at the user's request before shutting down the laptop.

- `inbox-swipes/*.swift.txt` preserves the unintegrated `/private/tmp/jelement-inbox-swipes-source` prototypes exactly. They are **not compiled or wired**, and need API fixes (including Compound icon `relativeTo`) before use. The `.txt` suffix keeps them outside build and formatting inputs. No swipe feature is shipped by this checkpoint.
- `references/` preserves public publisher research images, metadata and pinned source downloads. Research only, never application assets.
- `verification/` preserves the first child's 58-test summary and inspected synthetic Home screenshots. The combined branch had built the app but its second unit build stopped at a Swift Testing key-path macro diagnostic; the assertion is now expressed as a closure. No new passing test run is claimed for that correction.
- Full Xcode caches, logs and xcresults under `/private/tmp` are disposable and must be recreated if absent after reboot. Do not infer verification from their old paths alone.
- Archive and draft correctness PRs remain held and excluded from the phone build. See `held-review-findings.md` and the living parity document on integration.
