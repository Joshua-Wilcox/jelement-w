//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import NaturalLanguage

/// Rejects detectable contradictions before the independent local model review.
enum VoiceSummaryChecks {
    private struct Quantity {
        let value: String
        let left: String?
        let right: String?
        
        var digits: String { value.filter(\.isNumber) }
        
        static func parse(_ text: String) -> [Self] {
            let token = #/(?:[-−+]?\p{Sc}\h?[-−+]?|[-−+]\h?)?\p{Nd}+(?:[.,:/’'٫٬-]\p{Nd}+|\h\p{Nd}{3})*(?:\h?(?:[aApP][mM](?!\p{L})|[%٪\p{Sc}]))?/#
            return text.matches(of: token).map { match in
                let prefix = text[..<match.range.lowerBound]
                let suffix = text[match.range.upperBound...]
                return Self(value: match.output.lowercased(),
                            left: prefix.split { !$0.isLetter }.last?.lowercased(),
                            right: suffix.split(maxSplits: 1) { !$0.isLetter }.first?.lowercased())
            }
        }
        
        func matches(in source: [Self]) -> Bool {
            let exact = source.filter { $0.value == value }
            guard !exact.isEmpty else { return false }
            // A shorter amount can coincide with an unrelated deadline elsewhere in the note.
            let clock = value.wholeMatch(of: VoiceSummarySchedule.clock) != nil
            let ambiguous = source.contains { $0.value != value && $0.digits.hasPrefix(digits) && (!clock || $0.value != $0.digits) }
            if !ambiguous { return true }
            return exact.contains { item in
                (left != nil && left == item.left) || (right != nil && right == item.right)
            }
        }
    }
    
    static func preservesQuantities(_ claim: String, in source: String) -> Bool {
        let quantities = Quantity.parse(claim)
        guard !quantities.isEmpty else { return true }
        let original = Quantity.parse(source)
        return quantities.allSatisfy { $0.matches(in: original) }
    }
    
