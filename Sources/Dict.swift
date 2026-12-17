import CoreServices
import Foundation

// 按名字指定系统词典要用到 CoreServices 里两个未公开的函数
@_silgen_name("DCSCopyAvailableDictionaries")
private func DCSCopyAvailableDictionaries() -> CFSet
@_silgen_name("DCSDictionaryGetName")
private func DCSDictionaryGetName(_ dict: DCSDictionary) -> Unmanaged<CFString>

/// 系统自带的牛津英汉词典：离线、零延迟，单词在 Claude 出字之前先给一个简明释义
enum Dict {
    private static let installed: [String: DCSDictionary] = {
        var map: [String: DCSDictionary] = [:]
        for item in (DCSCopyAvailableDictionaries() as NSSet).allObjects {
            let dict = item as! DCSDictionary
            map[DCSDictionaryGetName(dict).takeUnretainedValue() as String] = dict
        }
        return map
    }()

    static func isSingleWord(_ text: String) -> Bool {
        text.count >= 2 && text.count <= 30
            && text.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "'") }
    }

    /// 简明释义：音标 + 各义项，去掉例句和拼音
    static func brief(_ word: String) -> String? {
        let ns = word as NSString
        guard let dict = installed["牛津英汉汉英词典"],
              let raw = DCSCopyTextDefinition(dict, ns, CFRangeMake(0, ns.length))?.takeRetainedValue() as String?
        else { return nil }

        var text = raw
        for (pattern, template) in [
            ("\\s*([①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳])", "\n$1"),
            ("\\s*\\b([A-H]\\. (?=[a-z]))", "\n$1"),
            ("\\s*▸\\s*", "\n▸ "),
        ] {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        let tone = "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ"
        let pinyin = "(?<=[\\u4e00-\\u9fff）〉›»！？。，])(?:\\s*(?:…|[a-zü]*[\(tone)][a-zü\(tone)]*|(?:de|le|zi|men|zhe|ge|ma|ba|ne|yi|bu|er)\\b))+"
        let lines = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("▸") }
            .map { $0.replacingOccurrences(of: pinyin, with: "", options: .regularExpression) }
        return lines.isEmpty ? nil : lines.prefix(8).joined(separator: "\n")
    }
}
