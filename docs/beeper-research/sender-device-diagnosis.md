# Sender and device owner mismatch

**First check on the phone.** Is the message readable with a red question mark beside the timestamp? Tap the send info and compare the wording below. Check whether it recurs on incoming messages in known bridged chats and whether it also appears on incoming messages in a known native encrypted Matrix chat. A pending local echo is an invalid control.

**Assessment.** High confidence in the code path. A shared bridge bot session is a strong explanation if the pattern is confined to bridged senders. The report alone cannot establish who encrypted a particular event. No account, server, installed binary or live event was inspected.

## Why a bridge can trigger it

[Matrix application services](https://spec.matrix.org/latest/application-service-api/#identity-assertion) can act as virtual users (ghosts) representing remote participants. [Matrix device keys](https://spec.matrix.org/latest/client-server-api/#post_matrixclientv3keysupload) bind a device to a user. Permission to send as a ghost does not make that ghost the owner of the bot's encryption device.

The [mautrix FAQ](https://docs.mau.fi/bridges/general/troubleshooting.html) lists this exact warning. The bot encrypts messages for multiple sending accounts using its own session. Each ghost can therefore differ from the session owner, repeatedly. Self-signing the bot leaves that difference intact. [Beeper lists its bridges](https://developers.beeper.com/open-source/) for both Cloud and On-Device Connections. That establishes plausibility only. Neither the homeserver domain nor the network name identifies a particular deployment or encryption path.

[MSC4350](https://github.com/matrix-org/matrix-spec-proposals/pull/4350) proposes explicit appservice encryption impersonation. The pinned comparison below has no delegation exception. A client would need SDK-validated authorisation for the particular sender and encryptor. Room state such as `m.bridge`, `uk.half-shot.bridge`, a bridgebot field or account status provides [context](state-protocols.md), never that proof.

## What this build checks

Paths below are relative to the warmed SDK at `.sdk-build/matrix-rust-sdk` (components 26.12.02, Rust `058d6ce64b4cfa815fc7e4074392243108f5e5a3`, local FLOE changes) or the app checkout.

1. SDK `crates/matrix-sdk-crypto/src/machine/mod.rs:2060–2086,2286–2297,2327–2406` decrypts with the inbound Megolm session and checks its sender data against the event envelope. In `get_room_event_verification_state`, a **known** owner user ID different from `event.sender` yields `Unverified(MismatchedSender)` and no device ID. This compares users, not device ID strings. Unknown owner, unsigned device, changed identity and missing session are distinct cases.
2. App `ElementX/Sources/Application/Settings/AppSettings.swift:365–366` defaults signed-device isolation off. `ElementX/Sources/Services/Client/ClientFactory.swift:150–157` selects `.untrusted` in that case, allowing readable content with a warning. Isolation selects `.crossSignedOrLegacy`, which rejects this mismatch even for legacy sessions with `SenderIdentityNotTrusted`. SDK `crates/matrix-sdk-crypto/src/types/events/utd_cause.rs:195` groups this under Malformed. That category alone cannot diagnose a mismatch. Leave settings unchanged.
3. SDK `crates/matrix-sdk-common/src/deserialized_responses.rs:124,185` maps both strict and lax shields to red. `crates/matrix-sdk-ui/src/timeline/event_item/mod.rs:444–491,991` returns no shield for local echoes, unencrypted rooms or unable-to-decrypt items. `bindings/matrix-sdk-ffi/src/timeline/mod.rs:1677` exposes this through generated `bindings/apple/generated/swift/matrix_sdk_ffi.swift:8634,47564` (`getShields`, `ShieldState.red`) and `matrix_sdk_ui.swift:1630` (`TimelineEventShieldStateCode.mismatchedSender`).
4. Under `ElementX/Sources/Services/Timeline/`, `TimelineItemProxy.swift:174` asks for `strict: false` (display only). `TimelineItems/RoomTimelineItemFactory.swift:819` and `TimelineItemContent/EncryptionAuthenticity.swift:41,62,94` preserve the colour and select the help icon and `L10n.cryptoEventAuthenticityMismatchedSender`. Under `ElementX/Sources/Screens/Timeline/`, `View/Style/TimelineItemSendInfoLabel.swift:55,79,167` exposes the message and sends the tap. `TimelineViewModel.swift:769,1133` presents the alert title. Check mixed states separately because the label prioritises authenticity over forwarder information while the tap handler checks forwarder first.

`ElementX/Sources/Generated/Strings.swift:988` resolves `crypto_event_authenticity_mismatched_sender` from `ElementX/Resources/Localizations/en.lproj/Localizable.strings:436`:

> The sender of the event does not match the owner of the device that sent it.

## Private triage and safe follow-up

- Compare existing recent and historical items locally. Keep only app version, isolation setting if known, bridged/native/unknown, incoming/own synced, recent/history, readable/undecryptable and exact warning category. No screenshots, logs, event JSON, contents, identifiers, keys or tokens. Missing controls stay unknown.
- A history-only pattern warrants checking backfill and session provenance. A native mismatch or unexpected change warrants treating attribution as suspect. A misconfigured sender or relabelled encrypted event can produce the same comparison. Confirm sensitive requests independently before acting. An undecryptable placeholder needs separate triage.
- The app can explain that a bridge may encrypt for several people and that the sender remains unconfirmed. Keep the red indicator, exact warning, accessibility and trust policy everywhere. No allowlist, automatic trust, session reset or key recovery as a fix. Correct attribution requires matching sender-owned sessions or supported verifiable delegation.
- Before any UI change, use synthetic fixtures for matched, mismatched, unknown and undecryptable items with absent, plausible and misleading bridge metadata. Check identical red severity for native and bridged mismatches, alert and VoiceOver agreement, forwarder/send-failure precedence and unchanged isolation behaviour. No runtime tests were performed for this source trace.
