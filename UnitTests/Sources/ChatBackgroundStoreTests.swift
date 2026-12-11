// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import CoreGraphics
@testable import ElementX
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

struct ChatBackgroundStoreTests {
    @Test("Colour backgrounds stay isolated per room and session after reload and reset")
    func roomColourBackgrounds() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first")
        let second = root.appending(path: "second")
        let store = ChatBackgroundStore(directory: first)
        #expect(store.background(for: "!one:test") == .standard)
        #expect(store.background(for: "!two:test") == .standard)
        
        try store.save(.colour(.blue), for: "!one:test")
        try store.save(.colour(.green), for: "!two:test")
        
        let restored = ChatBackgroundStore(directory: first)
        #expect(restored.background(for: "!one:test") == .colour(.blue))
        #expect(restored.background(for: "!two:test") == .colour(.green))
        #expect(ChatBackgroundStore(directory: second).background(for: "!two:test") == .standard)
        
        try restored.save(.standard, for: "!one:test")
        let afterReset = ChatBackgroundStore(directory: first)
        #expect(afterReset.background(for: "!one:test") == .standard)
        #expect(afterReset.background(for: "!two:test") == .colour(.green))
    }
    
    @Test("Invalid photo data cannot be downsampled")
    func invalidPhotoData() async {
        #expect(await ChatBackgroundPhoto.downsample(Data("invalid".utf8)) == nil)
    }
    
    @Test("An oversized landscape PNG is downsampled to a decodable JPEG within the 1600px limit")
    func oversizedLandscapePhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 2400, height: 1200, type: .png)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .png)
        #expect(source.width == 2400)
        #expect(source.height == 1200)
        
        let downsampled = try #require(await ChatBackgroundPhoto.downsample(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(downsampled)
        #expect(decoded.width == 1600)
        #expect(decoded.height == 800)
    }
    
    @Test("An oversized rotated JPEG has its EXIF orientation applied when downsampled")
    func oversizedRotatedPhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 2400, height: 1200, type: .jpeg, orientation: .right)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .jpeg)
        #expect(source.width == 2400)
        #expect(source.height == 1200)
        #expect(source.orientation == .right)
        
        let downsampled = try #require(await ChatBackgroundPhoto.downsample(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(downsampled)
        #expect(decoded.width == 800)
        #expect(decoded.height == 1600)
    }
    
    @Test("A small PNG below the 1600px limit is encoded as a decodable JPEG without upscaling")
    func smallPhoto() async throws {
        let input = try SyntheticImageFixture.makeImageData(width: 320, height: 240, type: .png)
        let source = try SyntheticImageFixture.inspect(input)
        #expect(source.type == .png)
        #expect(source.width == 320)
        #expect(source.height == 240)
        
        let downsampled = try #require(await ChatBackgroundPhoto.downsample(input))
        let decoded = try SyntheticImageFixture.decodeJPEG(downsampled)
        #expect(decoded.width == 320)
        #expect(decoded.height == 240)
    }
    
    @Test("A downsampled photo background persists across reload, stays isolated from other rooms and accounts, and can be reset")
    func photoBackgroundPersistence() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstAccount = root.appending(path: "first-account")
        let secondAccount = root.appending(path: "second-account")
        let photoRoomID = "!photo-room:test"
        let otherRoomID = "!other-room:test"
        
        let store = ChatBackgroundStore(directory: firstAccount)
        #expect(store.background(for: photoRoomID) == .standard)
        #expect(store.background(for: otherRoomID) == .standard)
        
        let input = try SyntheticImageFixture.makeImageData(width: 2400, height: 1200, type: .png)
        let importedPhoto = try #require(await ChatBackgroundPhoto.downsample(input))
        
        try store.save(.photo(importedPhoto), for: photoRoomID)
        try store.save(.colour(.purple), for: otherRoomID)
        #expect(store.background(for: photoRoomID) == .photo(importedPhoto))
        
        let reloaded = ChatBackgroundStore(directory: firstAccount)
        guard case let .photo(reloadedPhoto) = reloaded.background(for: photoRoomID) else {
            Issue.record("Expected persisted photo background after reload")
            return
        }
        #expect(reloadedPhoto == importedPhoto)
        let decoded = try SyntheticImageFixture.decodeJPEG(reloadedPhoto)
        #expect(decoded.width == 1600)
        #expect(decoded.height == 800)
        #expect(reloaded.background(for: otherRoomID) == .colour(.purple))
        #expect(ChatBackgroundStore(directory: secondAccount).background(for: photoRoomID) == .standard)
        
        try reloaded.save(.standard, for: photoRoomID)
        let afterReset = ChatBackgroundStore(directory: firstAccount)
        #expect(afterReset.background(for: photoRoomID) == .standard)
        #expect(afterReset.background(for: otherRoomID) == .colour(.purple))
    }
}

enum SyntheticImageFixture {
    struct DecodedImage {
        let type: UTType
        let width: Int
        let height: Int
        let orientation: CGImagePropertyOrientation?
    }
    
    static func makeImageData(width: Int,
                              height: Int,
                              type: UTType = .png,
                              orientation: CGImagePropertyOrientation? = nil) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let context = try #require(CGContext(data: nil,
                                             width: width,
                                             height: height,
                                             bitsPerComponent: 8,
                                             bytesPerRow: 0,
                                             space: colorSpace,
                                             bitmapInfo: bitmapInfo))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        
        let cgImage = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation {
            properties[kCGImagePropertyOrientation] = orientation.rawValue
        }
        CGImageDestinationAddImage(destination, cgImage, properties.isEmpty ? nil : properties as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }
    
    static func inspect(_ data: Data) throws -> DecodedImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let typeIdentifier = try #require(CGImageSourceGetType(source)) as String
        let type = try #require(UTType(typeIdentifier))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)
            .map(\.uint32Value)
            .flatMap(CGImagePropertyOrientation.init(rawValue:))
        return DecodedImage(type: type, width: image.width, height: image.height, orientation: orientation)
    }
    
    static func decodeJPEG(_ data: Data) throws -> DecodedImage {
        let decoded = try inspect(data)
        #expect(decoded.type == .jpeg)
        #expect(decoded.orientation == nil || decoded.orientation == .up)
        let uiImage = try #require(UIImage(data: data))
        #expect(uiImage.imageOrientation == .up)
        #expect(uiImage.size == CGSize(width: decoded.width, height: decoded.height))
        return decoded
    }
}
