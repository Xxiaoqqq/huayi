import AppKit
import AVFoundation
import NaturalLanguage
import Translation

struct SourceLanguage: Identifiable, Equatable {
    let id: String
    var locale: Locale.Language { Locale.Language(identifier: id) }
    var naturalLanguage: NLLanguage { NLLanguage(rawValue: id) }
    var name: String {
        Locale(identifier: "zh-Hans").localizedString(forIdentifier: id) ?? id
    }
    var isChinese: Bool { id == "zh" || id.hasPrefix("zh-") }

    static let chinese = Locale.Language(identifier: "zh-Hans")

    static func detect(_ text: String) -> SourceLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
        if text.unicodeScalars.allSatisfy({ $0.isASCII }),
           text.split(whereSeparator: \.isWhitespace).count == 1,
           (guesses.first?.value ?? 0) < 0.65 {
            return SourceLanguage(id: "en")
        }
        return SourceLanguage(id: recognizer.dominantLanguage?.rawValue ?? "en")
    }

    static func available() async -> [SourceLanguage] {
        var seen: Set<String> = []
        return await LanguageAvailability().supportedLanguages.compactMap { language in
            let identifier = language.maximalIdentifier
            let code = language.languageCode?.identifier ?? identifier
            let id = code == "zh" ? "zh-\(language.script?.identifier ?? "Hans")" : code
            return seen.insert(id).inserted ? SourceLanguage(id: id) : nil
        }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

struct PassageTerm: Identifiable, Hashable {
    let id: Int
    let text: String
    let range: Range<String.Index>
    let partOfSpeech: String?
    let lemma: String
    let preparedGloss: String?
    let priority: Int
}

struct Passage {
    let text: String
    let language: SourceLanguage
    let isWord: Bool
    let terms: [PassageTerm]

    var keyTerms: [PassageTerm] {
        var seen: Set<String> = []
        return Array(terms.sorted {
            ($0.priority, -$0.id) > ($1.priority, -$1.id)
        }.filter { term in
            term.priority > 0 && seen.insert(term.lemma.lowercased()).inserted
        }.prefix(2))
    }

    init(text: String, language: SourceLanguage) {
        self.text = text
        self.language = language
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.setLanguage(language.naturalLanguage)
        let words = tokenizer.tokens(for: text.startIndex..<text.endIndex)

        let separator = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let literal = text.trimmingCharacters(in: separator)
        isWord = !literal.isEmpty && words.count == 1 && !literal.contains(where: \.isWhitespace)
            && !text.last.map { ".!?。！？".contains($0) }.orFalse

        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        tagger.setLanguage(language.naturalLanguage, range: text.startIndex..<text.endIndex)
        let expressions = language.id == "en" ? EnglishExpressions.matches(in: text) : []
        var candidates = expressions.map { match in
            PassageTerm(id: text.distance(from: text.startIndex, to: match.0.lowerBound),
                        text: String(text[match.0]), range: match.0, partOfSpeech: "短语",
                        lemma: String(text[match.0]).lowercased(), preparedGloss: match.1, priority: 100)
        }

        for range in words where !expressions.contains(where: { $0.0.overlaps(range) }) {
            let term = String(text[range])
            guard term.rangeOfCharacter(from: .letters) != nil else { continue }
            let tag = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass).0
            let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? term
            let part = Self.part(tag)
            let priority = Self.priority(tag, length: term.count)
            candidates.append(PassageTerm(id: text.distance(from: text.startIndex, to: range.lowerBound),
                                          text: term, range: range, partOfSpeech: part, lemma: lemma,
                                          preparedGloss: nil, priority: priority))
        }
        terms = candidates.sorted { $0.id < $1.id }
    }

    private static func part(_ tag: NLTag?) -> String? {
        switch tag {
        case .noun: "名词"
        case .verb: "动词"
        case .adjective: "形容词"
        case .adverb: "副词"
        case .pronoun: "代词"
        case .preposition: "介词"
        case .conjunction: "连词"
        case .determiner: "限定词"
        case .particle: "小品词"
        case .interjection: "感叹词"
        case .classifier: "量词"
        case .number: "数词"
        default: nil
        }
    }

    private static func priority(_ tag: NLTag?, length: Int) -> Int {
        switch tag {
        case .verb, .adjective, .adverb: 15 + min(length, 14)
        case .noun: 10 + min(length, 14)
        case .preposition, .pronoun, .conjunction, .determiner, .particle: 0
        default: length >= 3 ? min(length, 10) : 0
        }
    }
}

