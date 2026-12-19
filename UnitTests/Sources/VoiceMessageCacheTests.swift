//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Synchronization
import Testing

final class VoiceMessageCacheTests {
    private let voiceMessageCache: VoiceMessageCache
    private let fileProtectionSpy: FileProtectionSpy
    private let mediaSource: MediaSourceProxy
    private let fileManager = FileManager.default
    
    private let testFilename = "test-file"
    private let mpeg4aacFileExtension = "m4a"
    private let testTemporaryDirectory = URL.temporaryDirectory.appendingPathComponent("test-voice-message-cache")
    
    init() throws {
        let spy = FileProtectionSpy()
        fileProtectionSpy = spy
        voiceMessageCache = VoiceMessageCache { protection, url in
            try spy.apply(protection, to: url)
        }
        voiceMessageCache.clearCache()
        
        mediaSource = try MediaSourceProxy(url: .mockMXCAudio, mimeType: "audio/ogg")
        
        try? fileManager.removeItem(at: testTemporaryDirectory)
        try fileManager.createDirectory(at: testTemporaryDirectory, withIntermediateDirectories: true)
    }
    
    isolated deinit {
        voiceMessageCache.clearCache()
        try? fileManager.removeItem(at: testTemporaryDirectory)
    }
    
    @Test("The cached file URL is returned only after storing the audio file with complete protection")
    func fileURL() throws {
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileProtectionSpy.requests.isEmpty)
        
        let temporaryFileURL = try createTemporaryFile(named: testFilename, withExtension: mpeg4aacFileExtension)
        guard case .success(let cachedURL) = voiceMessageCache.cache(mediaSource: mediaSource, using: temporaryFileURL, move: true) else {
            Issue.record("A success is expected")
            return
        }
        
        #expect(cachedURL == voiceMessageCache.fileURL(for: mediaSource))
        try expectCompleteFileProtection(at: cachedURL)
    }
    
    @Test("Caching fails for files without the preferred extension")
    func cacheInvalidFileExtension() throws {
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        
        let mpegFileURL = try createTemporaryFile(named: testFilename, withExtension: "mpg")
        guard case .failure(let error) = voiceMessageCache.cache(mediaSource: mediaSource, using: mpegFileURL, move: true) else {
            Issue.record("An error is expected")
            return
        }
        
        #expect(error == .invalidFileExtension)
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileProtectionSpy.requests.isEmpty)
    }
    
    @Test("Copying into the cache keeps the source file and applies complete protection")
    func cacheCopy() throws {
        let fileURL = try createTemporaryFile(named: testFilename, withExtension: mpeg4aacFileExtension)
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)))
        
        guard case .success(let cacheURL) = voiceMessageCache.cache(mediaSource: mediaSource, using: fileURL, move: false) else {
            Issue.record("A success is expected")
            return
        }
        
        #expect(fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)))
        #expect(fileManager.fileExists(atPath: cacheURL.path(percentEncoded: false)))
        try expectCompleteFileProtection(at: cacheURL)
    }
    
    @Test("Moving into the cache removes the source file and applies complete protection")
    func cacheMove() throws {
        let fileURL = try createTemporaryFile(named: testFilename, withExtension: mpeg4aacFileExtension)
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)))
        
        guard case .success(let cacheURL) = voiceMessageCache.cache(mediaSource: mediaSource, using: fileURL, move: true) else {
            Issue.record("A success is expected")
            return
        }
        
        #expect(!fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)))
        #expect(fileManager.fileExists(atPath: cacheURL.path(percentEncoded: false)))
        try expectCompleteFileProtection(at: cacheURL)
    }
    
    @Test("Caching fails and removes the destination file when applying complete file protection throws")
    func cacheProtectionFailure() throws {
        let fileURL = try createTemporaryFile(named: testFilename, withExtension: mpeg4aacFileExtension)
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileProtectionSpy.requests.isEmpty)
        
        fileProtectionSpy.failNextProtection()
        guard case .failure(let error) = voiceMessageCache.cache(mediaSource: mediaSource, using: fileURL, move: false) else {
            Issue.record("An error is expected")
            return
        }
        
        #expect(error == .failedStoringFileInCache)
        #expect(voiceMessageCache.fileURL(for: mediaSource) == nil)
        #expect(fileProtectionSpy.requests.map(\.protection) == [.complete])
        let destinationURL = try #require(fileProtectionSpy.requests.first?.url)
        #expect(!fileManager.fileExists(atPath: destinationURL.path(percentEncoded: false)))
    }
    
    private func createTemporaryFile(named filename: String, withExtension fileExtension: String) throws -> URL {
        let temporaryFileURL = testTemporaryDirectory.appendingPathComponent(filename).appendingPathExtension(fileExtension)
        try Data().write(to: temporaryFileURL)
        return temporaryFileURL
    }
    
    private func expectCompleteFileProtection(at url: URL) throws {
        #expect(fileProtectionSpy.requests == [.init(protection: .complete, url: url)])
        // Simulator volumes do not persist or report hardware data-protection classes.
        #if !targetEnvironment(simulator)
        let attributes = try fileManager.attributesOfItem(atPath: url.path(percentEncoded: false))
        #expect(attributes[.protectionKey] as? FileProtectionType == .complete)
        #endif
    }
}

private nonisolated struct FileProtectionRequest: Equatable, Sendable {
    let protection: FileProtectionType
    let url: URL
}

private nonisolated enum FileProtectionSpyError: Error {
    case failed
}

private final nonisolated class FileProtectionSpy: Sendable {
    private struct State {
        var requests: [FileProtectionRequest] = []
        var shouldFail = false
    }
    
    private let state = Mutex(State())
    
    var requests: [FileProtectionRequest] {
        state.withLock { $0.requests }
    }
    
    func failNextProtection() {
        state.withLock { $0.shouldFail = true }
    }
    
    func apply(_ protection: FileProtectionType, to url: URL) throws {
        let shouldFail = state.withLock { state in
            state.requests.append(.init(protection: protection, url: url))
            let shouldFail = state.shouldFail
            state.shouldFail = false
            return shouldFail
        }
        if shouldFail {
            throw FileProtectionSpyError.failed
        }
        try VoiceMessageCache.applyFileProtection(protection, to: url)
    }
}