    static func hasProhibition(_ source: String) -> Bool {
        source.lowercased().contains(#/\bplease (?:do not|don['’]t)\b/#)
    }
    
    static func coversDetails(_ points: [String], in source: String) -> Bool {
        let summary = points.joined(separator: " ").lowercased()
        if hasProhibition(source), !summary.contains(#/\b(?:no|not|never|avoid|without|hold off|refrain|\w+n['’]t)\b/#) { return false }
        // A later cancellation or a replacement in words can retire the only numeric detail.
        let (original, proposed) = (source.lowercased(), Set(Quantity.parse(summary).map(\.value)))
        let (times, counts) = (original.matches(of: VoiceSummarySchedule.clock), Set(Quantity.parse(original).filter { $0.value == $0.digits }.map(\.value)))
        let isolated = [times.count == 1 ? String(times[0].output) : nil, counts.count == 1 ? counts.first : nil]
        for value in isolated.compactMap({ $0 }) where !proposed.contains(value) {
            guard let range = original.range(of: value, options: .backwards) else { return false }
            let following = original[range.upperBound...].prefix { value != counts.first || !$0.isNumber }
            if !following.contains(#/\b(?:correction|actually|instead|(moved|rescheduled|rebooked) [^.!?]*?\b(to|for) \p{L}+|cancel\w*|scratch that|change of plan|changed|make (?:it|that)|no longer|(?:do not|don['’]t) \w+ any)\b/#) { return false }
        }
        let replacement = #/\b(?:make (?:it|that)|correction[:,]?(?:\s+we need)?)\s+(\d+)(?:\s+instead)?[.!?]*\s*$/#
        guard counts.count == 2, let correction = original.firstMatch(of: replacement) else { return true }
        return counts.intersection(proposed) == [String(correction.1)]
    }
    
    static func preservesMeaning(_ claim: String, in source: String) -> Bool {
        let directive = #/\b(?:keep (?:the |all )?current decisions?|use (?:digits|reported speech|your own words)|omit (?:superseded|outdated) details|paraphrase without numbering)\b/#
        if claim.lowercased().matches(of: directive).contains(where: { !source.localizedCaseInsensitiveContains(String($0.output)) }) { return false }
        let originalText = source.lowercased()
        for action in claim.lowercased().matches(of: #/\b(\w{3,})ed\b/#) {
            if !originalText.contains(action.1 + "ed"), ["to ", "will ", "please ", "should "].contains(where: { originalText.contains($0 + action.1 + " ") }) { return false }
        }
        if claim.count >= 22, source.count >= 22,
           let original = confidentLanguage(of: source), let proposed = confidentLanguage(of: claim),
           original != proposed { return false }
        
        let sentences = VoiceMessageSummarizer.passages(from: source).filter { !VoiceMessageSummarizer.isFiller($0) }
        guard sentences.count == 1 else {
            return attributionMatches(claim, in: sentences)
        }
        return shortClaimMatches(claim, source: sentences[0])
    }
    
    private static func shortClaimMatches(_ claim: String, source: String) -> Bool {
        let original = words(source)
        let proposed = words(claim)
        // Whitespace is not a reliable word boundary in many languages.
        guard original.count > 1, !proposed.isEmpty else { return true }
        let sourceWords = Set(original)
        let claimWords = Set(proposed)
        if claimWords.isStrictSuperset(of: sourceWords), proposed.count > original.count, original.count > 2 { return false }
        if !namesAgree(claim, source: source) { return false }
        if source.count < 100, proposed.count <= 3, !proposed.contains(where: sourceWords.contains) { return false }
        
        if original.count >= 3, proposed.count <= 3, let last = proposed.last, !sourceWords.contains(last),
           proposed.first == original.first, claimWords.intersection(sourceWords).count == 1 { return false }
        return preservesQualifiers(claim, claimWords: claimWords, source: source, sourceWords: sourceWords)
    }
    
    // A name introduced elsewhere in a note cannot replace the subject of an otherwise verbatim statement.
    private static func attributionMatches(_ claim: String, in sentences: [String]) -> Bool {
        let proposed = words(claim)
        guard let subject = proposed.first, proposed.count >= 3 else { return true }
        let original = sentences.map(words)
        if original.contains(proposed) { return true }
        return !original.contains { words in
            words.first != subject && words.dropFirst().elementsEqual(proposed.dropFirst())
        }
    }
    
    private static func preservesQualifiers(_ claim: String, claimWords: Set<String>, source: String, sourceWords: Set<String>) -> Bool {
        let negative: Set = ["not", "no", "never", "without", "cannot", "unconfirmed", "unpaid", "pending", "avoid", "unsure"]
        let tentative: Set = ["may", "might", "perhaps", "possibly", "possible", "think", "unsure", "maybe", "pending", "tentative", "uncertain", "uncertainty", "unclear"]
        let request: Set = ["please", "ask", "asks", "request", "requests", "can", "could", "would"]
        // "Meet at 4 not 3" can become "Meet at 4" without preserving the negation.
        if let replacement = source.lowercased().firstMatch(of: #/(\d+(?:[:.]\d+)?),?\s+not\s+(\d+(?:[:.]\d+)?)/#) {
            let numbers = Quantity.parse(claim).map(\.value)
            return numbers.contains(String(replacement.1)) && !numbers.contains(String(replacement.2))
        }
        if !sourceWords.isDisjoint(with: negative) || source.lowercased().contains("n't") || source.lowercased().contains("n’t") {
            if claimWords.isDisjoint(with: negative), !claim.lowercased().contains("n't"), !claim.lowercased().contains("n’t") { return false }
        }
        let conditional: Set = ["if", "whether", "unless", "provided", "depending", "depends", "conditional"]
        let question = source.contains("?")
        let qualified = !sourceWords.isDisjoint(with: tentative) || (sourceWords.contains("could") && !question)
        if qualified, claimWords.isDisjoint(with: tentative), !claimWords.contains("could"), !claim.contains("?") { return false }
        if !qualified, !question, sourceWords.isDisjoint(with: conditional), !claim.contains("?"),
           !claimWords.isDisjoint(with: tentative.union(conditional).union(["could"])) { return false }
        if !sourceWords.isDisjoint(with: conditional), claimWords.isDisjoint(with: conditional), !claim.contains("?") { return false }
        if source.contains("?") || sourceWords.contains("please") {
            let certain: Set = ["confirmed", "approved", "paid", "booked", "will", "is", "are"]
            if !claimWords.isDisjoint(with: certain), claimWords.isDisjoint(with: request), !claim.contains("?") { return false }
        }
        return true
    }
    
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init)
    }
    
    private static func namesAgree(_ claim: String, source: String) -> Bool {
        let input = source.split { !$0.isLetter }
        let terms = claim.split { !$0.isLetter }
        for (index, word) in terms.enumerated() where word.first?.isUppercase == true && word.count > 1 {
            if input.contains(word) { continue }
            if index > 0, input.contains(where: { $0.lowercased() == word.lowercased() }) { return false }
            if index == 0, input.first?.hasPrefix(word) == true { return false }
        }
        return true
    }
    
    private static func confidentLanguage(of text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let top = recognizer.languageHypotheses(withMaximum: 1).first, top.value >= 0.92 else { return nil }
        return top.key
    }
}

/// Carries explicit clock changes across reductions that might omit the words announcing a correction.
struct VoiceSummarySchedule {
    private let earlier: String
    private let later: String
    private let opening, interveningQuantity: Bool
    let corrected: Bool
    
