# Bridge network labels

## Verified wire format

The pinned mautrix [event types](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/type.go) and [content](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/event/state.go#L248-L270) define `m.bridge` and `uk.half-shot.bridge`. The portal emits both with the same key and payload [at creation](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/portal.go#L5899-L5922) and [on updates](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/portal.go#L4882-L4939). The key may be empty.

[BridgeName.AsBridgeInfoSection](https://github.com/mautrix/go/blob/52d76808b8d185a89076fa360a31bd995e2d6580/bridgev2/networkinterface.go#L187-L214) maps `BeeperBridgeType` to `protocol.id` and `DisplayName` to optional `protocol.displayname`. The [Signal connector](https://github.com/mautrix/signal/blob/main/pkg/connector/connector.go) supplies `signal` and `Signal`. Connectors may customise portal metadata. The ID identifies bridge software. Different implementations of one service can have different IDs, and a shared implementation can cover multiple services. The separate `network` section can describe a parent workspace.

## Local projection policy

- Match filters by exact, case-sensitive `ChatNetwork.id`. Use only the protocol label for `name`. Require a plausible bridge bot Matrix ID and an ASCII identifier of 1–128 bytes starting with a letter or digit, allowing letters, digits and `-._/`. Reject labels over 128 UTF-8 bytes or containing control or format characters. Collapse whitespace and require 1–32 characters. These are local limits.
- Reduce state before timeline by room, event type and state key. Empty content clears that entry. Leave clears the room. Equivalent aliases and different bridges can agree. Every active entry must supply the same ID and sanitised label, otherwise the network is nil. One unchanged alias can remain after the other clears. DM and group recognition use the existing bot, room type and membership rules independently.
- The existing classic-sync reader rebuilds this in memory. Missing, disabled or pending metadata yields no label. No extra requests, storage or writes. Local contact overrides preserve the network. Room state is an untrusted display hint and proves neither account identity nor sender trust. Ignore channel, receiver, avatars and URLs. Tests use synthetic Matrix events shaped from the public source. Hosted payloads and account matching remain unverified.
