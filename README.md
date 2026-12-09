# 划译 · 肉桂卷

**划译是一个 macOS 划词工具。** 在支持文本选区的 App 中选中文字，点浮出的「翻译」，卡片会分成「本机译文」「补充释义」「来源查证」三块。GitHub、Git、Pull Request 等内置术语会直接显示中文，单词也可以查询已经启用的 macOS 词典。本机没给出合适的中文时，可以点「补中文释义」。需要网页出处时再点「查证来源」。

## 怎么用

1. 打开划译，给它 macOS「隐私与安全性 → 辅助功能」权限。这个权限用来读取你在其他 App 中选中的文字。
2. 在网页或只读文稿里选词或选句。点「翻译」看译文。小按钮、普通译文、查证进度和结果都能抓住左上角写着「拖动」的区域移动。展开卡片时，顶栏空白处也能拖。
3. 选区旁的窗口会保留。点别处或切换 App 时，已有卡片和正在进行的查证都继续显示。划出新的有效选区会换成新的翻译入口并取消上一条查证，点窗口上的「×」可收起。
4. 「补中文释义」调用已经用 ChatGPT 登录的本机 Codex，返回译文和一句解释。「查证来源」会进一步实时搜索并附上可点击的网页出处。查证期间，已显示的短释义保留在卡片上。

## 运行机制

```mermaid
flowchart TD
    A[在其他 App 里划选文字] --> B[通过 macOS 辅助功能读取选区]
    B --> C[显示可拖动的翻译窗口]
    C --> D[点击翻译]
    D --> E{命中内置术语表？}
    E -->|是| F[立即显示中文释义]
    E -->|否| G[查询 macOS 词典或使用系统翻译]
    G --> H[需要时点补中文释义]
    H --> I[本机 Codex CLI 生成简短释义]
    I --> J[需要时点查证来源]
    F --> J
    J --> K[本机 Codex CLI 调用实时 Web Search]
    K --> L[校验搜索事件并呈现 HTTPS 来源]
```

- **读选区和处理窗口**由 `Selection.swift`、`App.swift` 与 `Overlay.swift` 负责。划译监听拖选与双击，读取只读文本选区。输入框和编辑器里的选择会跳过。拖动后，窗口在等待和返回结果时沿用用户放置的位置。
- **即时释义**由 `QuickGlossary.swift` 和 `SystemDictionary.swift` 提供。术语表按完整选区匹配，忽略大小写和首尾标点。常见专名保留原文，例如 GitHub 会显示「代码托管和协作平台」。普通英文单词用 Apple Dictionary Services 查询用户已经启用的系统词典，并从返回的词条里取简短中文释义。词典缺词或缺少中文时，再调用已装语言包的系统翻译。 [GitHub 官方说明](https://docs.github.com/en/get-started/start-your-journey/what-is-github) · [Apple Dictionary Services](https://developer.apple.com/documentation/coreservices/dictionary_services)
- **短释义和来源查证**由 `CodexLookup.swift` 负责。它通过标准输入把这次选区交给 `codex exec`。短释义关闭 Web Search，要求返回简短的中文说明。来源查证开启实时搜索，并同时校验查询事件和 HTTPS 来源。Codex CLI 管理自己的 ChatGPT 登录，划译通过登录状态确认账号，并清除子进程的 API Key 和地址覆盖变量。 [Codex 非交互模式](https://learn.chatgpt.com/docs/non-interactive-mode) · [Codex 登录](https://learn.chatgpt.com/docs/auth)
- **取消、限额和缓存**由 `TranslationCard.swift` 与 `CodexLookup.swift` 协作处理。卡片会显示已用时，Codex 请求最多等待 120 秒，且可以单独取消。成功结果只留在当前进程的内存中，同一选区的同一种操作在五分钟内可以复用，最多缓存 24 条。点「重新查证」会发起新的实时查询。原有「免登录翻译」使用 MyMemory 的独立用量。

设置里「使用 ChatGPT 订阅额度」是另一条翻译入口，需要单独授权。手动填入 API Key 后，只有点「用 API 余额翻译」才使用 API 账户计费。上面的两项 Codex 功能都用本机 CLI 的 ChatGPT 登录，实测核对了登录方式和搜索事件，尚未核对单次请求实际扣减的额度。 [Codex 认证](https://learn.chatgpt.com/docs/auth) · [用 ChatGPT 登录其他应用](https://developers.openai.com/siwc/token-sharing-open-source)

## 构建和验证

需要 macOS 26 或更新版本，以及对应的 Xcode Command Line Tools。普通翻译还需要在系统里安装所用语言的语言包。联网释义支持 ChatGPT 桌面版内置的 Codex CLI，以及安装在 `/opt/homebrew/bin` 或 `/usr/local/bin` 的 Codex CLI。

```bash
bash build.sh
bash Tests/smoke.sh
```

构建产物位于 `Build/划译.app`。本地签名的新版替换旧版后，macOS 可能要求重新授权辅助功能。

同一台 Mac 上，`heuristic` 的系统词典首查约 121 毫秒，随后 `serendipity` 与 `repository` 的词典查询各约 2 毫秒。`GitHub` 使用内置术语表。来源查证覆盖了 `Codex Micro`、一条 CSS 容器查询句子及 `SwiftUI TimelineView`，三次冷查询约为 58 至 70 秒。另测两个术语的短释义约为 51 秒与 68 秒，两条远程路径的等待时间有重叠，本机命中和近期结果复用能稳定省掉这段等待。

冒烟测试覆盖内置术语、短释义和查证的分别调用、缓存命中与过期、容量限制、来源校验、限额错误、取消和超时。测试使用本地模拟 Codex，真实联网检查单独运行。

发音词典使用 Britfone，随附其 [MIT 许可证](Resources/Britfone-LICENSE.txt)。
