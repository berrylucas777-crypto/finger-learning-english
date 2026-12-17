import Foundation

/// 讲解引擎：通过本机的 Claude Code CLI 调用 Claude。
/// 冷启动一次 CLI 首字要 6–15 秒，所以保持两个常驻进程并提前热身，
/// 之后每次讲解约 2 秒出字。

struct EngineError: Error {
    let message: String
}

final class ClaudeWorker {
    enum State { case warming, idle, busy, dead }
    private(set) var state: State = .warming
    private(set) var turns = 0
    private(set) var failure: String?

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var buffer = Data()
    private var stderrText = ""
    private var queued = false
    private var onDelta: ((String) -> Void)?
    private var onDone: ((Result<Void, EngineError>) -> Void)?

    init(claude: String, path: String) {
        let config = Config.current
        let cwd = Paths.support.appendingPathComponent("session")
        try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)

        process.executableURL = URL(fileURLWithPath: claude)
        process.currentDirectoryURL = cwd
        process.arguments = [
            "-p", "--model", config.model, "--effort", config.effort,
            "--system-prompt", Prompt.system,
            "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence",
            "--input-format", "stream-json", "--output-format", "stream-json",
            "--verbose", "--include-partial-messages",
        ]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        env["CLAUDECODE"] = nil
        env["CLAUDE_CODE_ENTRYPOINT"] = nil
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            self.buffer.append(data)
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                let line = self.buffer.subdata(in: self.buffer.startIndex..<newline)
                self.buffer.removeSubrange(self.buffer.startIndex...newline)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                else { continue }
                DispatchQueue.main.async { self.handle(object) }
            }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let text = String(data: handle.availableData, encoding: .utf8) ?? ""
            DispatchQueue.main.async { self?.stderrText += text }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.died() }
        }

        do {
            try process.run()
            write("ping") // 热身：让 CLI 完成登录校验和首次连接
        } catch {
            state = .dead
            failure = "无法启动 Claude Code：\(error.localizedDescription)"
        }
    }

    private func write(_ text: String) {
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    func send(_ text: String, onDelta: @escaping (String) -> Void,
              onDone: @escaping (Result<Void, EngineError>) -> Void) {
        guard state == .idle || (state == .warming && !queued) else {
            onDone(.failure(EngineError(message: failure ?? "Claude Code 进程已退出，请再试一次。")))
            return
        }
        self.onDelta = onDelta
        self.onDone = onDone
        if state == .warming { queued = true } else { state = .busy }
        write(text)
    }

    private func handle(_ object: [String: Any]) {
        switch object["type"] as? String {
        case "stream_event":
            guard state == .busy,
                  let event = object["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return }
            onDelta?(text)
        case "result":
            let failed = object["is_error"] as? Bool ?? false
            let message = object["result"] as? String ?? ""
            if state == .warming {
                if failed {
                    failure = message
                    finish(.failure(EngineError(message: message)))
                    kill()
                } else {
                    state = queued ? .busy : .idle
                    queued = false
                }
            } else if state == .busy {
                turns += 1
                state = .idle
                finish(failed ? .failure(EngineError(message: message)) : .success(()))
            }
        default:
            break
        }
    }

    private func finish(_ result: Result<Void, EngineError>) {
        let done = onDone
        onDelta = nil
        onDone = nil
        done?(result)
    }

    private func died() {
        guard state != .dead else { return }
        state = .dead
        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = failure ?? (detail.isEmpty ? "Claude Code 进程意外退出。" : detail)
        finish(.failure(EngineError(message: failure!)))
    }

    /// 结束进程，并且让它之后保持安静（回调全部丢弃）
    func kill() {
        onDelta = nil
        onDone = nil
        state = .dead
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }
}

final class Engine {
    static let shared = Engine()
    static let installHint = """
    指尖英语通过本机的 Claude Code 调用 Claude。请在终端完成这两步，然后重新打开指尖英语：

    - 安装：npm install -g @anthropic-ai/claude-code
    - 登录：运行 claude，按提示登录
    """

    private(set) var claudePath: String?
    private var searchPath = ""
    private var resolved = false
    private var active: ClaudeWorker?
    private var standby: ClaudeWorker?
    private var waiting: [() -> Void] = []

    var isReady: Bool { claudePath != nil }

    /// 找到 claude 并启动两个热身进程
    func start() {
        DispatchQueue.global(qos: .userInitiated).async {
            let (claude, path) = Engine.locateClaude()
            DispatchQueue.main.async {
                self.claudePath = claude
                self.searchPath = path
                self.resolved = true
                if claude != nil {
                    self.active = self.spawn()
                    self.standby = self.spawn()
                }
                self.waiting.forEach { $0() }
                self.waiting = []
            }
        }
    }

    private func spawn() -> ClaudeWorker? {
        claudePath.map { ClaudeWorker(claude: $0, path: searchPath) }
    }

    /// fresh = 新选段：必要时换一个干净的热身进程；追问则沿用当前会话
    func ask(_ text: String, fresh: Bool, onDelta: @escaping (String) -> Void,
             onDone: @escaping (Result<Void, EngineError>) -> Void) {
        guard resolved else {
            waiting.append { self.ask(text, fresh: fresh, onDelta: onDelta, onDone: onDone) }
            return
        }
        guard claudePath != nil else {
            onDone(.failure(EngineError(message: Engine.installHint)))
            return
        }
        if fresh {
            let reusable = active.map {
                ($0.state == .idle || $0.state == .warming) && $0.turns < 10
            } ?? false
            if !reusable {
                active?.kill()
                active = (standby?.state == .dead ? nil : standby) ?? spawn()
                standby = spawn()
            }
        } else if active?.state == .dead {
            active = spawn()
        }
        guard let worker = active else {
            onDone(.failure(EngineError(message: Engine.installHint)))
            return
        }
        worker.send(text, onDelta: onDelta, onDone: onDone)
    }

    func shutdown() {
        active?.kill()
        standby?.kill()
    }

    /// 菜单栏应用拿不到终端里的 PATH，借登录 shell 查一次
    private static func locateClaude() -> (String?, String) {
        let fm = FileManager.default
        var path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        var found: String?

        let shell = Process()
        let out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-lic", "echo \"__FE__$(command -v claude)__FE__${PATH}__FE__\""]
        shell.standardOutput = out
        shell.standardError = FileHandle.nullDevice
        shell.standardInput = FileHandle.nullDevice
        if (try? shell.run()) != nil {
            let deadline = DispatchTime.now() + 8
            let group = DispatchGroup()
            group.enter()
            var data = Data()
            DispatchQueue.global().async {
                data = out.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            if group.wait(timeout: deadline) == .timedOut { shell.terminate() }
            let parts = (String(data: data, encoding: .utf8) ?? "").components(separatedBy: "__FE__")
            if parts.count >= 3 {
                let candidate = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.hasPrefix("/") { found = candidate }
                let shellPath = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
                if !shellPath.isEmpty { path = shellPath }
            }
        }

        if let custom = Config.current.claudePath, fm.isExecutableFile(atPath: custom) { found = custom }
        if found == nil {
            let home = fm.homeDirectoryForCurrentUser.path
            found = ["\(home)/.claude/local/claude", "\(home)/.local/bin/claude",
                     "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
                .first { fm.isExecutableFile(atPath: $0) }
        }
        return (found, path)
    }
}
