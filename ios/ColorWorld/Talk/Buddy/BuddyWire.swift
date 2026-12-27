import Foundation

/// 和中转来往的内容，还有几条能单独测试的小规则。只有文字和世界状态，没有录音，也没有名字、设备信息。
enum BuddyWire {
    /// 兔子说的一段：英文或中文。
    struct Line: Codable, Equatable {
        var en: String?
        var zh: String?
        var text: String { en ?? zh ?? "" }
    }

    /// 一来一回。she 是中转遮掉名字、住址以后还回来的。
    struct Round: Codable, Equatable {
        var she: String
        var rabbit: [Line]
    }

    /// 聊天的记忆。每次带过去、再带回来，中转不留。
    struct Memory: Codable, Equatable {
        var turns: [Round] = []
        var summary = ""
        var missed: [String] = []
        /// 说到第几级。空着是让中转从头来。
        var step: Int?
        var misses = 0, hits = 0, doubt = 0, unclear = 0, soft = 0, turn = 0
        /// 以前聊天记下的小笔记，只带过去，不带回来。
        var notes: [String]?
    }

    struct Thing: Codable, Equatable {
        var en: String
        var zh: String
        /// 没涂的是空的。
        var color: String
    }

    struct Scene: Codable, Equatable {
        var place: String
        var time: String
        var things: [Thing]
        var just: String
    }

    struct Ask: Encodable {
        var heard: String
        var style: String
        var scene: Scene
        var memory: Memory
    }

    struct Answer: Decodable {
        var say: [Line]
        var audio: String?
        var gentle: Bool
        /// 要给家长看的提醒，只有哪一类，没有原话。
        var care: [String]
        var memory: Memory
    }

    /// 世界里有什么：涂好的排前面，同一个词只说一次，最多 14 样，说多了兔子抓不住重点。
    static func things(_ elements: [WorldPack.Element], color: (String) -> String?) -> [Thing] {
        var seen = Set<String>()
        let all = elements.compactMap { e in e.word.map { Thing(en: $0, zh: e.chinese, color: color(e.id) ?? "") } }
        return Array((all.filter { !$0.color.isEmpty } + all.filter(\.color.isEmpty)).filter { seen.insert($0.en).inserted }.prefix(14))
    }

    /// 涂的颜色怎么说。混在一起说不出是什么颜色的，也算涂过了。
    static func colorName(_ hex: String?) -> String { hex.flatMap { PaintColor.find($0)?.spokenName } ?? "彩色" }

    /// 一种语言听写出来的结果。sure 是系统给的把握（0–1），0 是没给。
    struct Heard: Equatable {
        var text = ""
        var sure: Float = 0
    }

    /// 中文、英文各听写一遍，用哪个：中英混着说的用中文那份；英文那份明显更有把握才用英文。
    static func pick(zh: Heard, en: Heard) -> String {
        guard !zh.text.isEmpty else { return en.text }
        guard !en.text.isEmpty else { return zh.text }
        let hasHan = zh.text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        let hasLatin = zh.text.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic }
        if !hasHan { return en.text }
        if hasLatin { return zh.text }
        return en.sure >= 0.6 && en.sure > zh.sure + 0.15 ? en.text : zh.text
    }

    /// 兔子边说边做什么。只用它已经会的动作；她难过时安安静静的。
    static func move(for say: [Line], gentle: Bool) -> Command.Move? {
        if gentle { return nil }
        let words = Set(say.compactMap(\.en).joined(separator: " ").lowercased().split { !$0.isLetter }.map(String.init))
        func has(_ any: String...) -> Bool { any.contains(where: words.contains) }
        if has("jump", "jumping") { return .jump }
        if has("dance", "dancing") { return .dance }
        if has("sleepy", "sleep", "sleeping", "night") { return .sleep }
        return .hop
    }
}

/// 哪个世界里的哪一只会聊天。写在 Resources/friend.json，代码里不写死。
struct BuddyPlace: Decodable {
    let world: String
    let element: String
    static let bundled: BuddyPlace? = Bundle.main.url(forResource: "friend", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(BuddyPlace.self, from: $0) }
}
