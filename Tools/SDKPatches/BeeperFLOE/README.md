# Beeper FLOE MatrixRustSDK Patches & Local Build Wiring

This directory contains the reproducible patch set, pinned upstream metadata, lockfile seed, and preparation helper used to build a local `MatrixRustSDK` package with native Beeper FLOE (`com.beeper.floe.v1`, MSC4571 unstable prefix) parsing and decryption support.

## Pinned Inputs (`manifest.json`)

- **Components version**: `26.12.02`
- **Upstream `matrix-rust-sdk` commit**: `058d6ce64b4cfa815fc7e4074392243108f5e5a3`
- **Rust toolchain**: `1.96` (`aarch64-apple-ios-sim`, `aarch64-apple-ios`, optionally `aarch64-apple-darwin`)
- **Vendored Ruma crate**: `ruma-events 0.36.0` (SHA-256 `1d67250468a5e7395ec8f24ab0f7e582ac1c7405272a6c0bbdc387f7172684e9`) patched locally via `[patch.crates-io]` at `vendor/ruma-events-0.36.0` (shared `~/.cargo` registry sources are never modified)

## Patches

| File | Target | Role |
|------|--------|------|
| `ruma-events.patch` | `vendor/ruma-events-0.36.0` | Required. Allows omitted `hashes` exclusively for `v == "com.beeper.floe.v1"` on `EncryptedFile`, preserves `floe_key`/`floe_header`/unknown fields and optional hashes across serde roundtrips, keeps `v2`/`v3`/unknown-version hash requirements strict, redacts `CustomEncryptedFileInfo` `Debug` output, and adds parser tests. |
| `matrix-sdk-crypto.patch` | `matrix-rust-sdk` root | Required for full decryption. Adds FLOE v1 decryption in `matrix-sdk-crypto`. |
| `video-poster.patch` | `matrix-rust-sdk` root | Required. Adds an authenticated, byte-limited thumbnail request. See [video posters](video-poster.md) for upgrading the two local SDK slices. |
| `room-search.patch` | `matrix-rust-sdk` root | Required. [Local in-chat search](room-search.md) restricts the index before pagination, revokes on membership loss and supports explicit cancellation. |
| `sdk-integration-tests.patch` | `matrix-rust-sdk` root | Optional explicit known patch. Applied automatically when present unless `--skip-integration-tests-patch` is passed. |

## Lockfile & Checksum Strategy

- Upstream commit `058d6ce64b4cfa815fc7e4074392243108f5e5a3` declares `vodozemac = "0.12.0"` in `Cargo.toml` while its checked-in `Cargo.lock` still holds `0.11.2`.
- `Tools/SDKPatches/BeeperFLOE/Cargo.lock` captures the resolved lockfile with the 7 dependency updates for `vodozemac 0.12.0` plus the local path override for `ruma-events 0.36.0`.
- The crypto patch makes the existing `ring 0.17.14` dependency required without changing the lockfile.
- After deliberately updating a patch or dependency, refresh and pin the lockfile and patch checksums:

```bash
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py prepare --sdk-dir <sdk-dir> --allow-lock-refresh
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py refresh-lock --sdk-dir <sdk-dir> --offline
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py pin-checksums
```

## Common Commands

### 1. Build from a clean checkout (repo-ignored `.sdk-build/` + symlink `matrix-rust-components-swift`)

```bash
# iOS Simulator only (default):
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --simulator

# iOS Device only:
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --device

# Both iOS Simulator and iOS Device:
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --all-ios
```

### 2. Reuse an existing warmed SDK checkout (non-destructive)

```bash
# Staged Ruma-only preparation (before matrix-sdk-crypto.patch is merged):
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py prepare \
  --sdk-dir /path/to/warmed-matrix-rust-sdk \
  --only ruma-events \
  --offline

# Full preparation + simulator build reusing warmed target/ directory:
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build \
  --sdk-dir /path/to/warmed-matrix-rust-sdk \
  --simulator \
  --offline
```

`prepare_sdk.py` explicitly verifies `HEAD == 058d6ce64b4cfa815fc7e4074392243108f5e5a3`, rejects dirty checkouts outside known applied patches (never running `git reset --hard` or `git clean`), and links the repo-root `matrix-rust-components-swift` symlink so SwiftPM overrides the package identity across both `ElementX` and `ElementCall`.

### 3. Verify local SDK artifacts & setup Xcode project

```bash
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py verify
swift run tools setup-project
# Or automatically build the simulator SDK if missing:
swift run tools setup-project --prepare-sdk
```

`project.yml` points `MatrixRustSDK` strictly to `path: matrix-rust-components-swift`, and `setup-project` runs `prepare_sdk.py verify` before `xcodegen` so clean checkouts fail clearly instead of silently falling back to the incompatible stock SDK.

Verification checks the applied SDK patches (`git apply --reverse --check` and exact tracked patch content), deterministic vendored crate `tree_sha256` (recorded from the checksum-verified `.crate` archive plus tracked patch, with non-destructive drift refusal and safe migration of older stamps via `prepare`), pinned and `--locked`-verified `Cargo.lock`, and build input/artifact fingerprints. `build` (including `--skip-prepare`) enforces source/patch verification before compiling, `link` verifies the target SDK before replacing `matrix-rust-components-swift`, and `--prebuilt` is rejected. Preparing patches alone cannot validate an older framework; rebuild after changing a patch, the SDK sources, or generated bindings.

### 4. Run scoped independent tests

```bash
# Ruma parser tests (isolated temp copy, never touches ~/.cargo):
python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py test-ruma --offline

# Helper unit tests:
python3 -m unittest Tools/SDKPatches/BeeperFLOE/test_prepare_sdk.py

# Crypto known-answer tests, attachment doctests, and Clippy:
Tools/SDKPatches/BeeperFLOE/crypto-tests/verify_floe_crypto.sh .sdk-build/matrix-rust-sdk
```

The crypto runner uses Rust `stable` and the pinned lockfile. Set `CARGO_NET_OFFLINE=true` when the test dependencies are already cached. All vectors are public synthetic fixtures.

Run the media/cache and timeline regressions from the prepared SDK checkout:

```bash
cd .sdk-build/matrix-rust-sdk
rustup run stable cargo test --locked --offline -p matrix-sdk --features testing --test integration media::
rustup run stable cargo test --locked --offline -p matrix-sdk-ui --test integration timeline::media::test_floe_media_events_parse_and_preserve_timeline_features
```

These integration tests use synthetic events and a loopback mock homeserver. They cover authenticated downloads, cache reuse and failure recovery, encrypted thumbnails, V2 compatibility, voice/video timeline parsing, replies, edits, and media filtering.
