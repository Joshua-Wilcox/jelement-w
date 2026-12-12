# Arranging and deleting labels

[Beeper’s iOS guide](https://help.beeper.com/en_US/quick-references/how-to-create-and-manage-labels) places Edit and Delete in the selected label’s title menu. Removing a label keeps its chats and contacts. The [iOS 4.3.1 release](https://www.beeper.com/changelog/ios/4.3.1-22486) describes reordering Spaces. Applying this gesture to a personal label list is a fork choice.

## On this iPhone

Open Menu and use Reorder beside Labels. Changes take effect immediately. VoiceOver actions include Move label up and Move label down where applicable. Long-press a label in Menu or open its title in Chats to edit or delete it. Delete asks for confirmation. Labels with the same name get a number to distinguish them in selectors and in the confirmation. Returning to Inbox after deletion never deletes or leaves a Matrix room.

## Data and recovery

The account’s existing protected property list already stores labels in order. A move checks the captured UUID sequence and uses the latest values so membership and name changes survive. A competing order change ends reordering. Confirmation captures the label including its membership so an intervening edit prevents deletion. The store compares current disk contents with its published state before writing atomically and publishes only on success. This protects against detected stale changes within the app. There is no distributed transaction or protocol write. Test after relaunch and account switch on device.

## Regression coverage

Run `InboxLabelStoreTests`, `InboxLabelEditorScreenViewModelTests`, `InboxMenuScreenViewModelTests`, `HomeScreenViewModelTests`, `RoomDetailsScreenViewModelTests`, `InboxFolderTests`, `InboxSelectionTests` and `RoomListFiltersStateTests`. The mock iPhone flows use `UI_TESTS_SCREEN=jelementSmokeInbox`. Check the two lists in both orders, cancel before deleting, and exercise both context and title menu deletion.

[Reorder handles](screenshots/arrange-labels.png) · [Reordered list in dark mode](screenshots/arranged-labels-dark.png) · [Context menu](screenshots/label-menu-dark.png) · [Confirmation](screenshots/confirm-label-removal.png)

[Large text drag handles](screenshots/arrange-labels-large.png) · [Large text confirmation](screenshots/confirm-label-large.png)

The first implementation mounted a separate list when editing. The iOS 27.0 simulator showed Done without any drag handles. Keeping a single collection and disabling moves outside edit mode restored the native handles. At Accessibility Extra Large, the test scrolls the drag source, target and header into the visible area together. When viewing a label, the title menu puts the label list immediately under Inbox so switching between labels takes less scrolling. The main Inbox keeps its default destinations first.

[Switch labels](screenshots/label-switch.png) · [Switch labels at larger text sizes](screenshots/label-switch-large.png)

The iPhone 17 simulator ran 161 focused unit cases. Three interactions passed in light, dark and Accessibility Extra Large. Drag Projects above Weekend, then switch from Projects to Weekend. Cancel deletion on Home before confirming and check the chats remain. Delete from the Menu separately. The Menu accessibility audit and four related flows covering Chat Info, labels, network intersection and multi-select passed. The system alert now defers clearing its binding until after the view update. Both final appearance runs completed without a publication warning. Device VoiceOver, persistence after a real app restart and iPad drag ergonomics need separate checks.
