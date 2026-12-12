# Bridge network labels

## Verified wire format

The pinned mautrix [event types](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/type.go) and [content](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/state.go#L248-L270) define `m.bridge` and `uk.half-shot.bridge`. The portal emits both with the same key and payload [at creation](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/portal.go#L5899-L5922) and [on updates](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/portal.go#L4882-L4939). The key may be empty.

[BridgeName.AsBridgeInfoSection](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/networkinterface.go#L187-L214) maps `BeeperBridgeType` to `protocol.id` and `DisplayName` to optional `protocol.displayname`. The [Signal connector](https://github.com/mautrix/signal/blob/main/pkg/connector/connector.go) supplies `signal` and `Signal`. Connectors may customise portal metadata. The ID identifies bridge software. Different implementations of one service can have different IDs, and a shared implementation can cover multiple services. The separate `network` section can describe a parent workspace.

## Local projection policy

- Match filters by exact, case-sensitive `ChatNetwork.id`. Use only the protocol label for `name`. Require a plausible bridge bot Matrix ID and an ASCII identifier of 1–128 bytes starting with a letter or digit, allowing letters, digits and `-._/`. Reject labels over 128 UTF-8 bytes or containing control or format characters. Collapse whitespace and require 1–32 characters. These are local limits.
- Reduce state before timeline by room, event type and state key. Empty content clears that entry. Leave clears the room. Equivalent aliases and different bridges can agree. Every active entry must supply the same ID and sanitised label, otherwise the network is nil. One unchanged alias can remain after the other clears. DM and group recognition use the existing bot, room type and membership rules independently.
- The existing classic-sync reader rebuilds this in memory. Missing, disabled or pending metadata yields no label. No extra requests, storage or writes. Local contact overrides preserve the network. Room state is an untrusted display hint and proves neither account identity nor sender trust. Ignore channel, receiver, avatars and URLs. Tests use synthetic Matrix events shaped from the public source. Hosted payloads and account matching remain unverified.

## Home and Menu

The [iPhone gallery](https://apps.apple.com/us/app/beeper-every-chat-in-one-app/id6499013100) shows small badges on avatars. The [inbox guide](https://help.beeper.com/en_US/quick-references/inbox-tips-and-tricks-all-apps-guide) documents network and chat filters. This fork uses a coloured initial and a spoken network name, avoiding proprietary artwork. The network control sits next to Unread and Pinned. Selecting a network keeps the current folder and filters. Choosing another folder from the title clears the network. The Menu shortcut opens that network in Inbox. The close button clears active filters without abandoning the folder.

The complete joined-room index supplies these intersections. When viewing a label, the membership is the set the user chose, including Low Priority or archived members. The network Inbox excludes archived rooms and respects the Low Priority preference. A separate utility queue coalesces bursts of room updates before computing the network list. When several protocol IDs advertise the same name, both selectors add the protocol ID to the name. This distinguishes them without implying knowledge of an account or its owner.

The test networks Relay and Origin are synthetic. The folder test selects Relay, applies Groups, opens Weekend, switches to Origin to find a Low Priority chat and clears the selection. The exact bridge names, label ambiguity and contrast over real profile photos still need a device check. Actual protocol coverage and individual account identity cannot be proven with these fixtures. No network-specific receipt or delivery claims are inferred.

## Verification on iPhone 17, iOS 27.0

The review exposed a stale Low Priority preference, ambiguous names and a discrepancy between unread dots and unread filtering. The 291-test, 23-suite run covered the repaired cases, including changing preferences during an active network filter. The notification, mute and manual unread rules now come from the same function for the row dot and the indexed filter.

Pin reordering passed with badges. The network and label sequence passed twice. The second pass additionally checked the spoken name of the network on a visible chat. A repeat Menu test timed out looking up the SwiftUI tab by identifier. Identifying the tab by either that identifier or its accessible Menu label worked and the full label-creation and Spaces navigation test passed. Manual VoiceOver and physical devices remain outstanding. These synthetic samples have no personal content.

| Inbox | Dark | Accessibility Extra Large |
| --- | --- | --- |
| ![Pin badges](screenshots/networks-light.png) | ![Dark badges](screenshots/networks-dark.png) | ![Large text](screenshots/networks-large.png) |

| Network selection | Intersection with a label | Menu |
| --- | --- | --- |
| ![Network](screenshots/network-selected.png) | ![Network within a label](screenshots/network-label.png) | ![Menu](screenshots/network-menu.png) |
