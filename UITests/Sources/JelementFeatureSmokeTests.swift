//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import XCTest

@MainActor
final class JelementFeatureSmokeTests: XCTestCase {
    private enum Constants {
        static let foundationRoomName = "Foundation 🔭🪐🌌"
        static let secondFoundationRoomName = "Second Foundation"
        static let bridgedContactName = "Alex Rivera"
        static let overriddenContactName = "Alex (Work)"
        static let profileOverrideName = "Alex Custom"
        static let timeout: TimeInterval = 5.0
    }
    
    override func setUp() async throws {
        continueAfterFailure = false
    }
    
    // MARK: - Session Navigation, Filters, Room Details & Member Profiles
    
    func testReplyHistoryPreservesComposer() {
        let app = Application.launchForSmokeTest(.jelementSmokeReplyHistory)
        let latest = element(containing: "A flat white please!", in: app)
        XCTAssertTrue(latest.waitForExistence(timeout: Constants.timeout))
        attachScreen("Linked messages")
        latest.swipeRight(velocity: .slow)
        let history = app.buttons["Reply history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: Constants.timeout))
        let input = app.textViews[A11yIdentifiers.roomScreen.messageComposer]
        XCTAssertTrue(input.waitForExistence(timeout: Constants.timeout))
        input.tap(.center)
        input.typeText("Got it")
        attachScreen("Composer with history")
        history.tap(.center)
        let sheet = app.navigationBars["Reply history"]
        XCTAssertTrue(sheet.waitForExistence(timeout: Constants.timeout))
        let original = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Shall we meet at the station?")).firstMatch
        let middle = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Yes, by platform two.")).firstMatch
        XCTAssertTrue(middle.waitForExistence(timeout: Constants.timeout))
        scrollToElement(original, in: app)
        XCTAssertTrue(original.isHittable)
        attachScreen("History of five replies")
        original.tap(.center)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(history.waitForExistence(timeout: Constants.timeout))
        XCTAssertEqual(input.value as? String, "Got it")
        attachScreen("Draft after jump")
    }
    
    func testRoomHeaderAndPinnedMessages() {
        let app = Application.launchForSmokeTest(.jelementSmokeTimelineAppearance)
        let header = app.buttons[A11yIdentifiers.roomScreen.name]
        let viewAll = app.buttons["View All"]
        let newest = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The café opens at ten.")).firstMatch
        let oldest = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Can we meet by the station?")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(viewAll.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(newest.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(header.isHittable)
        XCTAssertTrue(viewAll.isHittable)
        XCTAssertGreaterThanOrEqual(viewAll.frame.width, 44)
        XCTAssertGreaterThanOrEqual(newest.frame.height, 44)
        attachScreen("Room title and second pin")
        newest.tap(.center)
        XCTAssertTrue(oldest.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(newest.exists)
        attachScreen("First pin after next")
        oldest.tap(.center)
        XCTAssertTrue(newest.waitForExistence(timeout: Constants.timeout))
        attachScreen("Oldest pinned message revealed")
    }
    
    func testSessionNavigationRoomDetailsAndMemberProfile() {
        let app = Application.launchForSmokeTest(.jelementSmokeSession)
        
        let foundationRoom = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.foundationRoomName)]
        let bridgedRoom = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.bridgedContactName)]
        XCTAssertTrue(foundationRoom.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(bridgedRoom.waitForExistence(timeout: Constants.timeout))
        
        // Filtering by DMs keeps the Beeper-bridged DM and hides group rooms.
        let peopleFilter = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'DMs'")).firstMatch
        XCTAssertTrue(peopleFilter.waitForExistence(timeout: Constants.timeout))
        peopleFilter.tap(.center)
        
        XCTAssertTrue(foundationRoom.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(bridgedRoom.exists)
        
        let clearFiltersButton = app.buttons["Clear filters"]
        XCTAssertTrue(clearFiltersButton.waitForExistence(timeout: Constants.timeout))
        clearFiltersButton.tap(.center)
        XCTAssertTrue(foundationRoom.waitForExistence(timeout: Constants.timeout))
        
        // Open the room and verify timeline accessibility exposes messages.
        foundationRoom.tap(.center)
        let roomHeader = app.buttons[A11yIdentifiers.roomScreen.name]
        XCTAssertTrue(roomHeader.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[Constants.foundationRoomName].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(element(containing: "Hey there 👋", in: app).waitForExistence(timeout: Constants.timeout))
        
        // Open room details and navigate into room members list.
        roomHeader.tap(.center)
        let peopleButton = app.buttons[A11yIdentifiers.roomDetailsScreen.people]
        scrollToElement(peopleButton, in: app)
        peopleButton.tap(.center)
        
        let aliceMember = app.buttons[A11yIdentifiers.roomMembersListScreen.member("@alice:matrix.org")]
        let bobMember = app.buttons[A11yIdentifiers.roomMembersListScreen.member("@bob:matrix.org")]
        XCTAssertTrue(aliceMember.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(bobMember.waitForExistence(timeout: Constants.timeout))
        
        // Search filters the member list down to Alice only.
        let memberSearch = app.searchFields.firstMatch
        XCTAssertTrue(memberSearch.waitForExistence(timeout: Constants.timeout))
        memberSearch.clearAndTypeText("alice\n", app: app)
        
        XCTAssertTrue(bobMember.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(aliceMember.waitForExistence(timeout: Constants.timeout))
        
        // Open member action sheet and view profile details.
        aliceMember.tap(.center)
        let viewProfileButton = app.buttons[A11yIdentifiers.manageRoomMemberSheet.viewProfile]
        XCTAssertTrue(viewProfileButton.waitForExistence(timeout: Constants.timeout))
        viewProfileButton.tap(.center)
        
        XCTAssertTrue(app.staticTexts["Alice"].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["@alice:matrix.org"].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.roomMemberDetailsScreen.directChat].waitForExistence(timeout: Constants.timeout))
        
        // Unwind back to the chats list.
        tapBackButton(labeled: "People", in: app)
        let cancelSearch = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Cancel' OR label == 'Close'")).firstMatch
        if cancelSearch.exists, cancelSearch.isHittable {
            cancelSearch.tap(.center)
        }
        tapBackButton(labeled: "Chat Info", in: app)
        tapBackButton(labeled: "Chat", in: app)
        if UIDevice.current.userInterfaceIdiom == .phone {
            tapBackButton(labeled: "Inbox", in: app)
        }
        XCTAssertTrue(foundationRoom.waitForExistence(timeout: Constants.timeout))
    }
    
    func testMoveChatToLowPriorityAndBack() {
        let app = Application.launchForSmokeTest(.jelementSmokeSession)
        let room = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.foundationRoomName)]
        XCTAssertTrue(room.waitForExistence(timeout: 20))
        room.press(forDuration: 1)
        app.buttons["Mark as unread"].tap()
        room.press(forDuration: 1)
        app.buttons["Mark as read"].tap()
        room.press(forDuration: 1)
        app.buttons["Pin"].tap()
        room.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Mark as unread"].exists)
        XCTAssertTrue(app.buttons["Unpin"].exists)
        let move = app.buttons["Move to Low Priority"]
        XCTAssertTrue(move.waitForExistence(timeout: Constants.timeout))
        attachScreen("Inbox actions")
        move.tap()
        XCTAssertTrue(room.waitForNonExistence(timeout: Constants.timeout))
        
        tapFilter("Low Priority", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Weekend reading")].exists)
        attachScreen("Low Priority chats")
        
        room.press(forDuration: 1)
        let restore = app.buttons["Move to Inbox"]
        XCTAssertTrue(restore.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons["Pin"].exists)
        attachScreen("Low Priority actions")
        restore.tap()
        XCTAssertTrue(room.waitForNonExistence(timeout: Constants.timeout))
        app.buttons["Clear filters"].tap()
        XCTAssertTrue(room.waitForExistence(timeout: Constants.timeout))
    }
}

// MARK: - Chat Info and room search

extension JelementFeatureSmokeTests {
    func testPinnedMessagesFromChatInfo() {
        let app = Application.launchForSmokeTest(.jelementSmokeChatInfo)
        let pins = app.buttons["roomDetails.pinnedMessages"]
        XCTAssertTrue(app.buttons["roomDetails.archive"].waitForExistence(timeout: Constants.timeout))
        scrollToElement(pins, in: app)
        XCTAssertTrue(pins.isEnabled)
        pins.tap(.center)
        XCTAssertTrue(element(containing: "Pin important messages", in: app).waitForExistence(timeout: Constants.timeout))
        attachScreen("Empty pinned messages")
    }
    
    func testRoomSearchFromInfo() {
        let app = Application.launchForSmokeTest(.jelementSmokeChatInfo)
        let search = app.buttons["roomDetails.search"]
        XCTAssertTrue(search.waitForExistence(timeout: Constants.timeout))
        search.tap(.center)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
        field.tap(.center)
        field.typeText("tickets")
        let results = app.buttons.matching(identifier: "roomSearch.result")
        let more = app.buttons["roomSearch.loadMore"]
        XCTAssertTrue(more.waitForExistence(timeout: Constants.timeout))
        XCTAssertEqual(results.count, 1)
        attachScreen("Local search")
        scrollToElement(more, in: app)
        more.tap(.center)
        XCTAssertTrue(results.element(boundBy: 1).waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(more.exists)
        attachScreen("Two matching messages")
        let balcony = results.element(boundBy: 1)
        scrollToElement(balcony, in: app)
        XCTAssertTrue(balcony.label.contains("balcony"))
        balcony.tap(.center)
        XCTAssertTrue(field.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(element(containing: "two balcony tickets", in: app).waitForExistence(timeout: Constants.timeout))
        attachScreen("Original in chat")
    }
    
    func testRoomSearchOpensThreadReply() {
        let app = Application.launchForSmokeTest(.jelementSmokeChatInfo)
        let search = app.buttons["roomDetails.search"]
        XCTAssertTrue(search.waitForExistence(timeout: Constants.timeout))
        search.tap(.center)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
        field.tap(.center)
        field.typeText("tickets")
        let reply = app.buttons.matching(identifier: "roomSearch.result").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(reply.label.contains("box office"))
        reply.tap(.center)
        XCTAssertTrue(field.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(element(containing: "Tickets are ready at the box office", in: app).waitForExistence(timeout: Constants.timeout))
        attachScreen("Thread reply")
    }
    
    func testRoomSearchDismissWithoutOpeningChat() {
        let app = Application.launchForSmokeTest(.jelementSmokeChatInfo)
        let search = app.buttons["roomDetails.search"]
        XCTAssertTrue(search.waitForExistence(timeout: Constants.timeout))
        search.tap(.center)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
        field.tap(.center)
        field.typeText("sold out")
        XCTAssertTrue(app.staticTexts["roomSearch.empty"].waitForExistence(timeout: Constants.timeout))
        attachScreen("No matching messages")
        let cancel = app.buttons["roomSearch.cancel"]
        if !cancel.exists || !cancel.isHittable {
            let close = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Cancel' OR label == 'Close'")).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: Constants.timeout))
            close.tap(.center)
        }
        XCTAssertTrue(cancel.waitForExistence(timeout: Constants.timeout))
        cancel.tap(.center)
        XCTAssertTrue(field.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(search.waitForExistence(timeout: Constants.timeout))
        search.tap(.center)
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse((field.value as? String)?.contains("sold out") == true)
        app.navigationBars.firstMatch.swipeDown()
        XCTAssertTrue(field.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(search.isHittable)
        search.tap(.center)
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
    }
    
    func testChatInfoShortcuts() {
        let app = Application.launchForSmokeTest(.jelementSmokeChatInfo)
        let archive = app.buttons["roomDetails.archive"]
        let priority = app.buttons["roomDetails.lowPriority"]
        XCTAssertTrue(archive.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(priority.waitForExistence(timeout: Constants.timeout))
        XCTAssertGreaterThanOrEqual(archive.frame.height, 44)
        XCTAssertGreaterThanOrEqual(priority.frame.height, 44)
        attachScreen("Chat Info")
        let initialTitle = archive.label
        archive.tap(.center)
        XCTAssertNotEqual(archive.label, initialTitle)
        archive.tap(.center)
        XCTAssertEqual(archive.label, initialTitle)
        let previous = priority.label
        priority.tap(.center)
        XCTAssertNotEqual(priority.label, previous)
        attachScreen("Quiet chat")
        priority.tap(.center)
        XCTAssertEqual(priority.label, previous)
        let labels = app.buttons["roomDetails.labels"]
        scrollToElement(labels, in: app)
        labels.tap(.center)
        let projects = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Projects")).firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: Constants.timeout))
        attachScreen("Chat labels")
        projects.tap(.center)
        let newLabel = app.buttons["New label"]
        if newLabel.exists {
            attachScreen("Selected labels")
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.09)).tap()
            XCTAssertTrue(newLabel.waitForNonExistence(timeout: Constants.timeout))
        }
        attachScreen("After the labels menu closes")
        let assigned = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "roomDetails.assignedLabel", "Projects")).firstMatch
        XCTAssertTrue(assigned.waitForExistence(timeout: Constants.timeout))
        attachScreen("Updated membership")
    }
    
    func testVisibleTyping() {
        let app = Application.launchForSmokeTest(.jelementSmokeTyping)
        let mira = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        let grace = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        let jo = app.buttons[A11yIdentifiers.homeScreen.roomName("Jo Taylor")]
        let typing = NSPredicate(format: "label CONTAINS %@", "Typing…")
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: typing, object: mira)], timeout: Constants.timeout), .completed)
        attachScreen("Typing pin")
        if !grace.isHittable { app.swipeUp() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: typing, object: grace)], timeout: Constants.timeout), .completed)
        if !jo.isHittable { app.swipeUp() }
        XCTAssertTrue(jo.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(jo.label.contains("Draft"))
        XCTAssertFalse(jo.label.contains("Typing…"))
        attachScreen("Typing row and preserved draft")
    }
    
    func testRetryPinAfterFailure() {
        let app = Application.launchForSmokeTest(.jelementSmokeTagRecovery)
        let grace = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")].firstMatch
        XCTAssertTrue(grace.waitForExistence(timeout: 20))
        scrollToElement(grace, in: app)
        grace.press(forDuration: 1)
        let pin = app.buttons["Pin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: Constants.timeout))
        pin.tap()
        let confirm = app.buttons[A11yIdentifiers.alertInfo.primaryButton].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: Constants.timeout))
        confirm.tap(.center)
        let retry = app.buttons["inboxTag.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons["inboxTag.dismiss"].firstMatch.exists)
        attachScreen("Retry pin")
        retry.tap(.center)
        XCTAssertTrue(retry.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(grace.waitForExistence(timeout: Constants.timeout))
        scrollToElement(grace, in: app)
        grace.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Unpin"].firstMatch.waitForExistence(timeout: Constants.timeout))
        attachScreen("Recovered pin")
    }
    
    func testDragPinnedChat() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let mira = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")].firstMatch
        let finn = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")].firstMatch
        XCTAssertTrue(mira.waitForExistence(timeout: 20))
        XCTAssertTrue(finn.waitForExistence(timeout: Constants.timeout))
        let vertical = abs(mira.frame.midY - finn.frame.midY) > 25
        XCTAssertLessThan(vertical ? mira.frame.midY : mira.frame.midX, vertical ? finn.frame.midY : finn.frame.midX)
        finn.press(forDuration: 0.45, thenDragTo: mira, withVelocity: .slow, thenHoldForDuration: 0.65)
        XCTAssertTrue(mira.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        XCTAssertTrue(finn.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        attachScreen("Moved pin with drag")
        XCTAssertLessThan(vertical ? finn.frame.midY : finn.frame.midX, vertical ? mira.frame.midY : mira.frame.midX)
    }
    
    func testPinOrderAndFiltering() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let mira = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        let finn = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")]
        let grace = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        XCTAssertTrue(mira.waitForExistence(timeout: 20))
        XCTAssertTrue(finn.waitForExistence(timeout: Constants.timeout))
        XCTAssertEqual(mira.frame.midY, finn.frame.midY, accuracy: 15)
        XCTAssertLessThan(mira.frame.midX, finn.frame.midX)
        mira.press(forDuration: 1)
        let move = app.buttons["Move later"]
        XCTAssertTrue(move.waitForExistence(timeout: Constants.timeout))
        move.tap()
        XCTAssertTrue(mira.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        XCTAssertTrue(finn.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        XCTAssertLessThan(finn.frame.midX, mira.frame.midX)
        attachScreen("Reordered pins")
        
        tapFilter("Pinned", in: app)
        XCTAssertTrue(grace.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(mira.exists)
        XCTAssertNotEqual(mira.frame.minY, finn.frame.minY)
        app.buttons["Clear filters"].tap()
        XCTAssertTrue(grace.waitForExistence(timeout: Constants.timeout))
        XCTAssertLessThan(finn.frame.midX, mira.frame.midX)
        mira.press(forDuration: 1)
        app.buttons["Unpin"].tap()
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
        XCTAssertGreaterThan(mira.frame.minY, finn.frame.maxY)
    }
}

// MARK: - Inbox actions

extension JelementFeatureSmokeTests {
    func testInboxSwipeAndMute() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let chat = app.buttons[A11yIdentifiers.homeScreen.roomName("Jo Taylor")]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        fullSwipe(chat, towardsLeading: false)
        chat.press(forDuration: 1)
        let read = app.buttons["Mark as read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: Constants.timeout))
        let mute = app.buttons["Mute"].firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: Constants.timeout))
        attachScreen("Mute from Inbox")
        mute.tap()
        chat.press(forDuration: 1)
        let unmute = app.buttons["Unmute"].firstMatch
        XCTAssertTrue(unmute.waitForExistence(timeout: Constants.timeout))
        unmute.tap()
        fullSwipe(chat, towardsLeading: true)
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        let title = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        title.tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
        fullSwipe(chat, towardsLeading: true)
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        title.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
    }
    
    func testInboxPreferencesNavigation() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let profile = app.buttons[A11yIdentifiers.homeScreen.userAvatar].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        profile.tap()
        let settings = app.buttons[A11yIdentifiers.homeScreen.inboxPreferences].firstMatch
        scrollToElement(settings, in: app)
        settings.tap()
        let pins = app.switches["Pinned chats at the top"].firstMatch
        XCTAssertTrue(pins.waitForExistence(timeout: Constants.timeout))
        attachScreen("Inbox preferences")
        pins.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
        let full = app.switches["Allow full swipe"].firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: Constants.timeout))
        full.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
        attachScreen("Disabled pin grid")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons[A11yIdentifiers.settingsScreen.done].firstMatch.tap()
        let first = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        let second = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")]
        XCTAssertTrue(first.waitForExistence(timeout: Constants.timeout))
        attachScreen("Pins in list")
        XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY - 1)
        
        fullSwipe(first, towardsLeading: true)
        attachScreen("Revealed archive action")
        XCTAssertTrue(first.exists)
        let archive = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Archive'")).firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: Constants.timeout))
        archive.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: Constants.timeout))
    }
    
    func testRestoreSavedInboxFilter() {
        let app = Application.launchForSmokeTest(.jelementSmokeUnanswered)
        let jo = app.buttons[A11yIdentifiers.homeScreen.roomName("Jo Taylor")]
        let grace = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        let mira = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        XCTAssertTrue(jo.waitForExistence(timeout: 20))
        XCTAssertTrue(grace.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(mira.exists)
        attachScreen("Restored inbox")
        app.buttons["Clear filters"].firstMatch.tap()
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
        attachScreen("Inbox after clearing selection")
    }
    
    func testUnansweredDirectChatsAndNetwork() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        tapFilter("Unanswered", in: app)
        let jo = app.buttons[A11yIdentifiers.homeScreen.roomName("Jo Taylor")]
        let grace = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        let alex = app.buttons[A11yIdentifiers.homeScreen.roomName("Alex Rivera")]
        let theatre = app.buttons[A11yIdentifiers.homeScreen.roomName("Theatre crew")]
        XCTAssertTrue(jo.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(grace.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(alex.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(theatre.waitForNonExistence(timeout: Constants.timeout))
        attachScreen("Unanswered direct chats")
        
        tapFilter("Unread", in: app)
        XCTAssertTrue(jo.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(grace.exists)
        attachScreen("Unread and unanswered")
        tapFilter("Unread", in: app)
        XCTAssertTrue(jo.waitForExistence(timeout: Constants.timeout))
        
        tapFilter("Networks", in: app)
        app.buttons["Origin"].firstMatch.tap()
        XCTAssertTrue(grace.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(jo.exists)
        attachScreen("Unanswered on Origin")
    }
    
    func testNetworkAndLabelIntersection() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let networks = app.buttons["Networks"].firstMatch
        XCTAssertTrue(networks.waitForExistence(timeout: 20))
        networks.tap()
        app.buttons["Relay"].firstMatch.tap()
        let mira = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        let finn = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")]
        let group = app.buttons[A11yIdentifiers.homeScreen.roomName("Theatre crew")]
        XCTAssertTrue(finn.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(mira.exists)
        XCTAssertTrue(group.exists)
        XCTAssertTrue(mira.label.contains("Relay"))
        attachScreen("Relay network")
        
        tapFilter("Groups", in: app)
        XCTAssertTrue(mira.waitForNonExistence(timeout: Constants.timeout))
        let groups = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Groups'")).firstMatch
        XCTAssertTrue(groups.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        XCTAssertTrue(group.exists)
        app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch.tap()
        app.buttons["Weekend"].firstMatch.tap()
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
        networks.tap()
        app.buttons["Origin"].firstMatch.tap()
        XCTAssertTrue(group.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Library")].waitForExistence(timeout: Constants.timeout))
        attachScreen("Network within a label")
        networks.tap()
        app.buttons["All networks"].firstMatch.tap()
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
    }
    
    func testSelectPinAndChatForArchive() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let pin = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        let chat = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        let menu = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 20))
        selectChats([pin, chat], in: app)
        attachScreen("Select a pin and a chat")
        let primaryButton = app.buttons[A11yIdentifiers.alertInfo.primaryButton].firstMatch
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(primaryButton.waitForExistence(timeout: Constants.timeout))
        attachScreen("Confirm selected chats")
        primaryButton.tap()
        XCTAssertTrue(pin.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(menu.waitForExistence(timeout: Constants.timeout))
        menu.tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
        selectChats([pin, chat], in: app)
        app.buttons["Unarchive"].firstMatch.tap()
        XCTAssertTrue(primaryButton.waitForExistence(timeout: Constants.timeout))
        primaryButton.tap()
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(pin.waitForNonExistence(timeout: Constants.timeout))
        menu.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
    }
    
    func testSelectChatsForExistingLabel() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let pin = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")]
        let chat = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        XCTAssertTrue(pin.waitForExistence(timeout: 20))
        selectChats([pin, chat], in: app)
        app.buttons["Add to label"].firstMatch.tap()
        let weekend = app.buttons["Weekend"].firstMatch
        XCTAssertTrue(weekend.waitForExistence(timeout: Constants.timeout))
        attachScreen("Select an existing label")
        weekend.tap()
        let menu = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: Constants.timeout))
        menu.tap()
        weekend.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")].exists)
        XCTAssertFalse(app.buttons[A11yIdentifiers.homeScreen.roomName("Ava")].exists)
        attachScreen("Updated membership")
    }
    
    func testClearManualMarkInSelection() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let chat = app.buttons[A11yIdentifiers.homeScreen.roomName("Alex Rivera")]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        selectChats([chat], in: app)
        let read = app.buttons["Mark as read"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: Constants.timeout))
        read.tap()
        XCTAssertTrue(read.waitForNonExistence(timeout: Constants.timeout))
        scrollToElement(chat, in: app)
        chat.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Mark as unread"].firstMatch.waitForExistence(timeout: Constants.timeout))
    }
    
    func testInboxFoldersAndRestore() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let chat = app.buttons[A11yIdentifiers.homeScreen.roomName("Grace Morgan")]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        chat.press(forDuration: 1)
        let archive = app.buttons["Archive"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: Constants.timeout))
        attachScreen("Inbox context actions")
        archive.tap()
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        let title = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: Constants.timeout))
        title.tap()
        XCTAssertTrue(archive.waitForExistence(timeout: Constants.timeout))
        attachScreen("Choose a folder")
        archive.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
        chat.press(forDuration: 1)
        app.buttons["Unarchive"].firstMatch.tap()
        XCTAssertTrue(chat.waitForNonExistence(timeout: Constants.timeout))
        title.tap()
        app.buttons["Drafts"].firstMatch.tap()
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Jo Taylor")].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Studio group")].exists)
        XCTAssertFalse(chat.exists)
        attachScreen("Draft previews")
        title.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: Constants.timeout))
    }
    
    func testDeleteLabelFromHome() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let menu = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let weekend = app.buttons["Weekend"].firstMatch
        XCTAssertTrue(weekend.waitForExistence(timeout: Constants.timeout))
        weekend.tap()
        let library = app.buttons[A11yIdentifiers.homeScreen.roomName("Library")]
        let finn = app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")]
        XCTAssertTrue(library.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(finn.waitForNonExistence(timeout: Constants.timeout))
        let remove = app.buttons["home.deleteLabel"]
        let confirm = app.buttons[A11yIdentifiers.alertInfo.primaryButton].firstMatch
        let cancel = app.buttons[A11yIdentifiers.alertInfo.secondaryButton].firstMatch
        menu.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: Constants.timeout))
        remove.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: Constants.timeout))
        attachScreen("Removing a label keeps your chats")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertFalse(finn.exists)
        menu.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: Constants.timeout))
        remove.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: Constants.timeout))
        confirm.tap()
        XCTAssertTrue(finn.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons[A11yIdentifiers.homeScreen.roomName("Theatre crew")].exists)
        menu.tap()
        XCTAssertTrue(app.buttons["Projects"].firstMatch.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(weekend.exists)
        attachScreen("Remaining labels")
    }
    
    func testDeleteLabelFromMenu() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let menu = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", A11yIdentifiers.homeTabs.spaces, "Menu")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let projects = app.buttons["Projects"].firstMatch
        let remove = app.buttons["inboxMenu.deleteLabel"]
        XCTAssertTrue(projects.waitForExistence(timeout: Constants.timeout))
        scrollToElement(projects, in: app)
        projects.press(forDuration: 1)
        XCTAssertTrue(remove.waitForExistence(timeout: Constants.timeout))
        attachScreen("Label actions")
        remove.tap(.center)
        let confirm = app.buttons[A11yIdentifiers.alertInfo.primaryButton].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(element(containing: "Projects", in: app).exists)
        confirm.tap(.center)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(projects.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.buttons["Weekend"].firstMatch.exists)
        XCTAssertFalse(app.buttons["inboxMenu.reorderLabels"].exists)
    }
    
    func testReorderLabelsInMenu() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let menu = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", A11yIdentifiers.homeTabs.spaces, "Menu")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let weekend = app.buttons["Weekend"].firstMatch
        let projects = app.buttons["Projects"].firstMatch
        let reorder = app.buttons["inboxMenu.reorderLabels"]
        XCTAssertTrue(reorder.waitForExistence(timeout: Constants.timeout))
        scrollToElement(reorder, in: app)
        XCTAssertLessThan(weekend.frame.midY, projects.frame.midY)
        reorder.tap(.center)
        let source = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'inboxMenu.movableLabel' AND label == 'Projects'")).firstMatch
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'inboxMenu.movableLabel' AND label == 'Weekend'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: Constants.timeout))
        // Keep both labels clear of the navigation bar and bottom tabs at larger text sizes.
        if source.frame.midY > app.frame.height * 0.78 {
            let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.69))
            let end = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.42))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        XCTAssertTrue(target.isHittable)
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(reorder.isHittable)
        attachScreen("Arrange labels")
        let handle = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reorder' AND label CONTAINS 'Projects'")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: Constants.timeout))
        let start = handle.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let end = start.withOffset(.init(dx: 0, dy: target.frame.midY - source.frame.midY - 8))
        start.press(forDuration: 0.5, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertLessThan(source.frame.midY, target.frame.midY)
        attachScreen("Moved labels")
        reorder.tap(.center)
        XCTAssertTrue(weekend.waitForExistence(timeout: Constants.timeout))
        XCTAssertLessThan(projects.frame.midY, weekend.frame.midY)
        attachScreen("Reordered labels")
        projects.tap()
        let folder = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: Constants.timeout))
        folder.tap()
        let inbox = app.buttons["Inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: Constants.timeout))
        if !weekend.isHittable { inbox.swipeUp(velocity: .slow) }
        XCTAssertTrue(weekend.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
        XCTAssertTrue(projects.exists)
        XCTAssertLessThan(projects.frame.midY, weekend.frame.midY)
        attachScreen("Labels in Chats")
        weekend.tap()
        XCTAssertTrue(folder.wait(for: \.label, toEqual: "Weekend", timeout: Constants.timeout))
    }
    
    func testInboxMenuAndLabels() {
        let app = Application.launchForSmokeTest(.jelementSmokeInbox)
        let menu = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", A11yIdentifiers.homeTabs.spaces, "Menu")).firstMatch
        guard menu.waitForExistence(timeout: 20) else {
            attachScreen("Missing Menu tab")
            XCTFail("The inbox has no accessible Menu tab")
            return
        }
        menu.tap(.center)
        let weekend = app.buttons["Weekend"].firstMatch
        XCTAssertTrue(weekend.waitForExistence(timeout: Constants.timeout))
        attachScreen("Menu")
        weekend.tap()
        let library = app.buttons[A11yIdentifiers.homeScreen.roomName("Library")]
        XCTAssertTrue(library.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(app.buttons[A11yIdentifiers.homeScreen.roomName("Finn")].exists)
        menu.tap(.center)
        app.buttons["New label"].firstMatch.tap()
        let mira = app.buttons["Mira"].firstMatch
        XCTAssertTrue(mira.waitForExistence(timeout: Constants.timeout))
        mira.tap()
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: Constants.timeout))
        attachScreen("Pick chats for a label")
        next.tap()
        let field = app.textFields[A11yIdentifiers.homeScreen.labelName]
        XCTAssertTrue(field.waitForExistence(timeout: Constants.timeout))
        field.tap()
        field.typeText("Friends")
        attachScreen("Label appearance")
        app.buttons["Save"].firstMatch.tap()
        let selected = app.buttons[A11yIdentifiers.homeScreen.roomName("Mira")]
        XCTAssertTrue(selected.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(library.exists)
        menu.tap(.center)
        XCTAssertTrue(app.buttons["Friends"].firstMatch.waitForExistence(timeout: Constants.timeout))
        let spaces = app.buttons["Spaces"].firstMatch
        scrollToElement(spaces, in: app)
        spaces.tap()
        XCTAssertTrue(app.navigationBars["Spaces"].firstMatch.waitForExistence(timeout: Constants.timeout))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Friends"].firstMatch.waitForExistence(timeout: Constants.timeout))
    }
    
    func testReturnToMenuFromSelectedSpace() throws {
        let app = Application.launchForSmokeTest(.userSessionSpacesFlow)
        try XCTSkipUnless(app.frame.width > 800, "The sidebar must remain visible alongside the selected space")
        let menu = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", A11yIdentifiers.homeTabs.spaces, "Menu")).firstMatch
        guard menu.waitForExistence(timeout: 20) else {
            attachScreen("Missing Menu tab")
            XCTFail("The inbox has no accessible Menu tab")
            return
        }
        menu.tap(.center)
        let spaces = app.buttons["Spaces"].firstMatch
        scrollToElement(spaces, in: app)
        spaces.tap()
        let space = app.buttons[A11yIdentifiers.spacesScreen.spaceRoomName("The Foundation")].firstMatch
        XCTAssertTrue(space.waitForExistence(timeout: Constants.timeout))
        space.tap()
        XCTAssertTrue(app.staticTexts["The Foundation"].firstMatch.waitForExistence(timeout: Constants.timeout))
        attachScreen("Space open beside sidebar")
        let back = app.navigationBars["Spaces"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: Constants.timeout))
        back.tap()
        XCTAssertTrue(spaces.waitForExistence(timeout: Constants.timeout))
        spaces.tap()
        XCTAssertTrue(space.waitForExistence(timeout: Constants.timeout))
        attachScreen("Spaces reopened")
    }
    
    // MARK: - Global Search Navigation
}

