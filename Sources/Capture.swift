import AppKit
import ApplicationServices
import Carbon.HIToolbox
import NaturalLanguage
import ScreenCaptureKit
import Vision

// MARK: - 读取当前选中的文字（需要「辅助功能」权限）

enum Selection {
    static func current() async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        if let text = viaAccessibility() { return text }
        return await viaCopy()
    }

    /// 直接问前台应用要选中的文字，最快，也不碰剪贴板
    private static func viaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString,
                                            &selected) == .success,
              let text = selected as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// 兜底：替用户按一次 ⌘C，读完再把剪贴板恢复原样
    private static func viaCopy() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        let before = pasteboard.changeCount

        // 等快捷键里的 ⌥ 松开，免得变成 ⌥⌘C
        for _ in 0..<20 where NSEvent.modifierFlags.contains(.option) {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        for _ in 0..<16 where pasteboard.changeCount == before {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        guard pasteboard.changeCount != before else { return nil }
        let text = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.writeObjects(saved.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        })
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

// MARK: - 屏幕识别（需要「屏幕录制」权限）

enum ScreenReader {
    /// 截取屏幕上的一块区域（Cocoa 全局坐标，原点在左下），自动避开本应用自己的窗口和鼠标指针
    static func capture(_ rect: CGRect) async throws -> CGImage {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { throw EngineError(message: "没有找到对应的屏幕。") }
        let region = rect.intersection(screen.frame)
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == number })
        else { throw EngineError(message: "没有找到对应的屏幕。") }
        let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: region.minX - screen.frame.minX, y: screen.frame.maxY - region.maxY,
                                   width: region.width, height: region.height)
        // 小字放大一些再识别，准确率更高
        let scale = max(screen.backingScaleFactor, 2)
        config.width = Int(region.width * scale)
        config.height = Int(region.height * scale)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private static func recognize(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    /// 框选区域里的全部文字，按阅读顺序拼成一段
    static func text(in rect: CGRect) async throws -> String? {
        let lines = try recognize(try await capture(rect))
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
        var result = ""
        for line in lines {
            if result.hasSuffix("-"), line.first?.isLowercase == true {
                result.removeLast() // 行尾连字符断词，接回去
                result += line
            } else {
                result += (result.isEmpty ? "" : " ") + line
            }
        }
        return result.isEmpty ? nil : result
    }

    /// 鼠标指针正下方的那个单词
    static func word(at mouse: CGPoint) async throws -> String? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return nil }
        let region = CGRect(x: mouse.x - 320, y: mouse.y - 45, width: 640, height: 90)
            .intersection(screen.frame)
        let observations = try recognize(try await capture(region))
        let p = CGPoint(x: (mouse.x - region.minX) / region.width,
                        y: (mouse.y - region.minY) / region.height)
        func distance(_ box: CGRect) -> CGFloat {
            let dx = max(box.minX - p.x, 0, p.x - box.maxX) * region.width
            let dy = max(box.minY - p.y, 0, p.y - box.maxY) * region.height
            return hypot(dx, dy)
        }
        var best: (word: String, dist: CGFloat)?
        for observation in observations where distance(observation.boundingBox) < 12 {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let string = candidate.string
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = string
            tokenizer.enumerateTokens(in: string.startIndex..<string.endIndex) { range, _ in
                let token = String(string[range])
                guard token.contains(where: { $0.isLetter }),
                      let box = try? candidate.boundingBox(for: range)?.boundingBox else { return true }
                let d = distance(box)
                if d < (best?.dist ?? 12) { best = (token, d) }
                return true
            }
        }
        return best?.word
    }
}

// MARK: - 框选遮罩

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    var onDone: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()
        if let selection {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.white.setStroke()
            let path = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
            path.lineWidth = 1
            path.stroke()
        } else {
            let hint = "拖动框住要讲解的英文，单击取一个单词 · Esc 取消" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            let size = hint.size(withAttributes: attributes)
            hint.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.maxY - 90), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let selection, let window else { return onDone?(nil) ?? () }
        onDone?(window.convertToScreen(convert(selection, to: nil)))
    }

    override func rightMouseDown(with event: NSEvent) { onDone?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { onDone?(nil) }
    }
}

final class RegionSelector {
    private var panels: [NSPanel] = []
    private var completion: ((CGRect?) -> Void)?
    var isActive: Bool { !panels.isEmpty }

    /// 结果是屏幕上的矩形（Cocoa 全局坐标）；宽高都很小说明用户只是点了一下
    func begin(completion: @escaping (CGRect?) -> Void) {
        guard !isActive else { return }
        self.completion = completion
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onDone = { [weak self] rect in self?.finish(rect) }
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            if screen.frame.contains(NSEvent.mouseLocation) {
                panel.makeKey()
                panel.makeFirstResponder(view)
            }
            panels.append(panel)
        }
        NSCursor.crosshair.push()
    }

    private func finish(_ rect: CGRect?) {
        guard isActive else { return }
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        let done = completion
        completion = nil
        done?(rect)
    }
}
