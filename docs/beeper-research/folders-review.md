# Folders and Menu acceptance

Beeper's [label instructions](https://help.beeper.com/en_US/quick-references/how-to-create-and-manage-labels) show chat selection followed by name, colour and icon. Its [inbox guide](https://help.beeper.com/en_US/quick-references/inbox-tips-and-tricks-all-apps-guide) documents the shortcut filters and archive returns. The [iPad evidence](ios-evidence-review.md) shows the blue draft prefix. Here the title switches folders. Menu uses a native grouped list, with Spaces reachable below quick filters. The editor has a searchable multi-select list and a separate appearance page.

| View | Light | Dark | Accessibility Extra Large |
| --- | --- | --- | --- |
| Menu | ![Menu](screenshots/menu-light.png) | ![Dark menu](screenshots/menu-dark.png) | ![Large menu](screenshots/menu-large.png) |
| Label picker | ![Picker](screenshots/editor-light.png) | ![Dark picker](screenshots/editor-dark.png) | ![Large picker](screenshots/editor-large.png) |

| Choose a folder | Drafts | Name and colour |
| --- | --- | --- |
| ![Folder menu](screenshots/title-menu.png) | ![Two draft previews](screenshots/draft-folder.png) | ![Label customisation](screenshots/label-customisation.png) |

* On iPhone 17, iOS 27.0, launch `jelementSmokeInbox`, `jelementSmokeInboxMenu` or `jelementSmokeLabelPicker` via `UI_TESTS_SCREEN`. Menu and the picker can run alone for visual checks. Use the full Inbox fixture for navigation.
* Four interaction tests passed on the first integrated candidate. They cover archive → restore → Drafts → Inbox, labels including a Low Priority member plus creating and opening a label and visiting Spaces, priority/read round-trip, and pin reordering/filtering. Light, dark and accessibility renders were inspected for all three fixtures. All data is synthetic. The standalone fixtures predate the network filter.
* The initial 272-test run included label file protection/recovery, membership changes during selection, stale saves, indexed pin removal and partial unread/restore failure. The follow-up separates loading from an empty archive, allows removal of explicitly unavailable members and disconnects the Space selection callback before clearing the sidebar. A temporarily absent room remains a member. Normal full-index delivery omits left rooms, so some unavailable IDs can remain until the label is deleted or that room is visible again.
* Labels never write account data. The file is scoped to a session directory and persists across normal relaunch. Reinstall or logout can remove it. Draft previews cover locally indexed main-room text and reply drafts. A pending Archive keeps its last confirmed placement and remains subject to the [archive constraints](archive-correctness.md).

### Review follow-up

All 276 tests in 21 suites passed after the review changes. The additional cases cover delayed and incomplete archive evidence, failure followed by recovery in both Menu and Home, and explicit removal of an unavailable label member. On a dedicated iPad Pro 13-inch simulator running iOS 27.0, `testReturnToMenuFromSelectedSpace` opened a Space in the detail pane, returned from the sidebar to Menu and reopened Spaces with the selection cleared. This catches a synchronous callback during detail teardown. The screenshots show the pre-polish Space header and empty detail.

| Open beside sidebar | Reopened after Back |
| --- | --- |
| ![Selected Space](screenshots/spaces-sidebar.png) | ![Reopened](screenshots/spaces-return.png) |

The first repeat of the iPhone Menu test reached its five-second limit before the first tab lookup succeeded. The subsequent run saw the mock tab about 13 seconds after XCTest started querying. Only the initial launch checks now allow up to 20 seconds, matching the existing Low Priority smoke test. Subsequent actions keep their original timeouts. This is simulator automation timing. It does not measure app launch time on a phone.

Both post-review iPhone flows then passed, exercising Menu, label creation, Spaces navigation, archive, restore and Drafts.
