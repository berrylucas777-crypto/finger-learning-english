import AVFoundation
import AppKit
import SwiftUI

enum Speaker {
    private static let synthesizer = AVSpeechSynthesizer()

    static func say(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synthesizer.speak(utterance)
    }
}

/// 一次讲解：选段 + 首次讲解 + 若干轮追问
final class Lesson: ObservableObject {
    struct Turn: Identifiable {
        let id = UUID()
        var question: String?
        var answer = ""
    }

    @Published var source = ""
    @Published var notice: String?
    @Published var dictionary: String?
    @Published var turns: [Turn] = []
    @Published var streaming = false
    @Published var error: String?

    /// 收藏时保存的完整笔记
    var note: String {
        turns.map { turn in
            (turn.question.map { "**问：\($0)**\n\n" } ?? "") + turn.answer
        }.joined(separator: "\n\n")
    }

    func start(source: String, fromScreen: Bool, notice: String?) {
        self.source = source
        self.notice = notice
        dictionary = Dict.isSingleWord(source) ? Dict.brief(source) : nil
        turns = []
        ask(Prompt.user(source, fromScreen: fromScreen), question: nil, fresh: true)
    }

    func followUp(_ question: String) {
        guard !streaming else { return }
        ask(question, question: question, fresh: false)
    }

    private func ask(_ message: String, question: String?, fresh: Bool) {
        let turn = Turn(question: question)
        let source = self.source
        turns.append(turn)
        error = nil
        streaming = true
        Engine.shared.ask(message, fresh: fresh, onDelta: { [weak self] delta in
            guard let self, self.source == source,
                  let index = self.turns.firstIndex(where: { $0.id == turn.id }) else { return }
            self.turns[index].answer += delta
        }, onDone: { [weak self] result in
            guard let self, self.source == source, self.turns.contains(where: { $0.id == turn.id })
            else { return }
            self.streaming = false
            if case .failure(let failure) = result { self.error = failure.message }
            if Store.shared.contains(source) { Store.shared.updateNote(text: source, note: self.note) }
        })
    }
}

struct LessonView: View {
    @ObservedObject var lesson: Lesson
    @ObservedObject var store = Store.shared
    @State private var question = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let notice = lesson.notice {
                            Text(notice).font(.caption).foregroundStyle(.orange)
                        }
                        if let dictionary = lesson.dictionary {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("词典").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                Text(dictionary).font(.system(size: 13)).textSelection(.enabled)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        }
                        ForEach(lesson.turns) { turn in
                            if let asked = turn.question {
                                Text(asked)
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .id(turn.id)
                            }
                            if turn.answer.isEmpty, lesson.streaming, turn.id == lesson.turns.last?.id {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Claude 正在讲解…").font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                            } else {
                                MarkdownView(text: turn.answer)
                            }
                        }
                        if let error = lesson.error {
                            MarkdownView(text: error).foregroundStyle(.red)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: lesson.turns.count) { _ in
                    if let last = lesson.turns.last, last.question != nil {
                        withAnimation { proxy.scrollTo(last.id, anchor: .top) }
                    }
                }
            }
            Divider()
            TextField("追问，比如：这里为什么用过去完成时？", text: $question)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .disabled(lesson.streaming)
                .onSubmit {
                    let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !asked.isEmpty else { return }
                    question = ""
                    lesson.followUp(asked)
                }
        }
        .frame(minWidth: 360, minHeight: 300)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(lesson.source)
                .font(.system(size: lesson.source.count < 40 ? 18 : 13, weight: .semibold))
                .lineLimit(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { Speaker.say(lesson.source) } label: { Image(systemName: "speaker.wave.2") }
                .help("朗读")
            Button { store.toggle(text: lesson.source, note: lesson.note) } label: {
                Image(systemName: store.contains(lesson.source) ? "star.fill" : "star")
                    .foregroundStyle(store.contains(lesson.source) ? Color.orange : Color.primary)
            }
            .help(store.contains(lesson.source) ? "取消收藏" : "收藏")
        }
        .buttonStyle(.borderless)
        .padding(14)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() } // Esc 关闭
    var onEscape: (() -> Void)?
}

final class LessonPanel {
    let lesson = Lesson()
    private let panel: NSPanel

    init() {
        panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 440, height: 540),
                         styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.title = "指尖英语"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: LessonView(lesson: lesson))
        (panel as? KeyPanel)?.onEscape = { [weak self] in self?.hide() }
    }

    /// 首次出现在鼠标旁边；已经开着就留在用户摆好的位置
    func show(source: String, fromScreen: Bool, notice: String? = nil) {
        lesson.start(source: source, fromScreen: fromScreen, notice: notice)
        present()
    }

    /// 点面板以外的任何地方就自动收起，看完不用再手动关
    private var clickMonitor: Any?

    func hide() {
        panel.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func present() {
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
                [weak self] _ in
                guard let self, !self.panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.hide()
            }
        }
        if !panel.isVisible {
            let mouse = NSEvent.mouseLocation
            let visible = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?
                .visibleFrame ?? .zero
            let size = panel.frame.size
            let x = min(max(mouse.x + 24, visible.minX + 8), visible.maxX - size.width - 8)
            let y = min(max(mouse.y - size.height / 2, visible.minY + 8), visible.maxY - size.height - 8)
            panel.setFrameOrigin(CGPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
    }

    /// 调试用：把面板当前内容渲染成 PNG
    func snapshot(to url: URL) {
        guard let view = panel.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }

    func showMessage(title: String, body: String) {
        lesson.source = title
        lesson.notice = nil
        lesson.dictionary = nil
        lesson.turns = [Lesson.Turn(question: nil, answer: body)]
        lesson.streaming = false
        lesson.error = nil
        present()
    }
}
