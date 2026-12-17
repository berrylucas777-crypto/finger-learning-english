import SwiftUI

/// 讲解用到的 Markdown 子集：## 标题、- 列表、**加粗**。逐行渲染，适合边生成边显示。
struct MarkdownView: View {
    let text: String

    private enum Block {
        case heading(String)
        case bullet(String, Int)
        case paragraph(String)
        case gap
    }

    private var blocks: [Block] {
        text.components(separatedBy: "\n").map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .gap }
            if trimmed.hasPrefix("#") {
                return .heading(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                let indent = line.prefix { $0 == " " }.count / 2
                return .bullet(String(trimmed.dropFirst(2)), indent)
            }
            return .paragraph(trimmed)
        }
    }

    private func inline(_ string: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: string, options: options)) ?? AttributedString(string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let title):
                    Text(inline(title))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                case .bullet(let content, let indent):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.tertiary)
                        Text(inline(content))
                    }
                    .padding(.leading, CGFloat(indent) * 14)
                case .paragraph(let content):
                    Text(inline(content))
                case .gap:
                    Color.clear.frame(height: 2)
                }
            }
        }
        .font(.system(size: 14))
        .lineSpacing(3)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
