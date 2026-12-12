# Local draft previews

Home can subscribe once per active session to `userSession.composerDraftPreviews.snapshotsPublisher`. The publisher exposes its current dictionary through `.value` and emits replacements keyed by Matrix room ID. Use the presence of a preview for the local Drafts filter and its `plainText` for the row. An absent entry means this index has no eligible preview.

The index includes confirmed main-room text messages and replies. It flattens rich text to one line, trims whitespace, and limits previews to 160 characters. It excludes edits, empty text, attachment drafts and thread composers. The SDK keeps the original draft body, formatting and reply target, and uses a distinct storage key for each thread. An older SDK draft enters the index when that composer opens successfully.

Each signed-in account and homeserver uses the session directory allocated for its SDK store. The index uses atomic writes with iOS file protection until first user authentication and inherits backup exclusion from the session directory. Logout and clearing the SDK caches invalidate the published snapshots and remove the file. If the app stops during an SDK mutation, the affected room preview is rediscovered on open. A failed SDK operation keeps the last confirmed preview.

An accepted text send or edit can clear its own saved draft after navigation. Later text in the same composer is kept, and a write from another composer in that room supersedes the older send's right to clear the stored draft. These operations are device-local.

Inbox fixtures can inject a store through `UserSessionMock(.init(composerDraftPreviews: …))`.

```swift
let previews = ComposerDraftPreviewStore(initialPreviews: [
    "!planning:example.org": .init(plainText: "Are we still meeting at three?", kind: .message),
    "!travel:example.org": .init(plainText: "I can take the earlier train.", kind: .reply)
])
```
