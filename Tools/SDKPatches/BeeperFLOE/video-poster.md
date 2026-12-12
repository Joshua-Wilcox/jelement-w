# Video posters for the pinned local SDK

Use the repository's [FLOE preparation helper](README.md). The existing crypto and Ruma patches, Rust baseline and lockfile remain pinned. A new required `video-poster.patch` adds the Swift client API below. The optional integration test patch includes more loopback media coverage. A stock package or an older FLOE-only build lacks the method.

```swift
try await client.getVideoPosterThumbnail(videoSource: video, thumbnailSource: thumbnail, width: width, height: height)
```

## Update an existing installation

Build to a fresh directory so you can return to your older checkout. Run in the app repository. Omit `--offline` when the Rust cache or source is missing. Use the pinned SDK revision in the manifest if preparing locally. The build helper acquires the pinned sources on a clean checkout.

```sh
sdk=".sdk-build/matrix-rust-sdk-bounded-media"
helper="Tools/SDKPatches/BeeperFLOE/prepare_sdk.py"
python3 "$helper" build --sdk-dir "$sdk" --all-ios --no-link
python3 "$helper" link --sdk-dir "$sdk"
python3 "$helper" verify --require-slice simulator --require-slice device
xcodegen generate --spec project.yml
```

For a fully prepared offline SDK, the integration build used `--skip-prepare --offline --all-ios --no-link` with `CARGO_BUILD_JOBS=2`, `CARGO_INCREMENTAL=0`, `CARGO_PROFILE_RELDBG_INCREMENTAL=false`, `CARGO_PROFILE_RELDBG_DEBUG=0` and `CARGO_PROFILE_DEV_DEBUG=0`. The two architecture build phases took roughly 16 and 11 minutes on the pilot Mac. Keep the checkout and symlink ignored. After changing the Swift interface, regenerate the tracked mocks from the new bindings.

```sh
sourcery --sources "$sdk/bindings/apple/generated/swift" \
  --templates Tools/Sourcery/SDKAutoMockable.stencil \
  --output Components/SDKMocks/Sources/Generated/SDKGeneratedMocks.swift
```

## What changes

A regular thumbnail operation on an encrypted Matrix attachment can fetch and decrypt the complete object. The ordinary media cache also identifies entries by MXC and format, which can conflate differing encrypted descriptors. The poster method bypasses that cache. It accepts a distinct remote thumbnail attachment or requests a scaled homeserver thumbnail for a plain remote video. It rejects an encrypted original without a distinct thumbnail and rejects original aliases, including canonicalised IPv6 equivalents. Encrypted thumbnails use the existing authenticated V2 or FLOE path to EOF.

The dedicated client preserves proxy and TLS configuration, disables redirects, limits both success and error bodies during streaming to 4 MiB and avoids automatic retries, version discovery and access-token refresh. It uses the session's known server versions. The Swift adapter waits for an ordinary successful sync before the first remote poster request. Unsupported custom fetchers, including the current content scanner, fail closed. The general SDK media and FLOE decryption contracts are unchanged. The Swift media viewer opts out of the ambiguous MXC cache for remote playback. Reopening can require another download. A server can fail, decline to generate a frame or return an unusable image. Keep explicit playback available under the existing policy.

## Rust verification

Run in a prepared, fully patched checkout. The offline flag assumes a warm dependency cache.

```sh
rustup run stable cargo test --locked --offline -p matrix-sdk --lib video_poster_
rustup run stable cargo test --locked --offline -p matrix-sdk --test integration --features testing media::
rustup run stable cargo test --locked --offline -p matrix-sdk-contentscanner --lib --features e2e-encryption
```

The integration run passed 7 focused SDK tests, 21 media integration tests and 11 scanner tests. Cases cover oversized headers and streams, an exact-limit body, redirect rejection, authenticated requests, cold version state, no 401 replay, scanner refusal, descriptor aliases, an ambiguous cache, valid and corrupt V2/FLOE bodies. They use local fixtures. Real matrix.beeper.com behaviour requires a signed-in device.
