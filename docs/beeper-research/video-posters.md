# Matrix video previews

## Observed and changed

In this fork native sending and sharing both called `MediaUploadingPreprocessor.generateThumbnailForVideo`. It sampled five seconds in. It now asks for the first oriented frame at time zero and relaxes forward tolerance only when an edit list has a gap. The video metadata and thumbnail metadata retain their own byte counts.

For received events, an explicit thumbnail may carry its own encrypted attachment. If absent or broken, a plain MXC can still have a server-generated thumbnail. The homeserver chooses that frame. It need not be frame zero. Encrypted originals without a thumbnail require opening the video before a frame can be extracted. This avoids quietly downloading an entire video on scroll.

[Build or upgrade the pinned SDK](../../Tools/SDKPatches/BeeperFLOE/video-poster.md) before using this branch. The SDK patch enforces the 4 MiB response limit while streaming, rejects original aliases and redirects, refuses unsupported scanner configurations and never sends a version-discovery or token refresh request to obtain a thumbnail. This path uses the first normal sync to establish versions. A normal session must be usable before remote thumbnails appear. The standard SDK media cache is keyed by MXC. It cannot establish which decryption descriptor produced the bytes.

The timeline, grouped media and shared media use one session-owned poster store. It uses complete descriptor identities for decoded images and scan results, checks image dimensions and downsamples to 640 pixels maximum. Concurrent requests for the same thumbnail share work. At most three independent poster fetches run at once per media loader. Cancellation prevents publication and queued starts. A fetch already crossing UniFFI can finish in the background. The store retains at most 16 thumbnail entries and 16 decoded first frames. It doesn't persist posters across launches.

Tapping a covered timeline video reveals its poster before opening playback. A scanner failure or unsafe result never grants access. Compact quotes and search rows use a video glyph because their model lacks the full guarded request. Playback uses the normal SDK fetcher and V2/FLOE validation. A remote viewer file bypasses the URL-only cache to prevent one descriptor from supplying another's decoded frame. This can require another download on reopening, including when the URL is unchanged. Only local outgoing echoes may read their queued file directly. The frame after an explicit open uses the existing file handle and does not start a second download.

## Checks

- The SDK setup suite passed 18 cases. Both binary slices were verified. The pinned Rust tests passed 7 bounded fetch, 21 media integration and 11 scanner cases.
- The iOS 27.0 iPhone 17 simulator passed 675 cases across 50 suites. They include changed descriptor, local echo, no first sync, cancellation, unreachable server, unknown or malformed dimensions, byte and pixel limits, oversized originals, broken thumbnails, gallery and shared visibility, native landscape and portrait video, and the three-request concurrency limit.
- The synthetic fixture `jelementSmokeVideoPoster` uses a real 160 × 90 H.264 clip for the yellow-centred frame, a missing poster with a play control, and a two-item gallery with a second, mocked server thumbnail in mint and purple. No credentials or network are involved. `jelementSmokeHiddenVideoPoster` begins covered and includes a server thumbnail after reveal.

### Simulator evidence

Inspected the [first frame and gallery](screenshots/video-light.png), [dark appearance](screenshots/video-dark.png) and [Accessibility Extra Large](screenshots/video-large.png). The first large-text reveal test exposed a misplaced accessibility target. A duplicate layout for the sender name had moved the button’s accessibility frame away from the rendered video. A native button and a container for the real controls corrected the hit test.

`JelementFeatureSmokeTests/testVideoPosterVisibility` passed in light, dark and Accessibility Extra Large after that change. It verifies a [covered video](screenshots/video-hidden.png) has no play action until [revealed](screenshots/video-shown.png), then checks the composer remains visible. The same [large-text action](screenshots/video-hidden-large.png) shows the [requested frame](screenshots/video-shown-large.png) without opening playback. The visual references for Beeper establish inline media and rounded bubbles, not the exact frame it chooses for every network. Frame zero for native sends is a fork decision.

The generated accessibility audits passed for the room video, gallery and shared video views. The room video audit also passed again with the native control. These audits do not establish actual VoiceOver navigation.

## On device

Try newly sent short, portrait, HDR and edited clips, encrypted Matrix videos and bridged FLOE videos in both directions. Test with a cold cache, reconnecting from airplane mode, the selective media setting, scanning enabled, full-screen playback, gallery scrolling and a local echo replaced while offline. The remote replacement may lose a queued thumbnail until sync. If a homeserver supplies neither a usable preview nor a permitted thumbnail route, expect a duration and play affordance until explicit playback. Check VoiceOver focus and data use. No live bridge or private content was used here.