// MARK: - Search and chat customisation

extension JelementFeatureSmokeTests {
    func testGlobalSearchBreadcrumbsAndRoomNavigation() {
        let app = Application.launchForSmokeTest(.jelementSmokeSession)
        
        let searchTab = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                         A11yIdentifiers.homeTabs.search, "Search")).firstMatch
        XCTAssertTrue(searchTab.waitForExistence(timeout: Constants.timeout))
        searchTab.tap(.center)
        
        XCTAssertTrue(app.staticTexts["Recent searches"].waitForExistence(timeout: Constants.timeout))
        let queryBreadcrumb = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Second'")).firstMatch
        XCTAssertTrue(queryBreadcrumb.waitForExistence(timeout: Constants.timeout))
        
        // Selecting a recent query executes both room filtering and segmented tab switching.
        queryBreadcrumb.tap(.center)
        
        let matchingRoom = app.buttons[A11yIdentifiers.searchScreen.roomName(Constants.secondFoundationRoomName)].firstMatch
        let nonMatchingRoom = app.buttons[A11yIdentifiers.searchScreen.roomName(Constants.foundationRoomName)].firstMatch
        XCTAssertTrue(matchingRoom.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(nonMatchingRoom.exists)
        
        let messagesSegment = app.segmentedControls.buttons["Messages"].firstMatch
        XCTAssertTrue(messagesSegment.waitForExistence(timeout: Constants.timeout))
        messagesSegment.tap(.center)
        XCTAssertTrue(element(containing: "Second Foundation telemetry check.", in: app).waitForExistence(timeout: Constants.timeout))
        
        let chatsSegment = app.segmentedControls.buttons["Chats"].firstMatch
        XCTAssertTrue(chatsSegment.waitForExistence(timeout: Constants.timeout))
        chatsSegment.tap(.center)
        XCTAssertTrue(matchingRoom.waitForExistence(timeout: Constants.timeout))
        
        // Selecting the search result opens the room on the Chats tab.
        matchingRoom.tap(.center)
        XCTAssertTrue(app.buttons[Constants.secondFoundationRoomName].waitForExistence(timeout: Constants.timeout))
    }
    
    // MARK: - Per-Chat Backgrounds
    
    func testChatBackgroundSelectionPersistenceAndCancel() {
        let app = Application.launchForSmokeTest(.jelementSmokeSession)
        
        let foundationRoom = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.foundationRoomName)]
        XCTAssertTrue(foundationRoom.waitForExistence(timeout: Constants.timeout))
        foundationRoom.tap(.center)
        
        let roomHeader = app.buttons[A11yIdentifiers.roomScreen.name]
        XCTAssertTrue(roomHeader.waitForExistence(timeout: Constants.timeout))
        roomHeader.tap(.center)
        
        let chatBackgroundRow = app.buttons["Chat background"]
        scrollToElement(chatBackgroundRow, in: app)
        chatBackgroundRow.tap(.center)
        
        let defaultOption = app.buttons["Default"]
        let blueOption = app.buttons["Blue"]
        let purpleOption = app.buttons["Purple"]
        let saveButton = app.buttons["Save"]
        let cancelButton = app.buttons["Cancel"]
        
        XCTAssertTrue(defaultOption.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(blueOption.exists)
        XCTAssertTrue(app.buttons["Green"].exists)
        XCTAssertTrue(purpleOption.exists)
        XCTAssertTrue(app.buttons["Choose photo"].exists)
        
        // Initial selection starts on Default.
        assertSelected(defaultOption, isSelected: true)
        assertSelected(blueOption, isSelected: false)
        
        // Selecting Blue and saving persists across reopening the editor.
        blueOption.tap(.center)
        assertSelected(blueOption, isSelected: true)
        assertSelected(defaultOption, isSelected: false)
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        
        scrollToElement(chatBackgroundRow, in: app)
        chatBackgroundRow.tap(.center)
        XCTAssertTrue(blueOption.waitForExistence(timeout: Constants.timeout))
        assertSelected(blueOption, isSelected: true)
        
        // Selecting Purple and cancelling discards the unsaved change.
        purpleOption.tap(.center)
        assertSelected(purpleOption, isSelected: true)
        cancelButton.tap(.center)
        XCTAssertTrue(cancelButton.waitForNonExistence(timeout: Constants.timeout))
        
        scrollToElement(chatBackgroundRow, in: app)
        chatBackgroundRow.tap(.center)
        XCTAssertTrue(blueOption.waitForExistence(timeout: Constants.timeout))
        assertSelected(blueOption, isSelected: true)
        
        // Resetting back to Default persists cleanly.
        defaultOption.tap(.center)
        assertSelected(defaultOption, isSelected: true)
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        
        scrollToElement(chatBackgroundRow, in: app)
        chatBackgroundRow.tap(.center)
        XCTAssertTrue(defaultOption.waitForExistence(timeout: Constants.timeout))
        assertSelected(defaultOption, isSelected: true)
        cancelButton.tap(.center)
        XCTAssertTrue(cancelButton.waitForNonExistence(timeout: Constants.timeout))
    }
    
    // MARK: - Local Contact Overrides
    
    func testLocalContactOverrideFromBridgedRoomDetails() {
        let app = Application.launchForSmokeTest(.jelementSmokeSession)
        
        let originalRow = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.bridgedContactName)]
        let overriddenRow = app.buttons[A11yIdentifiers.homeScreen.roomName(Constants.overriddenContactName)]
        XCTAssertTrue(originalRow.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(overriddenRow.exists)
        
        originalRow.tap(.center)
        XCTAssertTrue(app.buttons[Constants.bridgedContactName].waitForExistence(timeout: Constants.timeout))
        
        let roomHeader = app.buttons[A11yIdentifiers.roomScreen.name]
        XCTAssertTrue(roomHeader.waitForExistence(timeout: Constants.timeout))
        roomHeader.tap(.center)
        
        let editLocalContactRow = app.buttons["Edit local contact"]
        scrollToElement(editLocalContactRow, in: app)
        editLocalContactRow.tap(.center)
        
        let nameField = app.textFields.firstMatch
        let clearNameButton = app.buttons["Use profile name"]
        let saveButton = app.buttons["Save"]
        XCTAssertTrue(nameField.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["These changes are only visible to you on this device."].exists)
        XCTAssertFalse(clearNameButton.exists)
        
        // Entering a local name reveals the clear action and propagates on save.
        nameField.clearAndTypeText(Constants.overriddenContactName, app: app)
        XCTAssertTrue(clearNameButton.waitForExistence(timeout: Constants.timeout))
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        
        tapBackButton(labeled: "Chat", in: app)
        XCTAssertTrue(app.buttons[Constants.overriddenContactName].waitForExistence(timeout: Constants.timeout))
        
        if UIDevice.current.userInterfaceIdiom == .phone {
            tapBackButton(labeled: "Inbox", in: app)
        }
        XCTAssertTrue(overriddenRow.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(originalRow.exists)
        
        // Reopening and clearing the local name restores the original contact name.
        overriddenRow.tap(.center)
        XCTAssertTrue(roomHeader.waitForExistence(timeout: Constants.timeout))
        roomHeader.tap(.center)
        scrollToElement(editLocalContactRow, in: app)
        editLocalContactRow.tap(.center)
        
        XCTAssertTrue(clearNameButton.waitForExistence(timeout: Constants.timeout))
        clearNameButton.tap(.center)
        XCTAssertTrue(clearNameButton.waitForNonExistence(timeout: Constants.timeout))
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        
        tapBackButton(labeled: "Chat", in: app)
        XCTAssertTrue(app.buttons[Constants.bridgedContactName].waitForExistence(timeout: Constants.timeout))
        
        if UIDevice.current.userInterfaceIdiom == .phone {
            tapBackButton(labeled: "Inbox", in: app)
        }
        XCTAssertTrue(originalRow.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(overriddenRow.exists)
    }
    
    func testLocalContactOverrideFromUserProfile() {
        let app = Application.launchForSmokeTest(.jelementSmokeUserProfile)
        
        XCTAssertTrue(app.staticTexts[Constants.bridgedContactName].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["@alex:example.org"].exists)
        
        let editLocalContactRow = app.buttons["Edit local contact"]
        XCTAssertTrue(editLocalContactRow.waitForExistence(timeout: Constants.timeout))
        
        // Cancelling leaves the profile display name unchanged.
        editLocalContactRow.tap(.center)
        let nameField = app.textFields.firstMatch
        let cancelButton = app.buttons["Cancel"]
        let saveButton = app.buttons["Save"]
        let clearNameButton = app.buttons["Use profile name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: Constants.timeout))
        nameField.clearAndTypeText(Constants.profileOverrideName, app: app)
        cancelButton.tap(.center)
        XCTAssertTrue(cancelButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts[Constants.bridgedContactName].waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(app.staticTexts[Constants.profileOverrideName].exists)
        
        // Saving immediately updates the profile header title.
        editLocalContactRow.tap(.center)
        XCTAssertTrue(nameField.waitForExistence(timeout: Constants.timeout))
        nameField.clearAndTypeText(Constants.profileOverrideName, app: app)
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts[Constants.profileOverrideName].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["@alex:example.org"].exists)
        
        // Clearing restores the original profile name.
        editLocalContactRow.tap(.center)
        XCTAssertTrue(clearNameButton.waitForExistence(timeout: Constants.timeout))
        clearNameButton.tap(.center)
        XCTAssertTrue(clearNameButton.waitForNonExistence(timeout: Constants.timeout))
        saveButton.tap(.center)
        XCTAssertTrue(saveButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts[Constants.bridgedContactName].waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(app.staticTexts[Constants.profileOverrideName].exists)
    }
    
    // MARK: - Room Timeline Voice Transcription & Summary
}

// MARK: - Conversation media

extension JelementFeatureSmokeTests {
    func testRoomTimelineVoiceTranscriptionAndRetry() {
        let app = Application.launchForSmokeTest(.jelementSmokeVoiceTimeline, disableTimelineAccessibility: false)
        
        XCTAssertTrue(app.buttons["Voice Notes"].waitForExistence(timeout: Constants.timeout))
        
        let transcribeButton = app.buttons["Transcribe"]
        let retryButton = app.buttons["Retry"]
        let summariseButton = app.buttons["Summarise with Apple Intelligence"].firstMatch
        let idleTranscript = app.staticTexts["Meet at 5pm and bring the Q4 deck."]
        let retryErrorText = app.staticTexts["Couldn’t transcribe this voice message."]
        let recoveredTranscript = app.staticTexts["Recovered transcript after retry."]
        let unsupportedErrorText = app.staticTexts["Transcription isn’t available in your device’s language."]
        
        // Assert initial states inside the real RoomScreen bubble timeline with timeline accessibility enabled.
        XCTAssertTrue(transcribeButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(retryButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(retryErrorText.exists)
        XCTAssertTrue(unsupportedErrorText.exists)
        XCTAssertFalse(idleTranscript.exists)
        XCTAssertFalse(recoveredTranscript.exists)
        XCTAssertFalse(summariseButton.exists)
        
        // Tapping Transcribe runs through TimelineViewModel -> TimelineInteractionHandler -> mock service.
        transcribeButton.tap(.center)
        XCTAssertTrue(transcribeButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(idleTranscript.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summariseButton.waitForExistence(timeout: Constants.timeout))
        
        // Tapping Retry recovers the failed voice note while unsupported language keeps no Retry button.
        retryButton.tap(.center)
        XCTAssertTrue(retryButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(retryErrorText.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(recoveredTranscript.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(unsupportedErrorText.exists)
        
        // Verify the room composer exposes record without invoking live microphone capture.
        XCTAssertTrue(app.buttons["Record voice message."].waitForExistence(timeout: Constants.timeout))
    }
    
    func testVideoPosterVisibility() {
        let app = Application.launchForSmokeTest(.jelementSmokeHiddenVideoPoster)
        let reveal = app.buttons["Show video"]
        let preview = app.buttons["Video"]
        XCTAssertTrue(reveal.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(preview.exists)
        XCTAssertGreaterThanOrEqual(reveal.frame.height, 44)
        attachScreen("Hidden video")
        reveal.tap(.center)
        XCTAssertTrue(preview.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(reveal.exists)
        XCTAssertTrue(app.buttons["Record voice message."].exists)
        attachScreen("Revealed video")
    }
    
    func testVoiceSummaryTranscriptDisclosure() {
        let app = Application.launchForSmokeTest(.jelementSmokeVoiceSummaryDetail, disableTimelineAccessibility: false)
        let toggle = app.buttons["voiceMessageTranscriptToggle"]
        let summary = app.staticTexts["Arriving at 5pm and asking you to bring tomorrow’s slides."]
        let transcript = app.staticTexts["Hi Bob, I'll be there at 5pm. Could you bring the slides for tomorrow's meeting?"]
        
        XCTAssertTrue(toggle.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summary.exists)
        XCTAssertFalse(transcript.exists)
        XCTAssertEqual(toggle.label, "Show transcript")
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        attachScreen("Main point")
        toggle.tap(.center)
        XCTAssertTrue(transcript.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summary.exists)
        XCTAssertEqual(toggle.label, "Hide transcript")
        XCTAssertLessThan(summary.frame.maxY, transcript.frame.minY)
        attachScreen("Transcript open")
        if !toggle.isHittable {
            app.swipeDown()
        }
        toggle.tap(.center)
        XCTAssertTrue(transcript.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertEqual(toggle.label, "Show transcript")
        XCTAssertTrue(summary.exists)
    }
    
    func testRoomTimelineVoiceSummaryStatesAndCancel() {
        let app = Application.launchForSmokeTest(.jelementSmokeVoiceSummaryTimeline, disableTimelineAccessibility: false)
        
        XCTAssertTrue(app.buttons["Voice Summaries"].waitForExistence(timeout: Constants.timeout))
        
        // Completed Apple Intelligence summary renders main points and attribution inside the real room timeline.
        XCTAssertTrue(app.staticTexts["Main points"].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["Arriving at 5pm."].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["Bring the slides for tomorrow’s meeting."].waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(app.staticTexts["Generated on this device with Apple Intelligence."].waitForExistence(timeout: Constants.timeout))
        
        // Cancelling an in-flight summary returns it to idle while preserving its transcript.
        let loadingTranscript = app.staticTexts["Long voice note awaiting summary."]
        let summarisingIndicator = element(containing: "Summarising…", in: app)
        let cancelSummaryButton = app.buttons["Cancel"]
        let summariseButton = app.buttons["Summarise with Apple Intelligence"]
        
        XCTAssertTrue(loadingTranscript.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summarisingIndicator.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(cancelSummaryButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertGreaterThanOrEqual(cancelSummaryButton.frame.height, 44)
        XCTAssertFalse(summariseButton.exists)
        
        cancelSummaryButton.tap(.center)
        XCTAssertTrue(cancelSummaryButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(summarisingIndicator.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(loadingTranscript.exists)
        XCTAssertTrue(summariseButton.waitForExistence(timeout: Constants.timeout))
    }
    
    // MARK: - Media Events Files Tab Voice Transcription
    
    func testMediaFilesVoiceTranscriptionAndSummaryCancel() {
        let app = Application.launchForSmokeTest(.jelementSmokeMediaFilesVoice, disableTimelineAccessibility: false)
        
        let filesSegment = app.buttons["Files"].firstMatch
        XCTAssertTrue(filesSegment.waitForExistence(timeout: Constants.timeout))
        filesSegment.tap(.center)
        
        let transcribeButton = app.buttons["Transcribe"]
        let cancelSummaryButton = app.buttons["Cancel"]
        let summariseButton = app.buttons["Summarise with Apple Intelligence"].firstMatch
        let idleTranscript = app.staticTexts["Meet at 5pm and bring the Q4 deck."]
        let loadingTranscript = app.staticTexts["Long voice note awaiting summary."]
        let summarisingIndicator = element(containing: "Summarising…", in: app)
        
        XCTAssertTrue(transcribeButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(cancelSummaryButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summarisingIndicator.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(idleTranscript.exists)
        XCTAssertFalse(summariseButton.exists)
        
        // Transcribing directly inside the Files list reveals transcript and summary affordance.
        transcribeButton.tap(.center)
        XCTAssertTrue(transcribeButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(idleTranscript.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(summariseButton.waitForExistence(timeout: Constants.timeout))
        
        // Cancelling the loading summary in the Files list preserves the transcript.
        cancelSummaryButton.tap(.center)
        XCTAssertTrue(cancelSummaryButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(summarisingIndicator.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(loadingTranscript.exists)
    }
    
    // MARK: - Voice Recording Pause/Resume Affordances
    
    func testVoiceComposerPauseResumeAndDeleteAffordances() {
        let app = Application.launchForSmokeTest(.jelementSmokeVoiceComposer)
        
        let recordButton = app.buttons["Record voice message."]
        let pauseButton = app.buttons["Pause recording"]
        let resumeButton = app.buttons["Resume recording"]
        let playPreviewButton = app.buttons["Play"]
        let deleteButton = app.buttons["Delete"]
        let sendButton = app.buttons[A11yIdentifiers.roomScreen.sendButton]
        
        // Start state: default composer shows record button only.
        XCTAssertTrue(recordButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertFalse(pauseButton.exists)
        XCTAssertFalse(resumeButton.exists)
        XCTAssertFalse(deleteButton.exists)
        
        attachScreen("Ready to record")
        
        // Start synthetic recording: floating pause button, delete button, and enabled send appear.
        recordButton.tap(.center)
        XCTAssertTrue(pauseButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(deleteButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(sendButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(sendButton.isEnabled)
        XCTAssertTrue(recordButton.waitForNonExistence(timeout: Constants.timeout))
        
        attachScreen("Recording a voice note")
        
        // Pause recording: transitions to preview with floating resume button and preview playback control.
        pauseButton.tap(.center)
        XCTAssertTrue(resumeButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(playPreviewButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(pauseButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(deleteButton.exists)
        
        attachScreen("Voice note preview")
        
        let waveform = app.descendants(matching: .any)[A11yIdentifiers.roomScreen.composerToolbar.voiceWaveform].firstMatch
        XCTAssertTrue(waveform.waitForExistence(timeout: Constants.timeout))
        XCTAssertGreaterThanOrEqual(waveform.frame.width, 44)
        XCTAssertGreaterThanOrEqual(playPreviewButton.frame.height, 44)
        let start = waveform.coordinate(withNormalizedOffset: .init(dx: 0.05, dy: 0.5))
        let end = waveform.coordinate(withNormalizedOffset: .init(dx: 0.95, dy: 0.5))
        let sent = app.images[A11yIdentifiers.roomScreen.composerToolbar.voicePreviewSent]
        XCTAssertEqual(waveformPercentage(waveform), 0)
        start.press(forDuration: 0.15, thenDragTo: end)
        XCTAssertTrue((85...100).contains(waveformPercentage(waveform)))
        attachScreen("Scrub near send")
        end.press(forDuration: 0.15, thenDragTo: start)
        XCTAssertTrue((0...15).contains(waveformPercentage(waveform)))
        XCTAssertTrue(deleteButton.exists)
        XCTAssertFalse(sent.exists)
        
        // Resume recording: transitions back to recording with pause button restored.
        resumeButton.tap(.center)
        XCTAssertTrue(pauseButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(resumeButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(playPreviewButton.waitForNonExistence(timeout: Constants.timeout))
        
        // Delete recording: resets cleanly back to default composer without sending.
        deleteButton.tap(.center)
        XCTAssertTrue(recordButton.waitForExistence(timeout: Constants.timeout))
        XCTAssertTrue(pauseButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(resumeButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertTrue(deleteButton.waitForNonExistence(timeout: Constants.timeout))
        XCTAssertFalse(sent.exists)
        
        recordButton.tap(.center)
        XCTAssertTrue(sendButton.waitForExistence(timeout: Constants.timeout))
        sendButton.tap(.center)
        XCTAssertTrue(sent.waitForExistence(timeout: Constants.timeout))
    }
    
    // MARK: - Helpers
    
    private func selectChats(_ chats: [XCUIElement], in app: XCUIApplication) {
        let menu = app.buttons[A11yIdentifiers.homeScreen.folderMenu].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let select = app.buttons["Select Chats"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: Constants.timeout))
        select.tap()
        for chat in chats {
            scrollToElement(chat, in: app)
            XCTAssertTrue(chat.wait(for: \.isHittable, toEqual: true, timeout: Constants.timeout))
            chat.tap()
            XCTAssertTrue(chat.wait(for: \.isSelected, toEqual: true, timeout: Constants.timeout))
        }
    }
    
    private func tapFilter(_ label: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        guard chip.waitForExistence(timeout: 20) else {
            XCTFail("Missing filter \(label)", file: file, line: line)
            return
        }
        let bounds = app.frame
        for _ in 0..<5 {
            let frame = chip.frame
            if !frame.isEmpty, bounds.contains(CGPoint(x: frame.midX, y: frame.midY)), chip.isHittable {
                chip.tap(.center)
                return
            }
            let y = (frame.midY - bounds.minY) / bounds.height
            let adjustment = min(0.72, max(0.22, abs(frame.midX - bounds.midX) / bounds.width))
            let distance = frame.midX < bounds.midX ? -adjustment : adjustment
            let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5 + distance / 2, dy: y))
            let end = app.coordinate(withNormalizedOffset: .init(dx: 0.5 - distance / 2, dy: y))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.25)
        }
        attachScreen("Unreachable filter")
        XCTFail("Cannot reach filter \(label)", file: file, line: line)
    }
    
    private func waveformPercentage(_ waveform: XCUIElement) -> Int {
        guard let value = waveform.value as? String else { return -1 }
        let digits = value.compactMap(\.wholeNumberValue)
        return digits.isEmpty ? -1 : digits.reduce(0) { $0 * 10 + $1 }
    }
    
    private func fullSwipe(_ chat: XCUIElement, towardsLeading: Bool) {
        let leading = chat.coordinate(withNormalizedOffset: .init(dx: 0.08, dy: 0.5))
        let trailing = chat.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5))
        let start = towardsLeading ? trailing : leading
        let end = towardsLeading ? leading : trailing
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.15)
    }
    
    private func attachScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    
    private func element(containing substring: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", substring))
            .firstMatch
    }
    
    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 5) {
        var attempts = 0
        while !element.exists || !element.isHittable, attempts < maxSwipes {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(element.waitForExistence(timeout: Constants.timeout), "Expected \(element) to exist after scrolling.")
    }
    
    private func assertSelected(_ element: XCUIElement, isSelected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "selected == %@", NSNumber(value: isSelected))
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: Constants.timeout)
        XCTAssertEqual(result, .completed, "Expected \(element) selected state to become \(isSelected).", file: file, line: line)
    }
    
    private func tapBackButton(labeled label: String, in app: XCUIApplication) {
        let backButton = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' AND (label == %@ OR label == 'Back')", label)).firstMatch
        if backButton.waitForExistence(timeout: Constants.timeout) {
            backButton.tap(.center)
            return
        }
        
        let fallbackButton = app.navigationBars.buttons[label].firstMatch
        XCTAssertTrue(fallbackButton.waitForExistence(timeout: Constants.timeout), "Expected back button '\(label)' to exist.")
        fallbackButton.tap(.center)
    }
}
