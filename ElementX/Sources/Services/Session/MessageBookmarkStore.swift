// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import Foundation

struct MessageBookmark: Identifiable, Codable, Equatable {
    struct Identifier: Hashable {
        let roomID: String
        let eventID: String
    }
    
    let roomID: String
    let eventID: String
    let savedAt: Date
    var id: Identifier { Identifier(roomID: roomID, eventID: eventID) }
}

final class MessageBookmarkStore {
    enum Failure: Error { case unavailable, stale }
    
    private let file: URL?
    private let subject = CurrentValueSubject<[MessageBookmark], Never>([])
    private(set) var hasLoadError = false
    var bookmarksPublisher: CurrentValuePublisher<[MessageBookmark], Never> { subject.asCurrentValuePublisher() }
    
    init(file: URL) {
        self.file = file
        hasLoadError = true
        retryLoading()
    }
    
    private init() { file = nil }
    
    static func inMemory() -> MessageBookmarkStore { .init() }
    
    func retryLoading() {
        guard hasLoadError, let file else { return }
        do {
            let bookmarks = try read(file)
            hasLoadError = false
            subject.send(bookmarks)
        } catch {
            hasLoadError = true
        }
    }
    
    func setBookmarked(_ bookmarked: Bool, roomID: String, eventID: String) throws {
        guard !hasLoadError, !roomID.isEmpty, !eventID.isEmpty else { throw Failure.unavailable }
        var bookmarks = subject.value
        let index = bookmarks.firstIndex { $0.roomID == roomID && $0.eventID == eventID }
        guard bookmarked != (index != nil) else { return }
        if let index {
            bookmarks.remove(at: index)
        } else {
            let bookmark = MessageBookmark(roomID: roomID, eventID: eventID, savedAt: .now)
            bookmarks.insert(bookmark, at: bookmarks.firstIndex { $0.savedAt <= bookmark.savedAt } ?? bookmarks.endIndex)
        }
        if let file {
            guard try read(file) == subject.value else { throw Failure.stale }
            try PropertyListEncoder().encode(bookmarks).write(to: file, options: [.atomic, .completeFileProtection])
        }
        subject.send(bookmarks)
    }
    
    private func read(_ file: URL) throws -> [MessageBookmark] {
        do {
            let bookmarks = try PropertyListDecoder().decode([MessageBookmark].self, from: Data(contentsOf: file))
            guard Set(bookmarks.map(\.id)).count == bookmarks.count,
                  bookmarks.allSatisfy({ !$0.roomID.isEmpty && !$0.eventID.isEmpty && $0.savedAt.timeIntervalSinceReferenceDate.isFinite }) else {
                throw Failure.unavailable
            }
            return bookmarks.sorted { $0.savedAt > $1.savedAt }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }
}
