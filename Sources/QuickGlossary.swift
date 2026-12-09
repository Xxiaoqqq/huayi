import Foundation

enum QuickGlossary {
    static func explanation(for text: String) -> String? {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()

        return switch term {
        case "github", "github.com": "代码托管和协作平台，用于管理代码版本、评审修改和共同开发。"
        case "git": "分布式版本控制工具，用来记录文件改动和合并不同版本。"
        case "pull request", "pull requests": "合并请求。提交代码修改，请项目成员查看、讨论和合并。"
        case "repository", "repositories": "代码仓库，存放项目文件和它们的版本历史。"
        case "chatgpt": "OpenAI 的 AI 对话助手。"
        case "codex micro": "用于查看和切换 Codex 对话、触发快捷操作的小型实体键盘。"
        default: nil
        }
    }
}
