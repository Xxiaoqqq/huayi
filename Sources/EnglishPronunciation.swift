import Foundation

enum EnglishPronunciation {
    static func britishIPA(_ word: String) -> String? { britfone[word.uppercased()] }
    static func americanIPA(_ word: String) -> String? { entries[word.lowercased()] }

    private static let britfone: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Britfone", withExtension: "csv"),
              let content = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for line in content.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",", maxSplits: 1)
            guard fields.count == 2 else { continue }
            let key = String(fields[0].prefix { $0 != "(" })
            let pronunciation = fields[1].filter { !$0.isWhitespace }
            if result[key] == nil && !pronunciation.isEmpty { result[key] = pronunciation }
        }
        return result
    }()

    private static let entries: [String: String] = [
        "affinity": "əˈfɪnəti", "alignment": "əˈlaɪnmənt", "ambiguity": "ˌæmbɪˈɡjuːəti",
        "ambiguous": "æmˈbɪɡjuəs", "annotation": "ˌænəˈteɪʃən", "architecture": "ˈɑɹkəˌtɛktʃɚ",
        "artifact": "ˈɑɹtəˌfækt", "assistant": "əˈsɪstənt", "assumption": "əˈsʌmpʃən",
        "asynchronous": "eɪˈsɪŋkɹənəs", "audience": "ˈɑdiəns", "available": "əˈveɪləbəl",
        "capability": "ˌkeɪpəˈbɪləti", "clarity": "ˈklɛɹəti", "collaborate": "kəˈlæbəˌɹeɪt",
        "concise": "kənˈsaɪs", "configure": "kənˈfɪɡjɚ", "context": "ˈkɑnˌtɛkst",
        "contextual": "kənˈtɛkstʃuəl", "conversion": "kənˈvɝʒən", "criteria": "kɹaɪˈtɪɹiə",
        "cursor": "ˈkɝsɚ", "demonstrate": "ˈdɛmənˌstɹeɪt", "deploy": "dɪˈplɔɪ",
        "dictionary": "ˈdɪkʃəˌnɛɹi", "discovery": "dɪˈskʌvəɹi", "draft": "dɹæft",
        "eloquent": "ˈɛləkwənt", "empathy": "ˈɛmpəθi", "ephemeral": "ɪˈfɛmɚəl",
        "equivalent": "ɪˈkwɪvələnt", "evaluation": "ɪˌvæljuˈeɪʃən", "fallback": "ˈfɔlˌbæk",
        "familiar": "fəˈmɪljɚ", "feature": "ˈfitʃɚ", "flow": "floʊ", "framework": "ˈfɹeɪmˌwɝk",
        "friction": "ˈfɹɪkʃən", "gesture": "ˈdʒɛstʃɚ", "glossary": "ˈɡlɑsəɹi",
        "hello": "həˈloʊ", "hypothesis": "haɪˈpɑθəsɪs", "implement": "ˈɪmpləˌmɛnt",
        "inference": "ˈɪnfɚəns", "initiative": "ɪˈnɪʃətɪv", "insight": "ˈɪnˌsaɪt",
        "integrate": "ˈɪntəˌɡɹeɪt", "interface": "ˈɪntɚˌfeɪs", "iterate": "ˈɪtəˌɹeɪt",
        "joke": "dʒoʊk", "latency": "ˈleɪtənsi", "layer": "ˈleɪɚ", "leverage": "ˈlɛvɚɪdʒ",
        "linguistic": "lɪŋˈɡwɪstɪk", "lookup": "ˈlʊkˌʌp", "meaning": "ˈminɪŋ",
        "method": "ˈmɛθəd", "model": "ˈmɑdəl", "navigate": "ˈnævəˌɡeɪt", "nuance": "ˈnuˌɑns",
        "onboarding": "ˈɑnˌbɔɹdɪŋ", "ordinary": "ˈɔɹdəˌnɛɹi", "paradigm": "ˈpɛɹəˌdaɪm",
        "passage": "ˈpæsɪdʒ", "phonetic": "fəˈnɛtɪk", "platform": "ˈplætˌfɔɹm",
        "preview": "ˈpɹiˌvju", "priority": "pɹaɪˈɔɹəti", "product": "ˈpɹɑdəkt",
        "prompt": "pɹɑmpt", "pronunciation": "pɹəˌnʌnsiˈeɪʃən", "prototype": "ˈpɹoʊtəˌtaɪp",
        "receive": "ɹɪˈsiv", "refine": "ɹɪˈfaɪn", "reliable": "ɹɪˈlaɪəbəl",
        "resilient": "ɹɪˈzɪljənt", "retention": "ɹɪˈtɛnʃən", "review": "ɹɪˈvju",
        "scope": "skoʊp", "select": "səˈlɛkt", "selection": "səˈlɛkʃən",
        "sentence": "ˈsɛntəns", "serendipity": "ˌsɛɹənˈdɪpəti", "session": "ˈsɛʃən",
        "solution": "səˈluʃən", "sophisticated": "səˈfɪstəˌkeɪtɪd", "source": "sɔɹs",
        "subtle": "ˈsʌtəl", "synchronize": "ˈsɪŋkɹəˌnaɪz", "syntax": "ˈsɪnˌtæks",
        "target": "ˈtɑɹɡət", "thought": "θɔt", "translate": "tɹænzˈleɪt",
        "translation": "tɹænzˈleɪʃən", "ubiquitous": "juˈbɪkwətəs", "understand": "ˌʌndɚˈstænd",
        "validate": "ˈvæləˌdeɪt", "version": "ˈvɝʒən", "vocabulary": "voʊˈkæbjəˌlɛɹi",
        "window": "ˈwɪndoʊ", "word": "wɝd", "workflow": "ˈwɝkˌfloʊ", "world": "wɝld"
    ]
}