private extension Optional where Wrapped == Bool {
    var orFalse: Bool { self ?? false }
}

enum EnglishExpressions {
    private static let entries: [(String, String)] = [
        (#"(?:was|were|is|are|be)\s+lost\s+on\s+(?:me|you|him|her|us|them)"#, "超出了某人的理解，对方没领会到其中的意思"),
        (#"take(?:s|n)?\s+for\s+granted|took\s+for\s+granted"#, "认为理所当然"),
        (#"took\s+(?:it|that)\s+for\s+granted|tak(?:e|es|ing)\s+(?:it|that)\s+for\s+granted"#, "认为这理所当然"),
        (#"make\s+sense\s+of"#, "弄懂、理解"),
        (#"end(?:s|ed)?\s+up"#, "到头来、最终"),
        (#"(?:come|came|comes)\s+across"#, "偶然遇到"),
        (#"(?:run|ran|runs)\s+out\s+of"#, "用完、耗尽"),
        (#"as\s+long\s+as"#, "只要"),
        (#"in\s+terms\s+of"#, "就……而言"),
        (#"at\s+the\s+expense\s+of"#, "以牺牲……为代价"),
        (#"get(?:s|ting)?\s+the\s+hang\s+of"#, "掌握……的窍门"),
        (#"odds\s+are"#, "很可能"),
        (#"by\s+and\s+large"#, "总体上、大体而言"),
        (#"on\s+the\s+other\s+hand"#, "另一方面")
    ]

    static func matches(in text: String) -> [(Range<String.Index>, String)] {
        var matches: [(Range<String.Index>, String)] = []
        for (pattern, gloss) in entries {
            let regex = try? NSRegularExpression(pattern: "\\b(?:\(pattern))\\b", options: .caseInsensitive)
            for match in regex?.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) ?? [] {
                guard let range = Range(match.range, in: text),
                      !matches.contains(where: { $0.0.overlaps(range) }) else { continue }
                matches.append((range, gloss))
            }
        }
        return matches
    }
}

struct WordPronunciation {
    let label: String
    let value: String

    static func transcription(_ text: String, language: SourceLanguage) -> WordPronunciation? {
        let word = text.trimmingCharacters(in: .punctuationCharacters)
        if language.id == "en" {
            if let ipa = EnglishPronunciation.britishIPA(word) {
                return WordPronunciation(label: "英式 IPA", value: "/\(ipa)/")
            }
            if let ipa = EnglishPronunciation.americanIPA(word) {
                return WordPronunciation(label: "美式 IPA", value: "/\(ipa)/")
            }
        }
        guard word.rangeOfCharacter(from: .letters) != nil,
              let latin = word.applyingTransform(language.isChinese ? .mandarinToLatin : .toLatin, reverse: false),
              latin != word else { return nil }
        return WordPronunciation(label: language.isChinese ? "拼音" : "转写", value: latin)
    }
}

@MainActor
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    func voice(for language: SourceLanguage, text: String = "") -> AVSpeechSynthesisVoice? {
        let code = if language.id == "en" {
            EnglishPronunciation.britishIPA(text.trimmingCharacters(in: .punctuationCharacters)) != nil ? "en-GB" : "en-US"
        } else { language.id }
        return AVSpeechSynthesisVoice(language: code)
            ?? AVSpeechSynthesisVoice.speechVoices().first {
                $0.language.split(separator: "-").first == language.id.split(separator: "-").first
            }
    }

    func speak(_ text: String, language: SourceLanguage) {
        guard let voice = voice(for: language, text: text) else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.83
        synthesizer.speak(utterance)
    }
}
