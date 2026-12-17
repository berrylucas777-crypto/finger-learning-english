import Foundation

enum Paths {
    /// ~/Library/Application Support/FingerEnglish
    static let support: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FingerEnglish")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}

/// config.json：model / effort / claudePath 三个可选项
struct Config: Codable {
    var model = "sonnet"
    var effort = "low"
    var claudePath: String?

    static let fileURL = Paths.support.appendingPathComponent("config.json")

    static let current: Config = {
        if let data = try? Data(contentsOf: fileURL),
           let config = try? JSONDecoder().decode(Config.self, from: data) {
            return config
        }
        let config = Config()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(config).write(to: fileURL)
        return config
    }()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "sonnet"
        effort = try c.decodeIfPresent(String.self, forKey: .effort) ?? "low"
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath)
    }
}

// MARK: - 收藏本

struct Entry: Codable, Identifiable {
    var id = UUID()
    var text: String   // 选中的英文
    var note: String   // 讲解（Markdown）
    var added: Date
}

final class Store: ObservableObject {
    static let shared = Store()
    @Published private(set) var entries: [Entry] = []
    let fileURL = Paths.support.appendingPathComponent("favorites.json")

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = list
        }
    }

    private func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func contains(_ text: String) -> Bool {
        let k = key(text)
        return entries.contains { key($0.text) == k }
    }

    func toggle(text: String, note: String) {
        if contains(text) {
            let k = key(text)
            entries.removeAll { key($0.text) == k }
        } else {
            entries.insert(Entry(text: text, note: note, added: Date()), at: 0)
        }
        save()
    }

    /// 讲解还在生成时就点了收藏，生成完再把完整内容补进去
    func updateNote(text: String, note: String) {
        let k = key(text)
        guard let i = entries.firstIndex(where: { key($0.text) == k }) else { return }
        entries[i].note = note
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
