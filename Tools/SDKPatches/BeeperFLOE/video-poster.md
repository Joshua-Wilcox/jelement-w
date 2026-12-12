# Candidate video poster API

Local iOS fork only, based on Rust SDK `058d6ce64b4cfa815fc7e4074392243108f5e5a3` with the existing FLOE patches. The manifest does not apply this candidate. Expected UniFFI Swift signature, pending generation and build:

```swift
func getVideoPosterThumbnail(videoSource: MediaSource, thumbnailSource: MediaSource?, width: UInt64, height: UInt64) async throws -> Data
```

Pass the original descriptors and dimensions in 1...2048. A distinct explicit poster uses its own file endpoint and existing V2/FLOE decryptor through EOF. Only a plain video without a poster uses the scaled, non-animated thumbnail endpoint. Local, invalid and aliased sources fail closed. The scanner and other fetchers without explicit support reject the operation. Keep download preferences and image decoding limits in the app. On failure retain the placeholder.

The native request skips the media cache, URI/error tracing and SDK retry loop. It uses the existing client, authentication and concurrency limit. The 4 MiB cap covers the delivered HTTP body, including error bodies. A local 413 aborts oversize reads before appending the offending chunk. Transport buffers, redirects, decoded pixels and total process memory are outside that cap.

Before integration run the matrix-sdk `video_poster_` fixtures and matrix-sdk-ffi `test_set_content_scanner_sets_media_fetcher`. Verify generated bindings and loopback V2/FLOE success, corrupt EOF rejection, cache isolation and request counts. Static checks alone do not verify those behaviours.
