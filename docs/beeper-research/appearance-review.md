# iOS appearance and composer review

The June [iOS interface post](https://blog.beeper.com/2026/06/23/beeper-june/) and the [iPhone release gallery](https://apps.apple.com/us/app/beeper-every-chat-in-one-app/id6499013100) informed the controls. See S04 and S06 in [the evidence index](../beeper-parity.md). In the reference the composer separates a round attachment button from the input capsule, the sent text has a blue fill, and the active send control is a blue circle. The header in the reference is more centred. Our existing room navigation and call action are still present. Our adaptive dark appearance, avatar badges, preference layout and colour values are original decisions.

## Behaviour

- The app installs action colours at startup through Compound's SwiftUI and UIKit token overrides in JelementStyle. Success and critical semantic colours, trust, content scanning, authentication and room backgrounds keep their own behaviour. Inbox and Spaces no longer use the gradient toolbar. The split-view detail prompt is neutral. Menu labels and networks share the same surface as list rows.
- The text field, plus, microphone and send button have separate 44 pt targets. Reply and edit banners reserve space for dismissal. Voice notes retain tap to record, pause, preview, resume, delete and send. The timer and waveform stack at larger text sizes. VoiceOver can adjust preview progress in 5% steps.
- One review found that a cursor-centred hit region could exceed the waveform by 25 pt. The active area now moves inside the track and only its visible marker sits at the edge. A second review caught the initial drag requirement and weak contrast. The unplayed bar colours now contrast with the played bars by 3.22 to 1 in light mode and 3.30 to 1 in dark mode. These are token calculations, not rendered-pixel measurements.
- The smoke coordinator uses generated samples. Its first 80-sample input showed silence padding in the live canvas. Real recorded previews use an audio file. A longer deterministic pattern now fills the fixture and supports inspecting seek position.

## Simulator evidence

The final combined run passed 475 tests in 33 suites, including waveform geometry, composer state, drafts, voice, room navigation, Home and notification settings. The previous two runs had the same count. Five iPhone flows passed together before the last contrast and direct-drag change. Those included the label editor, swipe preferences and Archive, Low Priority, voice summaries and pause/resume/delete. The strengthened voice flow ran again after that change.

On iOS 27.0 the iPhone 17 test flow paused, scrubbed towards both ends without a preliminary tap, resumed, deleted and explicitly sent a second synthetic recording. It checked the seek ranges and that no gesture triggered Send early. All three runs passed. The iPad Pro 13-inch flow selected a space, backed out to Menu and reopened Spaces. The rail uses an icon, so an automated search for the word Menu on the initial iPad screen missed. I checked the actual render. The narrow sidebar still shortens long chat names at default size. Accessibility Extra Large moves timestamps to a new line and the phone pin banner needs a more flexible preview.

| Mock screen | Light | Dark | Accessibility Extra Large |
| --- | --- | --- | --- |
| Conversation and composer | [Room](screenshots/composer-room.png) | [Recording](screenshots/composer-recording-dark.png) | [Preview](screenshots/composer-waveform-large.png) |
| Navigation and settings | [iPad](screenshots/detail-pad.png) | [Preferences](screenshots/settings-blue.png) | [Menu](screenshots/menu-blue-large.png) |

The screenshots show different states on purpose. They contain mock data. They are acceptance evidence, not the iOS 27.2 golden snapshots. A real microphone, keyboard interruptions, VoiceOver focus, actual uploads and minimum supported iOS still need a device check.
