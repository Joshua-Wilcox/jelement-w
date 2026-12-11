// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
@testable import ElementX
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

struct LocalContactStoreTests {
    @Test("Local contact name and photo overrides can be cleared independently after reload")
    func clearFieldsIndependently() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "account/Contacts.plist")
        let id = "@contact:test"
        let photo = Data([1, 2, 3])
        let store = LocalContactStore(file: file)
        #expect(store.contact(for: id) == nil)
        try store.save(name: " Alex ", photo: photo, for: id)
        
        let restored = LocalContactStore(file: file)
        let upstream = UserProfile(userID: id, displayName: "Updated profile", avatarURL: URL(string: "mxc://test/new"))
        #expect(restored.contact(for: id)?.applying(to: upstream).displayName == "Alex")
        #expect(restored.contact(for: id)?.applying(to: upstream).localAvatar == photo)
        #expect(LocalContactStore(file: root.appending(path: "other/Contacts.plist")).contact(for: id) == nil)
        
        try restored.save(name: "", photo: photo, for: id)
        #expect(restored.contact(for: id)?.applying(to: upstream).displayName == upstream.displayName)
        #expect(restored.contact(for: id)?.photo == photo)
        
        try restored.save(name: "Alex", photo: nil, for: id)
        #expect(restored.contact(for: id)?.applying(to: upstream).avatarURL == upstream.avatarURL)
        #expect(restored.contact(for: id)?.name == "Alex")
        
        try restored.save(name: "", photo: nil, for: id)
        #expect(LocalContactStore(file: file).contact(for: id) == nil)
    }
    
    @Test("Invalid photo data is rejected during contact photo import")
    func invalidPhotoData() async {
        #expect(await LocalContactStore.importPhoto(Data("invalid".utf8)) == nil)
    }
    
    @Test("An oversized landscape PNG is imported as a decodable JPEG within the 512px limit")
    func oversizedLandscapePhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 1024, height: 512, type: .png)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .png)
        #expect(source.width == 1024)
        #expect(source.height == 512)
        
        let imported = try #require(await LocalContactStore.importPhoto(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(imported)
        #expect(decoded.width == 512)
        #expect(decoded.height == 256)
    }
    
    @Test("An oversized rotated JPEG has its EXIF orientation applied during contact photo import")
    func oversizedRotatedPhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 1024, height: 512, type: .jpeg, orientation: .right)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .jpeg)
        #expect(source.width == 1024)
        #expect(source.height == 512)
        #expect(source.orientation == .right)
        
        let imported = try #require(await LocalContactStore.importPhoto(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(imported)
        #expect(decoded.width == 256)
        #expect(decoded.height == 512)
    }
    
    @Test("A small PNG below the 512px limit is imported as a decodable JPEG without upscaling")
    func smallPhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 200, height: 150, type: .png)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .png)
        #expect(source.width == 200)
        #expect(source.height == 150)
        
        let imported = try #require(await LocalContactStore.importPhoto(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(imported)
        #expect(decoded.width == 200)
        #expect(decoded.height == 150)
    }
    
    @Test("An imported contact photo persists across reload, applies to the profile, stays isolated from other contacts and accounts, and resets cleanly")
    func importedPhotoPersistence() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let accountFile = root.appending(path: "account-a/Contacts.plist")
        let otherAccountFile = root.appending(path: "account-b/Contacts.plist")
        let aliceID = "@alice:test"
        let bobID = "@bob:test"
        
        let store = LocalContactStore(file: accountFile)
        var changeCount = 0
        let cancellable = store.changes.sink { changeCount += 1 }
        defer { cancellable.cancel() }
        
        #expect(store.contact(for: aliceID) == nil)
        #expect(store.contact(for: bobID) == nil)
        #expect(changeCount == 0)
        
        let aliceInput = try SyntheticImageFixture.makeImageData(width: 1024, height: 512, type: .png)
        let bobInput = try SyntheticImageFixture.makeImageData(width: 200, height: 150, type: .png)
        let alicePhoto = try #require(await LocalContactStore.importPhoto(aliceInput))
        let bobPhoto = try #require(await LocalContactStore.importPhoto(bobInput))
        
        try store.save(name: "", photo: alicePhoto, for: aliceID)
        try store.save(name: "Bob Local", photo: bobPhoto, for: bobID)
        #expect(changeCount == 2)
        
        let reloaded = LocalContactStore(file: accountFile)
        let aliceOverride = try #require(reloaded.contact(for: aliceID))
        #expect(aliceOverride.name == nil)
        #expect(aliceOverride.photo == alicePhoto)
        
        let upstreamAlice = UserProfile(userID: aliceID,
                                        displayName: "Alice Upstream",
                                        avatarURL: URL(string: "mxc://test/alice"),
                                        status: UserStatus(raw: .init(text: "Busy", emoji: "*"), call: nil))
        let appliedAlice = aliceOverride.applying(to: upstreamAlice)
        #expect(appliedAlice.id == aliceID)
        #expect(appliedAlice.displayName == "Alice Upstream")
        #expect(appliedAlice.avatarURL == upstreamAlice.avatarURL)
        #expect(appliedAlice.status == upstreamAlice.status)
        let appliedAvatar = try #require(appliedAlice.localAvatar)
        #expect(appliedAvatar == alicePhoto)
        let decodedAlice = try SyntheticImageFixture.decodeJPEG(appliedAvatar)
        #expect(decodedAlice.width == 512)
        #expect(decodedAlice.height == 256)
        
        let bobOverride = try #require(reloaded.contact(for: bobID))
        #expect(bobOverride.name == "Bob Local")
        #expect(bobOverride.photo == bobPhoto)
        let decodedBob = try SyntheticImageFixture.decodeJPEG(#require(bobOverride.photo))
        #expect(decodedBob.width == 200)
        #expect(decodedBob.height == 150)
        
        let otherAccount = LocalContactStore(file: otherAccountFile)
        #expect(otherAccount.contact(for: aliceID) == nil)
        #expect(otherAccount.contact(for: bobID) == nil)
        
        try reloaded.save(name: "", photo: nil, for: aliceID)
        let afterReset = LocalContactStore(file: accountFile)
        #expect(afterReset.contact(for: aliceID) == nil)
        #expect(afterReset.contact(for: bobID) == bobOverride)
    }
}
