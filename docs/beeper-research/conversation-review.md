# Conversation appearance review and integration

11 December 2026. Independent source review of PR28 at84817f8f2 by GPT-6.2-Astra through Codex/T3. Parent GPT-6.1-Sol fixes the findings in subsequent commits. No build, simulator or snapshot comparison was performed by the reviewer.

| Finding | Parent resolution |
| --- | --- |
| Two44pt reaction controls plus3pt spacing overflow a90pt proposal | Collapse and add controls may occupy separate rows when their measured combined width cannot fit. New six-reaction test covers collapsed and expanded states with both controls present. |
| Direct preview mutates isDM on a group proxy and queued room-info resets it | The preview passes a real direct-room mock with self and Alice to the TimelineViewModel mock constructor. |
| Smoke reactions do not toggle and five keys never exercise expand/collapse | Six distinct keys, current-user attribution and a deterministic toggle publish updated timeline items. |
| New/changed TestablePreview snapshots lack matching references | Still pending27.2 runtime/device. Installed27.0 is useful for simulator acceptance but cannot establish repository golden parity. Do not silently record the wrong runtime as matching. |

The parent registered jelementSmokeTimelineAppearance in all three fixture routing points. Launch with UI_TESTS_SCREEN=jelementSmokeTimelineAppearance. It includes group text, replies, rich text/link/emoji, reactions, failed send and unsafe file. Existing voice timeline, Files and recording fixtures cover those independent paths. Wallpaper is also a static preview state, not configured in this runtime room.

Source review found critical scan fill/border retain precedence and calculated outgoing body/timestamp contrast6.67:1/5.95:1. No added proprietary assets, SDK/media/voice decoding changes or gesture-handler changes. Runtime remains required for narrow/RTL/accessibility sizes, VoiceOver, selected/focused/pinned rows, reactions, scroll anchoring, Reduce Motion and real FLOE/voice controls.

A pre-existing ContentScanningView same-event source-change risk was observed: previous verdict/completion may survive a changed source. It is independent of the style diff and remains a separate follow-up; no claim that resolved critical warnings are hidden by blue/white styling.
