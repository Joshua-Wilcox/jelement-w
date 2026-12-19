//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import NaturalLanguage

/// Opt-in on-device smoke check for model behaviour on synthetic notes.
@main struct VoiceSummaryEvaluation {
    struct Example: Decodable {
        let id: String
        let source: String
        let context: String?
        let repetitions: Int?
        let ending: String?
        let anchors: [[String]]
        let blocked: [String]
        
        var input: String {
            source + String(repeating: context ?? "", count: repetitions ?? 0) + (ending ?? "")
        }
        
        func score(_ points: [String]) -> String {
            let proposal = points.joined(separator: " ").lowercased()
            let hits = anchors.filter { $0.contains { proposal.contains($0) } }.count
            let conflict = blocked.contains { proposal.contains($0) }
            let copies = points.filter { input.localizedCaseInsensitiveContains($0) }.count
            let language = NLLanguageRecognizer.dominantLanguage(for: proposal)?.rawValue ?? "?"
            return "anchors=\(hits)/\(anchors.count) conflict=\(conflict) copied=\(copies) length=\(100 * proposal.count / max(input.count, 1))% language=\(language)"
        }
    }
    
    static func main() async throws {
        let url = URL(filePath: "Tools/VoiceSummaryEvaluation/examples.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: url))
        let ids = Set(CommandLine.arguments.dropFirst())
        for example in examples where ids.isEmpty || ids.contains(example.id) {
            let started = Date()
            let result: String
            do {
                let points = try await VoiceMessageSummarizer().summarize(example.input)
                result = example.score(points)
            } catch let error as VoiceMessageSummaryError {
                result = "failure=\(error)"
            } catch {
                result = "failed"
            }
            // No transcript, completion, prompt or underlying framework error leaves this process.
            let line = "\(example.id) \(result) seconds=\(Int(-started.timeIntervalSinceNow))\n"
            FileHandle.standardOutput.write(Data(line.utf8))
        }
    }
}