    var guidance: String {
        if corrected {
            return "The speaker changed the time. Report just the latest arrangement at \(later). Omit the cancelled time."
        }
        if opening, interveningQuantity { return "Report entry at \(earlier) and the event at \(later). Keep other requests separate without giving them an entry time." }
        return "These are different activities. Keep each action and person with its own time, \(earlier) or \(later). Never carry a person or action from one event into the other."
    }
    
    init?(source: String) {
        let times = source.matches(of: Self.clock)
        guard times.count == 2, times[0].output != times[1].output else { return nil }
        let before = source[times[0].range.upperBound..<times[1].range.lowerBound].lowercased()
        let after = source[times[1].range.upperBound...].prefix(24).lowercased()
        let first = source[..<times[0].range.lowerBound].suffix(120).lowercased().split { ".!?;\n".contains($0) }.last ?? ""
        let update = before.split { ".!?;\n".contains($0) }.last ?? ""
        if before.contains(#/\b(?:maybe|might|perhaps|could|if|or|unless|not|never|may|would|whether|unsure|possibly|tentative|\w+n['’]t)\b/#) || after.contains(#/^\s*(?:instead\s*)?(?:\?|if\b|unless\b|maybe\b)/#) { return nil }
        let reversed = update.contains(#/\b(?:previously|formerly|originally|used to|prior time)\b/#)
        if reversed, !first.contains(#/\b(?:now|current|currently|new time)\b/#) { return nil }
        (earlier, later) = (String(times[reversed ? 1 : 0].output), String(times[reversed ? 0 : 1].output))
        interveningQuantity = before.contains(where: \.isNumber)
        opening = first.contains(#/\b(?:doors?|entry|admission)\b/#) && update.contains(#/\b(?:starts?|begins?|ends?|closes?)\b/#)
        if before.contains(#/^[\s.,!?;:–—-]*(?:scratch|cancel|ignore|disregard) (?:that|the (?:previous|first) \w+)\b/#) { corrected = true; return }
        let change = before.contains(#/\b(?:correction|new time|rescheduled|moved|plans? (?:have |has )?changed|change of plan|rebooked|time has changed|make (?:it|that))\b/#) || after.contains(#/^\s+instead\b/#)
        if opening { corrected = false; return }
        guard let same = Self.sameEvent(first, update), !same || change || reversed else { return nil }
        corrected = same
    }
    
    func applies(to input: String) -> Bool {
        let times = input.matches(of: Self.clock).map { String($0.output) }
        return times.contains(earlier) && times.contains(later)
    }
    
    func matches(_ points: [String]) -> Bool {
        if opening, !corrected, !points.contains(where: { $0.contains(earlier) && $0.lowercased().contains(#/\b(?:open\w*|entry|admission|enter\w*|access|doors?)\b/#) }) { return false }
        let times = points.joined(separator: " ").matches(of: Self.clock).map { String($0.output) }
        return times.contains(later) && times.contains(earlier) != corrected
    }
    
    private static func sameEvent(_ first: Substring, _ update: Substring) -> Bool? {
        let subject = #/^\s*(?:correction,?\s+)?(?:we (?:have )?(?:moved|rescheduled|rebooked) |the new time for )?(?:the )?(.+?)\s+(?:will |is |was |has been )?(?:starts? |opens? |moved |rescheduled |rebooked )?(?:at|to|for|is)\s*$/#
        if update.contains(#/^\s*(?:(?:correction|sorry),?\s*)?(?:it |its |we (?:have )?(?:moved|rescheduled|rebooked) it |(?:the )?(?:new )?time (?!for )|make (?:it|that)|let['’]s do |$)/#) { return true }
        guard let lhs = first.firstMatch(of: subject)?.1, let rhs = update.firstMatch(of: subject)?.1 else { return nil }
        if lhs == rhs { return true }
        // Compare the whole label, including the participant. A missing qualifier leaves identity unresolved.
        let event = #/^(?:(\w+) )?(meet(?:ing)?|call|concert)(?: (?:with )?(\w+))?$/#
        guard let a = lhs.wholeMatch(of: event), let b = rhs.wholeMatch(of: event) else { return nil }
        if a.2 != b.2, !(a.2.hasPrefix("meet") && b.2.hasPrefix("meet")) { return false }
        let (left, right) = ([a.1, a.3].compactMap { $0 }, [b.1, b.3].compactMap { $0 })
        return left.count == right.count ? left == right : nil
    }
    
    static var clock: Regex<Substring> { #/\b(?:(?:[01]?[0-9]|2[0-3]):[0-5][0-9](?:\h?[aApP][mM])?|(?:0?[1-9]|1[0-2])\h?[aApP][mM])\b/# }
}
