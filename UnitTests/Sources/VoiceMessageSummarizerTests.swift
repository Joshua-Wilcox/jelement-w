//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct VoiceMessageSummarizerTests {
    @Test("Sentence segmentation preserves tense, negation, uncertainty, and abbreviations verbatim")
    func segmentPunctuatedTranscript() {
        let transcript = """
        Hey! We agreed to meet in the library this Friday at 3pm. \
        The room booking is still unconfirmed. \
        We have not approved the launch, and Dr. Smith won’t sign off before 3.5pm. \
        Please bring the revised diagram.
        """
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages == [
            "Hey!",
            "We agreed to meet in the library this Friday at 3pm.",
            "The room booking is still unconfirmed.",
            "We have not approved the launch, and Dr. Smith won’t sign off before 3.5pm.",
            "Please bring the revised diagram."
        ])
    }
    
    @Test("Sentence segmentation preserves Unicode scripts, combining marks, and multi-scalar emoji")
    func segmentUnicodeTranscript() {
        let transcript = [
            "Café résumé naïve — e\u{0301}cole at 14:00.",
            "Great job 👨‍👩‍👧‍👦! Meet at 🇬🇧 HQ.",
            "来週の金曜日に図書館で会いましょう。部屋の予約はまだ確認できていません。",
            "اتفقنا على الاجتماع يوم الجمعة. الحجز غير مؤكد بعد.",
            "Мы договорились встретиться в пятницу. Бронирование ещё не подтверждено."
        ].joined(separator: "\n")
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages == [
            "Café résumé naïve — e\u{0301}cole at 14:00.",
            "Great job 👨‍👩‍👧‍👦!",
            "Meet at 🇬🇧 HQ.",
            "来週の金曜日に図書館で会いましょう。",
            "部屋の予約はまだ確認できていません。",
            "اتفقنا على الاجتماع يوم الجمعة.",
            "الحجز غير مؤكد بعد.",
            "Мы договорились встретиться в пятницу.",
            "Бронирование ещё не подтверждено."
        ])
    }
    
    @Test("Bullet segmentation unwraps reduction markers without corrupting negative numbers or emphasis")
    func segmentReductionBullets() {
        let reductionInput = [
            "• We agreed to meet in the library this Friday at 3pm.",
            "• The room booking is still unconfirmed",
            "• • Double bullet stays clean",
            "  - Bring the revised diagram",
            "* Don't cancel the reservation",
            "  -   ",
            "•",
            "-5°C outside tomorrow.",
            "*Important* note stays intact."
        ].joined(separator: "\n")
        
        let passages = VoiceMessageSummarizer.passages(from: reductionInput)
        
        #expect(passages == [
            "We agreed to meet in the library this Friday at 3pm.",
            "The room booking is still unconfirmed",
            "Double bullet stays clean",
            "Bring the revised diagram",
            "Don't cancel the reservation",
            "-5°C outside tomorrow.",
            "*Important* note stays intact."
        ])
    }
    
    @Test("Empty, whitespace-only, and bullet-only inputs produce no passages")
    func segmentEmptyAndBulletOnlyInput() {
        #expect(VoiceMessageSummarizer.passages(from: "").isEmpty)
        #expect(VoiceMessageSummarizer.passages(from: "   \n\t  ").isEmpty)
        #expect(VoiceMessageSummarizer.passages(from: "•\n  •  \n- \n* \t").isEmpty)
    }
    
    @Test("Short unpunctuated text stays intact as a single verbatim passage")
    func segmentShortUnpunctuatedTranscript() {
        let transcript = "We might launch in May but no date is confirmed and we have not approved it yet"
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages == [transcript])
    }
    
    @Test("Long unpunctuated speech falls back to bounded word-boundary passages without dropping words")
    func segmentLongUnpunctuatedTranscript() {
        let words = [
            "hey", "just", "calling", "to", "let", "you", "know", "we", "agreed", "to", "meet",
            "in", "the", "library", "this", "friday", "at", "3pm", "the", "room", "booking", "is",
            "still", "unconfirmed", "so", "I", "will", "check", "it", "tomorrow", "and", "send",
            "an", "update", "also", "please", "bring", "the", "revised", "diagram", "for", "the",
            "presentation", "and", "let", "me", "know", "if", "wednesday", "works", "better",
            "because", "we", "have", "not", "approved", "the", "launch", "yet", "and", "need",
            "your", "final", "confirmation", "before", "sending", "anything", "out"
        ]
        let transcript = words.joined(separator: " ")
        #expect(transcript.utf8.count > 300)
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages.count >= 3)
        #expect(passages.allSatisfy { $0.utf8.count <= 150 })
        #expect(passages.joined(separator: " ") == transcript)
    }
    
    @Test("Long unpunctuated text with clause commas splits cleanly without breaking times or thousands")
    func segmentLongUnpunctuatedClauses() {
        let transcript = """
        We agreed to meet in the library this Friday at 14:30, \
        the room booking is still unconfirmed, \
        I will check it tomorrow and send an update, \
        please bring the revised diagram for 1,000 attendees, \
        and we have not approved the launch date yet
        """
        #expect(transcript.utf8.count > 150)
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages.count == 2)
        #expect(passages.allSatisfy { $0.utf8.count <= 150 })
        #expect(passages.joined(separator: " ") == transcript)
        #expect(passages.first?.hasSuffix(",") == true)
        #expect(passages.contains { $0.contains("14:30") })
        #expect(passages.contains { $0.contains("1,000") })
    }
    
    @Test("Long unpunctuated Japanese without spaces splits on word boundaries without losing characters")
    func segmentLongUnpunctuatedCJKTranscript() {
        let transcript = String(repeating: "来週の金曜日に図書館で会いましょう部屋の予約はまだ確認できていません", count: 4)
        #expect(transcript.utf8.count > 150)
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages.count >= 3)
        #expect(passages.allSatisfy { !$0.isEmpty && $0.utf8.count <= 150 })
        #expect(passages.joined() == transcript)
    }
    
    @Test("Long unbroken emoji sequence splits on grapheme cluster boundaries without corrupting emoji")
    func segmentLongUnbrokenEmojiSequence() {
        let family = "👨‍👩‍👧‍👦"
        let transcript = String(repeating: family, count: 20)
        #expect(transcript.utf8.count > 150)
        
        let passages = VoiceMessageSummarizer.passages(from: transcript)
        
        #expect(passages.count >= 4)
        #expect(passages.allSatisfy { !$0.isEmpty && $0.utf8.count <= 150 })
        #expect(passages.joined() == transcript)
        #expect(passages.allSatisfy { $0.allSatisfy { $0 == Character(family) } })
    }
    
    @Test("Punctuated sentences up to 240 bytes stay intact instead of splitting mid-sentence")
    func segmentModeratePunctuatedSentence() {
        let sentence = """
        We agreed to meet in the library this Friday at 3pm, and although the room booking \
        is still unconfirmed and we have not approved the final agenda yet, I'll check tomorrow \
        and send an update.
        """
        #expect(sentence.utf8.count > 150)
        #expect(sentence.utf8.count <= 240)
        
        let passages = VoiceMessageSummarizer.passages(from: sentence)
        
        #expect(passages == [sentence])
    }
    
    @Test("Overlapping source passages keep requests and negated subjects intact near every split")
    func unpunctuatedPassageContext() {
        let statements = [
            "please confirm the library room before friday",
            "the budget has not been approved so wait before spending money",
            "do not book flights until the venue is confirmed"
        ]
        for padding in 0..<30 {
            let transcript = String(repeating: "background ", count: padding)
                + statements.joined(separator: String(repeating: " background", count: 20))
            let passages = VoiceMessageSummarizer.selectionPassages(from: transcript)
            #expect(passages.allSatisfy { transcript.contains($0) && $0.utf8.count <= 300 })
            for statement in statements {
                #expect(passages.contains { $0.contains(statement) })
            }
        }
    }
    
    @Test("Context windows preserve complete long identifiers instead of appending a truncated token")
    func longTokenContext() {
        let identifier = "https://example.test/" + String(repeating: "a", count: 100)
        let transcript = String(repeating: "background detail ", count: 20) + identifier
            + String(repeating: " more background detail", count: 25)
        
        let passages = VoiceMessageSummarizer.selectionPassages(from: transcript)
        
        #expect(passages.contains { $0.contains(identifier) })
        #expect(passages.allSatisfy { !$0.contains("https://") || $0.contains(identifier) })
        #expect(passages.allSatisfy { transcript.range(of: $0, options: .literal) != nil })
    }
    
    @Test("Invisible Unicode characters remain present in literal source passages", arguments: ["\u{00AD}", "\u{200B}", "\u{2060}"])
    func literalUnicodePassages(invisible: String) {
        let marker = "do\(invisible)not\(invisible)book\(invisible)flights"
        for padding in 0..<20 {
            let transcript = String(repeating: "background ", count: padding + 30) + marker
                + String(repeating: " more background", count: 30)
            let passages = VoiceMessageSummarizer.selectionPassages(from: transcript)
            
            #expect(passages.contains { $0.range(of: marker, options: .literal) != nil })
            #expect(passages.allSatisfy { transcript.range(of: $0, options: .literal) != nil })
        }
    }
    
    @Test("Selection prompt numbers passages from one and distinguishes single, transcript, and combining modes")
    func selectionPromptFormatting() {
        let passages = [
            "We agreed to meet in the library this Friday at 3pm.",
            "We have not approved the launch."
        ]
        
        let transcriptPrompt = VoiceMessageSummarizer.selectionPrompt(for: passages, isCombining: false)
        let combiningPrompt = VoiceMessageSummarizer.selectionPrompt(for: passages, isCombining: true)
        let singlePrompt = VoiceMessageSummarizer.selectionPrompt(for: [passages[0]], isCombining: false)
        
        #expect(transcriptPrompt.contains("between 1 and 2 passage numbers (from 1 to 2)"))
        #expect(transcriptPrompt.contains("transcript:"))
        #expect(transcriptPrompt.contains("[1] We agreed to meet in the library this Friday at 3pm.\n[2] We have not approved the launch."))
        #expect(combiningPrompt.contains("all parts of the same voice message:"))
        #expect(combiningPrompt.contains("[1] We agreed to meet in the library this Friday at 3pm.\n[2] We have not approved the launch."))
        #expect(singlePrompt.contains("Select passage number 1"))
        #expect(singlePrompt.contains("[1] We agreed to meet in the library this Friday at 3pm."))
    }
    
    @Test("Selection mapping resolves exact source passages in the model's ranking order")
    func selectRankedPassages() throws {
        let passages = [
            "We have not approved the launch.",
            "Hey, quick update.",
            "We might launch in May, but no date is confirmed.",
            "Please bring the revised diagram."
        ]
        
        let selected = try VoiceMessageSummarizer.selectPassages(ids: [4, 3, 1], from: passages)
        
        #expect(selected == [
            "Please bring the revised diagram.",
            "We might launch in May, but no date is confirmed.",
            "We have not approved the launch."
        ])
    }
    
    @Test("Selection mapping drops duplicate IDs and duplicate passage text while preserving first-seen order")
    func selectDuplicateIDsAndPassages() throws {
        let passages = [
            "We agreed to meet on Friday.",
            "The room booking is still unconfirmed.",
            "We agreed to meet on Friday."
        ]
        
        let selected = try VoiceMessageSummarizer.selectPassages(ids: [2, 2, 1, 3, 1], from: passages)
        
        #expect(selected == [
            "The room booking is still unconfirmed.",
            "We agreed to meet on Friday."
        ])
    }
    
    @Test("Selection mapping ignores out-of-range IDs while keeping valid selections in order")
    func selectMixedValidAndOutOfRangeIDs() throws {
        let passages = [
            "First point.",
            "Second point.",
            "Third point."
        ]
        
        let selected = try VoiceMessageSummarizer.selectPassages(ids: [-3, 0, 99, 3, Int.max, 1, Int.min], from: passages)
        
        #expect(selected == [
            "Third point.",
            "First point."
        ])
    }
    
    @Test("All-invalid selection IDs fail safely with generationFailed")
    func selectAllInvalidIDs() {
        let passages = ["First point.", "Second point."]
        
        #expect(throws: VoiceMessageSummaryError.generationFailed) {
            try VoiceMessageSummarizer.selectPassages(ids: [-1, 0, 3, 42], from: passages)
        }
    }
    
    @Test("Empty selection IDs, empty passages, or whitespace-only passages fail safely")
    func selectEmptyInputs() {
        #expect(throws: VoiceMessageSummaryError.generationFailed) {
            try VoiceMessageSummarizer.selectPassages(ids: [], from: ["First point."])
        }
        #expect(throws: VoiceMessageSummaryError.generationFailed) {
            try VoiceMessageSummarizer.selectPassages(ids: [1], from: [])
        }
        #expect(throws: VoiceMessageSummaryError.generationFailed) {
            try VoiceMessageSummarizer.selectPassages(ids: [1], from: ["   "])
        }
    }
    
    @Test("Selection mapping caps results at five unique valid passages after dropping invalid and duplicate IDs")
    func selectMoreThanFivePassages() throws {
        let passages = (1...7).map { "Passage \($0)." }
        
        let capped = try VoiceMessageSummarizer.selectPassages(ids: [7, 6, 5, 4, 3, 2, 1], from: passages)
        let afterFiltering = try VoiceMessageSummarizer.selectPassages(ids: [0, 1, 1, 99, 2, 3, -4, 4, 5, 6], from: passages)
        
        #expect(capped == ["Passage 7.", "Passage 6.", "Passage 5.", "Passage 4.", "Passage 3."])
        #expect(afterFiltering == ["Passage 1.", "Passage 2.", "Passage 3.", "Passage 4.", "Passage 5."])
    }
    
    @Test("Extractive pipeline returns exact source passages with tense and negation intact")
    func extractiveSummarizeShortTranscript() async throws {
        let transcript = "Hey! We agreed to meet in the library this Friday at 3pm. The room booking is still unconfirmed. Please bring the revised diagram."
        let summarizer = makeExtractiveSummarizer { _, _ in
            [4, 2, 3]
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(points == [
            "Please bring the revised diagram.",
            "We agreed to meet in the library this Friday at 3pm.",
            "The room booking is still unconfirmed."
        ])
    }
    
    @Test("Long extractive summaries keep the highest-ranked source passage from each of the five sections")
    func extractiveSummarizeLongTranscriptFiveSections() async throws {
        let sections = (1...5).map { index in
            let filler = String(repeating: "Background note for section \(index). ", count: 14)
            return "\(filler)Key decision for section \(index) is still unconfirmed. "
        }
        let transcript = sections.joined()
        #expect(transcript.utf8.count > 1800)
        
        let summarizer = makeExtractiveSummarizer { passages, _ in
            if let keyIndex = passages.firstIndex(where: { $0.hasPrefix("Key decision for section ") }) {
                return [keyIndex + 1, 1]
            }
            return [1]
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(points == (1...5).map { "Key decision for section \($0) is still unconfirmed." })
    }
    
    @Test("Long unpunctuated transcripts condense into bounded source passages covering beginning, middle, and end")
    func extractiveSummarizeLongUnpunctuatedTranscript() async throws {
        let filler = String(repeating: "just rambling about background context and weather today ", count: 8)
        let markers = [
            "please confirm the library room before friday",
            "we have not approved the contractor budget yet",
            "the design review might move to wednesday afternoon",
            "don't publish the release notes until legal replies",
            "please bring the revised architecture diagram tomorrow"
        ]
        let transcript = markers.map { "\(filler)\($0) \(filler)" }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(transcript.utf8.count > 2400)
        #expect(!transcript.contains("."))
        #expect(!transcript.contains("!"))
        #expect(!transcript.contains("?"))
        
        let summarizer = makeExtractiveSummarizer { passages, _ in
            for marker in markers {
                if let match = passages.firstIndex(where: { $0.contains(marker) }) {
                    return [match + 1]
                }
            }
            return [1]
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(points.count == 5)
        #expect(points.allSatisfy { $0.utf8.count <= 300 })
        #expect(points.allSatisfy { transcript.contains($0) })
        #expect(points.joined(separator: " ").utf8.count < transcript.utf8.count / 3)
        for marker in markers {
            #expect(points.contains { $0.contains(marker) })
        }
    }
    
    @Test("Long-note section boundaries keep complete requests and their subjects together")
    func longNotePassageBoundaries() async throws {
        let actions = [
            "Please send the revised diagram by Tuesday.",
            "We agreed to meet in the library on Friday at 3pm.",
            "Please check the venue booking tomorrow because it is still unconfirmed.",
            "The budget has not been approved, so wait before spending money.",
            "Do not book flights until the venue is confirmed."
        ]
        let filler = String(repeating: "I took a quiet walk through the park yesterday. The weather was mild and nothing else needs a reply. ", count: 5)
        let transcript = actions.map { $0 + " " + filler }.joined(separator: "\n")
        #expect(transcript.utf8.count > 1800)
        let summarizer = makeExtractiveSummarizer { passages, _ in
            let actionIDs = passages.enumerated().compactMap { index, passage in
                actions.contains(passage) ? index + 1 : nil
            }
            return actionIDs.isEmpty ? [1] : actionIDs
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(points == actions)
    }
    
    @Test("Multi-chunk reductions retain the complete subject and negation of an important statement")
    func chunkPassageBoundaries() async throws {
        let action = "The budget has not been approved, so wait before spending money."
        let filler = String(repeating: "Background statement about the weather. ", count: 300)
        let transcript = filler + action + " " + filler
        #expect(transcript.utf8.count > 12000)
        let summarizer = makeExtractiveSummarizer { passages, _ in
            passages.firstIndex(of: action).map { [$0 + 1] } ?? [1]
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(points.contains(action))
        #expect(points.allSatisfy { transcript.contains($0) })
    }
    
    @Test("Multi-chunk bullet reductions unwrap bullet prefixes and return exact source sentences")
    func extractiveSummarizeReductionBullets() async throws {
        // Long enough for multiple 1800-byte chunks inside a single section (> 1800 bytes each section).
        let filler = String(repeating: "Routine status update about ongoing tasks. ", count: 250)
        let highlight = "We have not approved the budget for May."
        let transcript = filler + highlight
        var sawBulletReduction = false
        
        let summarizer = makeExtractiveSummarizer { passages, isCombining in
            if isCombining {
                sawBulletReduction = true
                #expect(passages.allSatisfy { !$0.hasPrefix("•") })
            }
            if let highlightIndex = passages.firstIndex(of: highlight) {
                return [highlightIndex + 1]
            }
            return [1]
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(sawBulletReduction)
        #expect(points.contains(highlight))
        #expect(points.allSatisfy { !$0.hasPrefix("•") })
    }
    
    @Test("Context-limit retries preserve whole source sentences, including their negations")
    func extractiveSummarizeContextExceededSplit() async throws {
        let transcript = "We agreed to meet on Friday at 3pm. Don't send the invoice yet. Please bring the revised diagram."
        var sawCombiningCall = false
        
        let summarizer = VoiceMessageSummarizer { text, isCombining in
            if !isCombining, text.count > 50 {
                throw VoiceMessageSummaryError.contextExceeded
            }
            let passages = VoiceMessageSummarizer.selectionPassages(from: text)
            if isCombining {
                sawCombiningCall = true
                return try VoiceMessageSummarizer.selectPassages(ids: Array(1...passages.count), from: passages)
            }
            return try VoiceMessageSummarizer.selectPassages(ids: [passages.count], from: passages)
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(sawCombiningCall)
        #expect(points == [
            "We agreed to meet on Friday at 3pm.",
            "Don't send the invoice yet.",
            "Please bring the revised diagram."
        ])
    }
    
    @Test("Repeated context-limit errors preserve ranked source points from both halves without duplicates")
    func recursiveSummaryContextLimit() async throws {
        let statements = [
            "Do not book flights until the venue is confirmed.",
            "The budget has not been approved, so wait before spending money.",
            "We agreed to meet on Friday at 3pm.",
            "Please bring the revised diagram."
        ]
        let transcript = (statements + [statements[0]]).joined(separator: " ")
        var rejectedCombinations = 0
        let summarizer = VoiceMessageSummarizer { text, isCombining in
            if isCombining {
                rejectedCombinations += 1
                throw VoiceMessageSummaryError.contextExceeded
            }
            if text.utf8.count > 90 {
                throw VoiceMessageSummaryError.contextExceeded
            }
            return VoiceMessageSummarizer.selectionPassages(from: text)
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(rejectedCombinations > 1)
        #expect(points.count == statements.count)
        #expect(Set(points) == Set(statements))
    }
    
    @Test("Long-note reductions recover from context limits within bounded combining batches", arguments: [false, true])
    func longSummaryReductionContextLimit(verbose: Bool) async throws {
        let sentences = (1...(verbose ? 100 : 600)).map { index in
            "Source note \(index) has not been approved" + String(repeating: " for this agenda", count: verbose ? 15 : 0) + "."
        }
        let transcript = sentences.joined(separator: " ")
        var receivedChunks: [String] = []
        var combinationSizes: [Int] = []
        let summarizer = VoiceMessageSummarizer { text, isCombining in
            if isCombining {
                combinationSizes.append(text.utf8.count)
                throw VoiceMessageSummaryError.contextExceeded
            }
            receivedChunks.append(text)
            return Array(VoiceMessageSummarizer.selectionPassages(from: text).prefix(5))
        }
        
        let points = try await summarizer.summarize(transcript)
        
        #expect(!combinationSizes.isEmpty)
        #expect(combinationSizes.allSatisfy { $0 <= 3600 })
        #expect(receivedChunks.joined(separator: " ").split(whereSeparator: \.isWhitespace) == transcript.split(whereSeparator: \.isWhitespace))
        #expect(points.count == 5)
        #expect(Set(points).count == 5)
        #expect(points.allSatisfy { sentences.contains($0) })
    }
    
    @Test("All-invalid model selection fails summarization safely with generationFailed")
    func extractiveSummarizeAllInvalidSelection() async {
        let summarizer = makeExtractiveSummarizer { _, _ in [0, 99] }
        
        await #expect(throws: VoiceMessageSummaryError.generationFailed) {
            try await summarizer.summarize("We agreed to meet on Friday. Don't forget the slides.")
        }
    }
    
    @Test("Cancelled summarization throws CancellationError without running generation", arguments: [false, true])
    func extractiveSummarizeCancellation(longTranscript: Bool) async {
        var generateCalled = false
        let summarizer = VoiceMessageSummarizer { _, _ in
            generateCalled = true
            return ["Should not run."]
        }
        
        let task = Task {
            try await summarizer.summarize(String(repeating: "We agreed to meet on Friday. ", count: longTranscript ? 1000 : 1))
        }
        task.cancel()
        
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(!generateCalled)
    }
    
    @Test("Cancellation during generation is preserved when the generator reports another error")
    func generationCancellation() async {
        let summarizer = VoiceMessageSummarizer { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw VoiceMessageSummaryError.generationFailed
        }
        let task = Task { try await summarizer.summarize("Do not book flights until the venue is confirmed.") }
        
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }
}

// MARK: - Helpers

private extension VoiceMessageSummarizerTests {
    func makeExtractiveSummarizer(selectIDs: @escaping (_ passages: [String], _ isCombining: Bool) -> [Int]) -> VoiceMessageSummarizer {
        VoiceMessageSummarizer { text, isCombining in
            let passages = VoiceMessageSummarizer.selectionPassages(from: text)
            let ids = selectIDs(passages, isCombining)
            return try VoiceMessageSummarizer.selectPassages(ids: ids, from: passages)
        }
    }
}
