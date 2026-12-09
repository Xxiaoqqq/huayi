import SwiftUI
import Translation

struct LanguageDownloadView: View {
    let passage: Passage
    let onClose: () -> Void
    let onDownload: (Passage) -> Void
    let onConfigureOnline: (Passage) -> Void

    @StateObject private var model = CardModel()
    @State private var configuration: TranslationSession.Configuration?
    @State private var error: String?

    var body: some View {
        Group {
            if model.passage != nil {
                ScrollView {
                    TranslationCard(model: model, onClose: onClose, onDownload: onDownload,
                                    onConfigureOnline: onConfigureOnline)
                        .padding(20)
                }
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    Text("下载翻译语言").font(.system(size: 22, weight: .semibold))
                    Text("\(passage.language.name) → 简体中文").foregroundStyle(.secondary)
                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(.secondary)
                        Button("重试") { startDownload() }.buttonStyle(.borderedProminent)
                    } else {
                        ProgressView("正在准备语言包…").controlSize(.small)
                    }
                    Button("关闭", action: onClose)
                    Spacer(minLength: 0)
                }
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { if configuration == nil { startDownload() } }
        .translationTask(configuration) { session in
            do {
                try await session.prepareTranslation()
                try Task.checkCancellation()
                let result = try await session.translate(passage.text)
                try Task.checkCancellation()
                model.showPreparedTranslation(result.targetText, for: passage)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "请完成系统语言包下载后重试。"
            }
        }
        .onExitCommand(perform: onClose)
    }

    private func startDownload() {
        error = nil
        if configuration == nil {
            configuration = .init(source: passage.language.locale, target: SourceLanguage.chinese)
        } else {
            configuration?.invalidate()
        }
    }
}
