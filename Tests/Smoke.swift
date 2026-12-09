import AppKit
import Foundation

@main
struct Smoke {
    @MainActor static func main() async throws {
        let model = CardModel()
        model.lookUp(" GitHub. ", preferOnline: true)
        precondition(model.translation?.contains("代码托管和协作平台") == true)
        precondition(model.hasChineseTranslation)
        precondition(!model.isTranslatingOnline && !model.needsLanguageDownload)
        precondition(QuickGlossary.explanation(for: "pull   request")?.contains("合并请求") == true)
        precondition(QuickGlossary.explanation(for: "Send this to GitHub.") == nil)
        precondition(SystemDictionary.chineseGloss(fromDefinition: "noun 啟發 qǐfā ▸ example 句子") == "启发")
        precondition(SystemDictionary.chineseGloss(fromDefinition: "noun an educational method") == nil)

        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let lookup = CodexLookup(executable: fixture, requestTimeout: .seconds(2))
        let result = try await lookup.explain("sample-valid")
        precondition(result.sources.map(\.url.absoluteString) == ["https://example.org/verified"])
        let brief = try await lookup.explain("sample-brief", mode: .brief)
        precondition(brief.sources.isEmpty && brief.translation == "译文")

        let now = ContinuousClock.now
        var cache = CodexLookupCache()
        cache.store(result, for: "GitHub", now: now)
        precondition(cache.value(for: "GitHub", mode: .brief, now: now) == nil)
        precondition(cache.value(for: "GitHub", now: now + .seconds(299))?.translation == result.translation)
        precondition(cache.value(for: "GitHub", now: now + .seconds(300)) == nil)
        for index in 1...24 {
            cache.store(result, for: "term-\(index)", now: now + .milliseconds(index))
        }
        precondition(cache.value(for: "GitHub", now: now + .seconds(1)) == nil)
        precondition(cache.value(for: "term-24", now: now + .seconds(1)) != nil)

        do {
            _ = try await lookup.explain("sample-no-search")
            preconditionFailure("A link without a search event was accepted")
        } catch CodexLookupError.noVerifiedSources {}

        do {
            _ = try await lookup.explain("sample-rate-limit")
            preconditionFailure("A rate limit was accepted as a successful response")
        } catch CodexLookupError.rateLimited {}

        do {
            let shortLookup = CodexLookup(executable: fixture, requestTimeout: .milliseconds(250))
            _ = try await shortLookup.explain("sample-delayed")
            preconditionFailure("A delayed lookup did not time out")
        } catch CodexLookupError.timedOut {}

        let cancelled = Task { try await lookup.explain("sample-delayed") }
        try await Task.sleep(for: .milliseconds(300))
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("A cancelled lookup returned a result")
        } catch is CancellationError {}

        print("Passed: local glossary, separate brief and verified lookups, cache, source checks, rate limit, timeout and cancellation.")
    }
}
