import Foundation

struct MyMemoryTranslator {
    static let quickLookupKey = "myMemoryQuickLookup"
    static let privacyURL = URL(string: "https://mymemory.translated.net/terms-and-conditions")!
    private static let byteLimit = 500

    private struct Reply: Decodable {
        struct Result: Decodable { let translatedText: String }
        let responseStatus: Int
        let responseData: Result?
    }

    enum Problem: LocalizedError {
        case unavailable, limit, language

        var errorDescription: String? {
            switch self {
            case .unavailable: "MyMemory 暂时没有返回译文，请重试。"
            case .limit: "免登录翻译已达当日额度，请稍后再试。"
            case .language: "MyMemory 暂不支持这个语言组合。可以在上方切换源语言。"
            }
        }
    }

    func translate(_ text: String, language: SourceLanguage, session: URLSession = OnlineTranslator.network) async throws -> String {
        var translations: [String] = []
        for chunk in Self.chunks(text) {
            try Task.checkCancellation()
            var endpoint = URLComponents(string: "https://api.mymemory.translated.net/get")!
            endpoint.queryItems = [
                .init(name: "q", value: chunk),
                .init(name: "langpair", value: "\(language.id)|zh-CN")
            ]
            endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = endpoint.url else { throw Problem.unavailable }
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw Problem.unavailable }
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            if response.statusCode == 429 || reply?.responseStatus == 429 { throw Problem.limit }
            if response.statusCode == 400 || reply?.responseStatus == 400 { throw Problem.language }
            guard response.statusCode == 200, reply?.responseStatus == 200,
                  let value = reply?.responseData?.translatedText.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { throw Problem.unavailable }
            translations.append(value)
        }
        guard !translations.isEmpty else { throw Problem.unavailable }
        return translations.joined(separator: "\n")
    }

    static func chunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var remaining: Substring = text[...]
        while remaining.utf8.count > byteLimit {
            var end = remaining.startIndex
            var boundary: String.Index?
            var byteCount = 0
            while end < remaining.endIndex {
                let next = remaining.index(after: end)
                byteCount += remaining[end..<next].utf8.count
                guard byteCount <= byteLimit else { break }
                end = next
                if byteCount >= byteLimit / 2,
                   remaining[remaining.index(before: end)].isWhitespace ||
                   "。！？.!?；;，,".contains(remaining[remaining.index(before: end)]) {
                    boundary = end
                }
            }
            // A single extended grapheme can exceed the API limit.
            if end == remaining.startIndex {
                return []
            }
            let split = boundary ?? end
            chunks.append(remaining[..<split].trimmingCharacters(in: .whitespacesAndNewlines))
            remaining = remaining[split...]
        }
        chunks.append(remaining.trimmingCharacters(in: .whitespacesAndNewlines))
        return chunks.filter { !$0.isEmpty }
    }
}
