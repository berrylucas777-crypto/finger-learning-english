import AppKit
import ApplicationServices
import SwiftUI

// MARK: - 收藏本

struct FavoritesView: View {
    @ObservedObject var store = Store.shared
    @State private var query = ""
    @State private var expanded: Set<UUID> = []

    private var shown: [Entry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? store.entries
            : store.entries.filter { $0.text.lowercased().contains(q) || $0.note.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("搜索", text: $query).textFieldStyle(.roundedBorder)
                Text("\(store.entries.count) 条").foregroundStyle(.secondary)
                Button("导出…") { export() }.disabled(store.entries.isEmpty)
            }
            .padding(10)
            Divider()
            if store.entries.isEmpty {
                Spacer()
                Text("收藏本还是空的\n选中英文按 ⌥D，在讲解面板右上角点星标")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Spacer()
            } else {
                List(shown) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Text(entry.text)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(expanded.contains(entry.id) ? nil : 2)
                                .textSelection(.enabled)
                            Spacer()
                            Text(entry.added.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption).foregroundStyle(.tertiary)
                            Button { Speaker.say(entry.text) } label: { Image(systemName: "speaker.wave.2") }
                            Button { store.remove(entry.id) } label: { Image(systemName: "trash") }
                                .help("移除")
                        }
                        .buttonStyle(.borderless)
                        if expanded.contains(entry.id) {
                            MarkdownView(text: entry.note)
                        } else {
                            Text(entry.note.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if expanded.contains(entry.id) { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 380)
    }

    /// 导出成一份 Markdown 笔记
    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "指尖英语收藏.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = store.entries.map { "# \($0.text)\n\n\($0.note)" }.joined(separator: "\n\n---\n\n")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - 设置与权限

final class SetupState: ObservableObject {
    @Published var accessibility = AXIsProcessTrusted()
    @Published var screen = CGPreflightScreenCaptureAccess()
    @Published var claude = Engine.shared.isReady
    private var timer: Timer?

    func startWatching() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.accessibility = AXIsProcessTrusted()
            self?.screen = CGPreflightScreenCaptureAccess()
            self?.claude = Engine.shared.isReady
        }
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }
}

struct SetupView: View {
    @ObservedObject var state: SetupState
    let relaunch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("指尖英语").font(.system(size: 22, weight: .bold))
                Text("读英文时遇到看不懂的地方，选中它按 ⌥D，Claude 当场讲给你听。")
                    .foregroundStyle(.secondary)
            }

            row(ok: state.claude, title: "Claude Code",
                detail: state.claude ? "已找到，讲解由你本机登录的 Claude Code 提供。"
                    : "在终端运行 npm install -g @anthropic-ai/claude-code，再运行 claude 登录，然后重启指尖英语。",
                action: nil)
            row(ok: state.accessibility, title: "辅助功能",
                detail: "用来读取你选中的文字（⌥D）。",
                action: state.accessibility ? nil : ("去开启", {
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    AXIsProcessTrustedWithOptions(options)
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                }))
            row(ok: state.screen, optional: true, title: "录屏与系统录音（可选）",
                detail: "只有框选屏幕（⌥S）用到它，适合图片、视频字幕、PDF 扫描件。日常选中文字讲解用辅助功能就够了。开启后点「重启指尖英语」生效。",
                action: state.screen ? nil : ("去开启", {
                    CGRequestScreenCaptureAccess()
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                }))

            dragTile

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                shortcut("⌥D", "讲解选中的英文")
                shortcut("⌥S", "框选屏幕上的任意英文")
                shortcut("⌥⇧D", "打开收藏本")
                shortcut("Esc", "关闭讲解面板")
            }
            HStack {
                Spacer()
                Button("重启指尖英语", action: relaunch)
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    /// 系统设置的权限列表里搜不到应用时，把这个图标直接拖进去
    private var dragTile: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                .resizable().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("系统设置的列表里找不到指尖英语？").font(.system(size: 13, weight: .semibold))
                Text("按住左边的图标，直接拖进系统设置的权限列表，再打开它的开关。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4])))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
    }

    private func row(ok: Bool, optional: Bool = false, title: String, detail: String,
                     action: (String, () -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : (optional ? "circle" : "exclamationmark.circle.fill"))
                .foregroundStyle(ok ? Color.green : (optional ? Color.secondary : Color.orange))
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let action { Button(action.0, action: action.1) }
        }
    }

    private func shortcut(_ keys: String, _ meaning: String) -> some View {
        HStack(spacing: 10) {
            Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 44, alignment: .leading)
            Text(meaning).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
