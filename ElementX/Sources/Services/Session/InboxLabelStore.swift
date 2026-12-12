// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import SwiftUI

struct InboxLabel: Identifiable, Codable, Equatable {
    enum Icon: String, Codable, CaseIterable { case tag, chat, person, pin, home, folder }
    enum Colour: String, Codable, CaseIterable { case blue, purple, pink, red, orange, green }
    
    var id = UUID()
    var name: String
    var roomIDs: Set<String>
    var icon: Icon = .tag
    var colour: Colour = .blue
    
    func displayName(in labels: [InboxLabel]) -> String {
        let matches = labels.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard matches.count > 1, let position = matches.firstIndex(where: { $0.id == id }) else { return name }
        return UntranslatedL10n.screenLabelDuplicateIndexIos(name, position + 1, matches.count)
    }
}

final class InboxLabelStore {
    enum Failure: Error { case unavailable, stale, emptyName }
    
    private let file: URL?
    private let subject = CurrentValueSubject<[InboxLabel], Never>([])
    private(set) var hasLoadError = false
    var labelsPublisher: CurrentValuePublisher<[InboxLabel], Never> { subject.asCurrentValuePublisher() }
    
    init(file: URL) {
        self.file = file
        reload()
    }
    
    private init() {
        file = nil
    }
    
    static func inMemory() -> InboxLabelStore { .init() }
    
    func retryLoading() {
        if hasLoadError { reload() }
    }
    
    func reload() {
        guard let file else { return }
        do {
            let saved = try read(file)
            hasLoadError = false
            subject.send(saved)
        } catch {
            hasLoadError = true
            subject.send(subject.value)
        }
    }
    
    func toggle(roomID: String, labelID: UUID) throws {
        guard let original = subject.value.first(where: { $0.id == labelID }) else { throw Failure.stale }
        var updated = original
        updated.roomIDs.formSymmetricDifference([roomID])
        try save(updated, replacing: original)
    }
    
    func save(_ label: InboxLabel, replacing original: InboxLabel? = nil) throws {
        var updated = label
        updated.name = label.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updated.name.isEmpty else { throw Failure.emptyName }
        try commit(id: label.id, original: original, replacement: updated)
    }
    
    func delete(_ original: InboxLabel) throws {
        try commit(id: original.id, original: original, replacement: nil)
    }
    
    func move(from offsets: IndexSet, to destination: Int, in order: [UUID]) throws {
        guard !hasLoadError else { throw Failure.unavailable }
        var labels = subject.value
        guard labels.map(\.id) == order, !offsets.isEmpty,
              offsets.allSatisfy(labels.indices.contains), (0...labels.count).contains(destination) else { throw Failure.stale }
        labels.move(fromOffsets: offsets, toOffset: destination)
        guard labels != subject.value else { return }
        try persist(labels)
    }
    
    private func commit(id: UUID, original: InboxLabel?, replacement: InboxLabel?) throws {
        guard !hasLoadError else { throw Failure.unavailable }
        var labels = subject.value
        let index = labels.firstIndex { $0.id == id }
        guard index.map({ labels[$0] }) == original else { throw Failure.stale }
        if let index { labels.remove(at: index) }
        if let replacement { labels.insert(replacement, at: index ?? labels.endIndex) }
        try persist(labels)
    }
    
    private func persist(_ labels: [InboxLabel]) throws {
        if let file {
            guard try read(file) == subject.value else { throw Failure.stale }
            try PropertyListEncoder().encode(labels).write(to: file, options: [.atomic, .completeFileProtection])
        }
        subject.send(labels)
    }
    
    private func read(_ file: URL) throws -> [InboxLabel] {
        do {
            let labels = try PropertyListDecoder().decode([InboxLabel].self, from: Data(contentsOf: file))
            guard Set(labels.map(\.id)).count == labels.count,
                  labels.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw Failure.unavailable }
            return labels
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }
}
