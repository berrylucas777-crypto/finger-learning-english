// 指尖英语 Finger Learning English
// 菜单栏应用：选中或框选任何英文，Claude 当场讲解单词、短语和句式。

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = AppDelegate()
    static let maxLength = 4000

    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem!
    private let lessonPanel = LessonPanel()
    private let selector = RegionSelector()
    private let setupState = SetupState()
    private var favoritesWindow: NSWindow?
    private var setupWindow: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "character.book.closed.fill",
                                           accessibilityDescription: "指尖英语")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "讲解选中的英文    ⌥D", action: #selector(explainSelection), keyEquivalent: "")
        menu.addItem(withTitle: "框选屏幕讲解    ⌥S", action: #selector(explainRegion), keyEquivalent: "")
        menu.addItem(withTitle: "收藏本    ⌥⇧D", action: #selector(showFavorites), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置与权限…", action: #selector(showSetup), keyEquivalent: "")
        loginItem = menu.addItem(withTitle: "开机自动启动", action: #selector(toggleLogin), keyEquivalent: "")
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        installHotKeys()
        Engine.shared.start()

        // 辅助功能是唯一必需的权限，缺它时启动就把引导窗口摆出来
        if !AXIsProcessTrusted() { showSetup() }
    }

    func applicationWillTerminate(_ note: Notification) {
        Engine.shared.shutdown()
    }

    /// URL 入口，方便从 Raycast、Alfred、脚本里调用：
    /// fingerenglish://explain?text=...  讲解一段英文
    /// fingerenglish://ask?text=...      对当前讲解追问
    /// fingerenglish://snapshot          把面板渲染到应用数据目录的 snapshot.png（调试用）
    /// fingerenglish://selection         等同按 ⌥D，讲解前台应用的选中文字
    /// fingerenglish://status            把权限和 Claude Code 状态写到 status.json（调试用）
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "fingerenglish" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let text = items?.first(where: { $0.name == "text" })?.value
            switch url.host {
            case "explain": if let text { explain(text, fromScreen: false) }
            case "ask": if let text { lessonPanel.lesson.followUp(text) }
            case "snapshot": lessonPanel.snapshot(to: Paths.support.appendingPathComponent("snapshot.png"))
            case "selection": explainSelection()
            case "probe":
                // 调试：只读取选中文字，不进入讲解，结果写到 probe.txt
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000) // 留时间切回要测的应用
                    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                    let text = await Selection.current()
                    try? "front=\(front)\ntrusted=\(AXIsProcessTrusted())\nselection=\(text ?? "nil")\n"
                        .write(to: Paths.support.appendingPathComponent("probe.txt"), atomically: true, encoding: .utf8)
                }
            case "status":
                let status: [String: Bool] = ["accessibility": AXIsProcessTrusted(),
                                              "screenRecording": CGPreflightScreenCaptureAccess(),
                                              "claudeCode": Engine.shared.isReady]
                try? JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys])
                    .write(to: Paths.support.appendingPathComponent("status.json"))
            default: break
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        if service.status == .enabled { try? service.unregister() } else { try? service.register() }
    }

    // MARK: 快捷键

    private func installHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            DispatchQueue.main.async {
                switch id {
                case 1: AppDelegate.shared.explainSelection()
                case 2: AppDelegate.shared.explainRegion()
                default: AppDelegate.shared.showFavorites()
                }
            }
            return noErr
        }, 1, &spec, nil, nil)

        let signature: OSType = 0x4645_4E47 // 'FENG'
        let keys: [(UInt32, Int, Int)] = [
            (1, kVK_ANSI_D, optionKey),
            (2, kVK_ANSI_S, optionKey),
            (3, kVK_ANSI_D, optionKey | shiftKey),
        ]
        for (id, key, modifiers) in keys {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: signature, id: id),
                                GetApplicationEventTarget(), 0, &ref)
        }
    }

    // MARK: 取词与讲解

    /// ⌥D：有选中的文字就讲解它，否则进入框选
    @objc func explainSelection() {
        guard !selector.isActive else { return }
        Task { @MainActor in
            if let text = await Selection.current() {
                explain(text, fromScreen: false)
            } else if !AXIsProcessTrusted() {
                showSetup()
            } else if CGPreflightScreenCaptureAccess() {
                explainRegion()
            } else {
                lessonPanel.showMessage(title: "先选中一段英文",
                                        body: "用鼠标选中要讲解的单词、短语或句子，再按 ⌥D。")
            }
        }
    }

    /// ⌥S：在屏幕上拖一个框，识别里面的英文；单击则取鼠标下的单词
    @objc func explainRegion() {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            showSetup()
            return
        }
        selector.begin { [weak self] rect in
            guard let self, let rect else { return }
            Task { @MainActor in
                do {
                    let isClick = rect.width < 6 && rect.height < 6
                    let text = isClick
                        ? try await ScreenReader.word(at: CGPoint(x: rect.midX, y: rect.midY))
                        : try await ScreenReader.text(in: rect)
                    if let text {
                        self.explain(text, fromScreen: true)
                    } else {
                        self.lessonPanel.showMessage(title: "这里没有识别到英文",
                                                     body: "把要讲解的英文完整框进去再试一次。")
                    }
                } catch {
                    let message = (error as? EngineError)?.message ?? error.localizedDescription
                    self.lessonPanel.showMessage(title: "屏幕识别失败", body: message)
                }
            }
        }
    }

    private func explain(_ raw: String, fromScreen: Bool) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var notice: String?
        if text.count > AppDelegate.maxLength {
            text = String(text.prefix(AppDelegate.maxLength))
            notice = "选段较长，这次讲解前 \(AppDelegate.maxLength) 个字符。"
        }
        lessonPanel.show(source: text, fromScreen: fromScreen, notice: notice)
    }

    // MARK: 窗口

    private func makeWindow<Content: View>(title: String, content: Content) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 600),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
        return window
    }

    @objc func showFavorites() {
        if favoritesWindow == nil {
            favoritesWindow = makeWindow(title: "收藏本", content: FavoritesView())
            favoritesWindow?.setContentSize(CGSize(width: 520, height: 600))
            favoritesWindow?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        favoritesWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showSetup() {
        if setupWindow == nil {
            setupWindow = makeWindow(title: "设置与权限",
                                     content: SetupView(state: setupState, relaunch: { [weak self] in self?.relaunch() }))
        }
        setupState.startWatching()
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    private func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // 只在菜单栏，Dock 和屏幕都保持清爽
app.delegate = AppDelegate.shared
app.run()
