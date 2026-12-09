import CoreServices
import Foundation

enum SystemDictionary {
    static func chineseGloss(for text: String) async -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard word.range(of: "^[A-Za-z][A-Za-z'’-]{0,47}$", options: .regularExpression) != nil else { return nil }
        let term = word as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(term))
        guard let raw = DCSCopyTextDefinition(nil, term, range)?.takeRetainedValue() else { return nil }
        return chineseGloss(fromDefinition: raw as String)
    }

    static func chineseGloss(fromDefinition definition: String) -> String? {
        // Leave out inline example sentences and pronunciation before selecting the short senses.
        let head = definition.split(separator: "▸", maxSplits: 1).first.map(String.init) ?? definition
        guard let pattern = try? NSRegularExpression(pattern: #"\p{Han}{1,22}(?:[、，或及和与]\p{Han}{1,22}){0,2}"#) else { return nil }
        let matches = pattern.matches(in: head, range: NSRange(head.startIndex..., in: head))
        var seen: Set<String> = []
        let senses = matches.compactMap { match -> String? in
            guard let range = Range(match.range, in: head) else { return nil }
            let phrase = String(head[range])
            return seen.insert(phrase).inserted ? phrase : nil
        }.prefix(3)
        guard !senses.isEmpty else { return nil }
        let gloss = senses.joined(separator: "；")
        return gloss.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? gloss
    }
}
