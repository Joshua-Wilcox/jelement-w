# Chat Info

## Reference and design

The [iOS bookmark recording](https://static.helpjuice.com/helpjuice_production/uploads/upload/image/13900/direct/1790004182975/Beeper%20iOS%20-%20Bookmarks.mp4) shows a tap on the conversation identity opening a grouped view. Around frame 180 there is a centred avatar and name, a member count, four rounded shortcuts, media, an editable label section, bookmarks and members. The view scrolls under a compact title. The public [guide](https://help.beeper.com/en_US/quick-references/bookmarks) confirms the bookmark entry point. This is an observed group chat. Direct-chat field order remains uncertain.

The fork uses the existing navigation stack, grouped iOS background, adaptive action buttons, the network name when available and a member count for groups. A [resolved one-to-one conversation](bridge-dms.md) says “Direct chat”. People still shows the real roster of a bridged room. The scrollable page keeps encryption and history badges, profile verification, member search, notification settings, chat backgrounds and local contacts. A room owner can add a topic through Edit. The label menu toggles existing labels and can create one with this chat already selected. Labels remain private to this account on this device.

## Correctness decisions

- Resolve the contact from the same summary used by the inbox. A bridged peer must match an actual joined member by Matrix ID. Never pick the first non-self member of a bot-assisted room. Unknown recipients do not gain personal profile or blocking actions. Existing room permissions, encryption and group verification checks remain authoritative.
- Archive follows the service snapshot and errors. An unrelated pending favourite or priority change leaves Archive available. Wait for the tag and its opposite to settle. After eight seconds, offer a persistent retry without replacing an ownership or mute alert. Cross-window tag coordination still requires verification.
- The SDK room-info stream already contains pinned event IDs. Display that count immediately, then prepare the pinned timeline on explicit tap. Fetching every pin to draw a count made offline failures look like permanent loading. The proxy now releases the task after failure so a second tap can try again. A pin whose body cannot be decrypted may still be counted.
- The first shortcut now opens [local chat search](../../Tools/SDKPatches/BeeperFLOE/room-search.md) in joined chats. Shared media and files keep their dedicated row. The earlier Chat Info captures predate the Search shortcut. The reference’s four-thumbnail strip requires a separate cached-media design.
- A temporary index gap after seeing a room summary clears contact-specific actions. When a bridge peer resolves, People remains accessible alongside Profile so another member’s verification violation stays visible. The same rule applies when the SDK labels the bot-assisted room as a DM.

## Acceptance

Launch `UI_TESTS_SCREEN=jelementSmokeChatInfo`. The fixture uses the real session navigation and a synthetic chat. The first 699-test pass included exact bridge identity, delayed and partial tag updates, clearing invalidated recipients, preserving unrelated warnings, label idempotence and failed writes. The simulator exercised Archive and restore, Low Priority and reversal, assignment to Projects, local contact rename and reset, and chat wallpaper save and cancel.

The first accessibility pass exposed no test failure. Visual inspection showed an overlarge avatar, excessive space in the action tiles and a never-ending pin count spinner with a failing timeline. The follow-up limits avatar scaling, preserves scalable button titles and tests failed pin preparation and retry.

After review, 704 unit tests in 53 suites passed. The fixtures cover a missing bridge summary while the bot is the only other member, both SDK DM classifications with a verified peer and a different member in violation, and failed then successful pinned timeline preparation. The iPhone 17 passed both member-profile navigation tests after the title change. The functional test without image comparisons uses the existing smoke launcher. The image baselines remain version-locked.

The first generated Chat Info accessibility audit passed. After that audit, shortcut buttons switched to a grid with a shared height per row for long titles. The inspected iOS 27.0 fixtures show [light](screenshots/chat-info-light.png), [dark](screenshots/chat-info-dark.png), [Accessibility Extra Large](screenshots/chat-info-large.png), [membership actions](screenshots/chat-info-labels.png) and [an empty pinned timeline](screenshots/chat-info-pins.png). Archive and restore, changing priority, [assigning labels](screenshots/chat-info-assigned.png) and opening the pinned list passed in all three appearances. With larger type, tests must scroll to pins and wait for the menu to finish dismissing. These images capture the Media shortcut before the separate search workstream.

Live device checks remain for bridge payloads, tag echoes between windows, slow sync, real media, VoiceOver, an iPad sidebar and missing keys. The installed iOS 27.0 simulator does not match the iOS 27.2 snapshot baseline.
