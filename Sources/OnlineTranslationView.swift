import SwiftUI

struct OnlineTranslationView: View {
    let pending: Passage?
    let onClose: () -> Void
    let onDownload: (Passage) -> Void
    let onConfigureOnline: (Passage) -> Void

    @StateObject private var model = CardModel()
    @ObservedObject private var plan = ChatGPTPlan.shared
    @State private var key = ""
    @State private var saved = false
    @State private var message: String?
    @State private var welcome = false
    @State private var chatGPTOptions = false
    @State private var accountTask: Task<Void, Never>?
    @AppStorage(MyMemoryTranslator.quickLookupKey) private var quickLookup = false

    private var normalizedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            settingsScroll
            if model.passage == nil {
                Divider()
                HStack {
                    Spacer()
                    Button("关闭", action: onClose)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { saved = OnlineKeyStore.load() != nil }
        .onDisappear {
            model.reset()
            if plan.isConnecting {
                accountTask?.cancel()
                plan.cancelSignIn()
            }
        }
        .onExitCommand(perform: onClose)
        .alert("已连接 ChatGPT 订阅", isPresented: $welcome) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("联网翻译会使用已授权的 ChatGPT 额度。你可以在 ChatGPT 的用量设置里调整划译的权限和限额。")
        }
    }

    private var settingsScroll: some View {
        ScrollView {
            if model.passage != nil {
                TranslationCard(model: model, onClose: onClose, onDownload: onDownload,
                                onConfigureOnline: onConfigureOnline)
                    .padding(20)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Text("联网释义").font(.system(size: 22, weight: .semibold))
                    Text("用本机已登录的 Codex 查证，返回中文释义和网页来源。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Button(action: explainWithCodex) {
                        Label(pending == nil ? "试查示例" : "查证当前选区", systemImage: "globe")
                    }
                    .buttonStyle(.borderedProminent)
                    Divider()
                    Toggle("划词后一键联网翻译", isOn: $quickLookup)
                    Text("点击选区旁的「联网翻译」时，文字会发送给 MyMemory。免登录，有每日额度，服务商会留存文字。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Link("MyMemory 隐私政策", destination: MyMemoryTranslator.privacyURL)
                        .font(.system(size: 12))
                    if let pending, !pending.language.isChinese {
                        Button("免登录翻译") { model.lookUpUsingMyMemory(pending) }
                            .buttonStyle(.borderedProminent)
                    }
                    Divider()
                    DisclosureGroup("使用 ChatGPT 订阅额度", isExpanded: $chatGPTOptions) {
                        chatGPTSection.padding(.top, 8)
                    }
                    Divider()
                    apiKeySection
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
        }
    }

    private func explainWithCodex() {
        let passage = pending ?? Passage(text: DemoPassages.codex, language: SourceLanguage(id: "en"))
        model.lookUp(passage.text, as: passage.language)
        model.lookUpWithCodex()
    }

    private var chatGPTSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("点击「用 ChatGPT 额度翻译」后，选区才会发送给 OpenAI。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if plan.isConnecting {
                ProgressView("正在连接 ChatGPT…").controlSize(.small)
                Button("取消登录") {
                    accountTask?.cancel()
                    plan.cancelSignIn()
                }
            } else if plan.isDisconnecting {
                ProgressView("正在断开连接…").controlSize(.small)
            } else if plan.isConnected {
                Label("已连接 ChatGPT", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if let email = plan.email {
                    Text(email).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let pending {
                    Button("用 ChatGPT 额度翻译") { model.lookUpOnline(pending) }
                        .buttonStyle(.borderedProminent)
                }
                HStack {
                    Link("管理用量", destination: ChatGPTPlan.usageURL)
                    Button("重新连接", action: connect)
                    Button("断开连接", action: disconnect)
                }
            } else {
                Button("Continue with ChatGPT", action: connect)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message {
                Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            DisclosureGroup("使用 OpenAI API Key") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("这一方式使用 API 账户余额。密钥保存在 Mac 钥匙串。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    SecureField("OpenAI API Key", text: $key).textFieldStyle(.roundedBorder)
                    Link("获取 API Key", destination: URL(string: "https://platform.openai.com/api-keys")!)
                    HStack {
                        Button("保存密钥", action: saveKey).disabled(normalizedKey.isEmpty)
                        if saved {
                            if let pending {
                                Button("用 API 余额翻译") {
                                    if let key = OnlineKeyStore.load() { model.lookUpOnline(pending, key: key) }
                                }
                            } else {
                                Button("移除本机密钥", action: removeKey)
                            }
                        }
                    }
                }
                .padding(.top, 8)
                .disabled(plan.isConnecting || plan.isDisconnecting)
            }
        }
    }

    private func connect() {
        message = nil
        accountTask = Task {
            do {
                welcome = try await plan.signIn()
            } catch is CancellationError {
                return
            } catch {
                message = (error as? ChatGPTPlanError)?.errorDescription ?? "未能保存 ChatGPT 连接，请检查 Mac 钥匙串。"
            }
        }
    }

    private func disconnect() {
        message = nil
        accountTask = Task {
            do {
                let revoked = try await plan.disconnect()
                message = revoked ? "已断开连接。" : "本机已退出。请在 ChatGPT 用量设置确认远程连接是否已撤销。"
            } catch {
                message = "无法更新本机钥匙串，请在 ChatGPT 用量设置撤销划译的连接。"
            }
        }
    }

    private func saveKey() {
        let value = normalizedKey
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            message = "请填写完整的 API Key。"
            return
        }
        do {
            try OnlineKeyStore.save(value)
            key = ""
            saved = true
            message = "已保存 API Key。"
        } catch {
            message = "无法保存到 Mac 钥匙串，请检查登录钥匙串是否可用。"
        }
    }

    private func removeKey() {
        do {
            try OnlineKeyStore.remove()
            saved = false
            message = "已移除本机保存的密钥。"
        } catch {
            message = "无法修改 Mac 钥匙串，请稍后重试。"
        }
    }
}
