# Pin and Low Priority changes

A chat can be pinned or Low Priority. Each action changes the existing Matrix tag through the SDK. [The pinned SDK setters](https://github.com/matrix-org/matrix-rust-sdk/blob/058d6ce64b4cfa815fc7e4074392243108f5e5a3/crates/matrix-sdk/src/room/mod.rs#L1855-L1895) can add a tag before removing its opposite. HTTP success can precede the local sync update, and a failed second operation can leave both tags in the account.

## Why the app tracks an outstanding action

A session owns one `RoomTagService`. It claims a room before the asynchronous room lookup. Other chats and other signed-in sessions stay independent. Home and Chat Info subscribe to the same current values. A confirmed prior state in both SDK sources can make a stale tap redundant. During an actual write, the service watches for a transition to the complete requested state in room info or the full summary index. An unchanged cached row cannot confirm a new write.

If a sync update is late, the screen offers a retry after eight seconds. A failure retains the requested action and the room so another window can finish it. Dismiss is available for an initial failure, including a partially applied write. Dismissing forgets the recovery action and leaves both Matrix tags as reported by the SDK. Retrying repeats the intent and never silently inverts a partial update. A successfully accepted change still awaiting confirmation stays protected from conflicting writes.

Explicit departure disposes of a pending action. An empty refresh alone cannot prove departure. Pending actions live in memory. A task that already reached the server cannot be withdrawn by closing a window. The next login or launch reads the resulting Matrix state.

## Changing the order of pins

A drag carries the room ID, its position and a grid token visible only to this process. Changing the order or entering Select Chats gives the grid a new token. The drop requires both chats, a matching position and no pending change to either one. An incoming update that moved the source cancels the drop. The user can try again with the current order. This order stays in account preferences on this device. Favourite membership still comes from Matrix.

## What happens after an error

A short-lived matching update during a write can be superseded by a partial change. While the setter is still running, each distinct pair of tag values supersedes the previous observation. A failed write with conflicting information keeps its recovery action. If both sources now show the requested tags the operation is already complete. An unavailable lookup offers Retry. A known invite, knock, departure or ban clears the action because the user cannot change the joined chat's tags.

## Acceptance

`RoomTagServiceTests` uses synthetic room info, index updates, setter results and a manually fired timer. `jelementSmokeTagRecovery` exercises a failed pin followed by an explicit retry. Repeat on the phone with delayed sync, interrupted connectivity and a second client. Check that a successful transition leaves exactly the intended tag and leaves notification policy unchanged.

On the iOS 27.0 simulator 203 tests in 15 suites passed, including an update that supersedes a matching echo, explicit membership loss and a transient lookup failure. Six fixture flows covered Chat Info shortcuts, pin filtering, drag, tag recovery, moving to Low Priority and back, and selecting pinned and ordinary chats together. Drag and retry passed in light, dark and accessibility extra large. The lifted tile now has its own opaque surface so chat names underneath cannot show through it. I repeated the recovery flow and inspected the long press in all three appearances after that change.

[Reordered pins](screenshots/pin-drag.png) · [Lifted pin](screenshots/pin-lift.png) · [Retry in dark mode](screenshots/pin-retry-dark.png) · [Large text menu](screenshots/pin-lift-large.png) · [Large text retry](screenshots/pin-retry-large.png)
