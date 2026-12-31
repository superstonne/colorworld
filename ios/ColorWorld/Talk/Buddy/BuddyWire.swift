import Foundation

/// 和中转来往的内容，还有几条能单独测试的小规则。只有文字和世界状态，没有录音，也没有名字、设备信息。
enum BuddyWire {
    /// 小伙伴说的一段：英文或中文。
    struct Line: Codable, Equatable {
        var en: String?
        var zh: String?
        var text: String { en ?? zh ?? "" }
    }

    /// 一来一回。she 是中转遮掉名字、住址以后还回来的。
    struct Round: Codable, Equatable {
        var she: String
        var rabbit: [Line]
        /// 谁说的（中文名）、边说边做了什么。以前存下来的没有，那时只有兔子。
        var who: String?
        var act: String?
    }

    /// 现在说话的是谁。人设、难度和记忆大家共用，只有这一张不一样。
    struct Who: Codable, Equatable {
        var en: String
        var zh: String
        var name: String?
        var color: String
        var note: String?
        var can: [String]
        var cannot: [String]
        var likes: Friends.Food?
        /// 走得到的地方，英文词。
        var places: [String]
        var wears: [Wear.Worn] = []
    }

    /// 边说边做：move 是动作，to 是走去哪（英文词）。
    struct Action: Codable, Equatable {
        var move: String
        var to: String?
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
        /// 中转记的这个月花了多少，带着签名，这边看不懂也改不了，下次原样带回去。清空记忆时也留着。
        var tab: String?
        /// 小游戏玩到哪了。中转自己用的，这边原样存、原样带回；换玩法、加单元都不用改 App。
        var game: JSON?
    }

    /// 为什么问：刚点开它，等它先开口；她说了话；等了一阵她没出声；她点了它一下。
    enum Event: String, Encodable { case open, say, silence, tap }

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
        var who: Who
        /// 学到第几单元，家长填的。没填就用中转里记的。
        var unit: Int?
        /// 除了 say，heard 都是空的。
        var event = Event.say
        /// 这台 iPad 上的今天，2026-12-28。
        var day = ""
        /// 她练过哪些英语，见 BuddyLearned。
        var record = JSON.object([:])
    }

    struct Answer: Decodable {
        var say: [Line]
        var action: Action?
        var audio: String?
        var gentle: Bool
        /// 要给家长看的提醒，只有哪一类，没有原话。
        var care: [String]
        var memory: Memory
        /// 练过的，存下来下次带回去。
        var record: JSON?
        /// 摆好准备做这个动作的样子，先不做，等她说。
        var ready: String?
        /// 猜中了：世界里的这一样跳一下、闪一下。英文词。
        var reveal: String?
        /// 猜中、叫出来的那只（reveal）做这个动作，不是正在说话的那只。
        var show: String?
        /// 说完以后等几秒她还没出声，就再来问一次。没有就一直安静等她。
        var wait: Double?
        /// 这次聊完了，说完就收场。
        var over = false
        /// 今天聊够了，说完这句今天就不聊了。为什么见 BuddyRest。
        var rest: String?
    }

    /// 世界里有什么：涂好的排前面，同一个词只说一次，最多 14 样，说多了它抓不住重点。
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

    /// 边说边做什么：中转给的只当建议，它真的会、这会儿做得到才做。她难过时安安静静的。
    /// places 是走得到的地方：英文词 → 世界里的元素 id。
    static func move(_ action: Action?, gentle: Bool, able: [String], places: [String: String]) -> (move: Command.Move, to: String?)? {
        guard !gentle, let action, let move = Command.Move(rawValue: action.move) else { return nil }
        if move == .go { return action.to.flatMap { places[$0] }.map { (move, $0) } }
        return able.contains(action.move) ? (move, nil) : nil
    }

    /// 今天，按 iPad 的时区，不管它用的是哪种日历。
    static func day(_ date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
}

extension BuddyWire.Memory {
    /// 少了哪一项就当没有，不让整句话都作废。
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        turns = ((try? all.decode([Lossy<BuddyWire.Round>].self, forKey: .turns)) ?? []).compactMap(\.value)
        summary = (try? all.decode(String.self, forKey: .summary)) ?? ""
        missed = (try? all.decode([String].self, forKey: .missed)) ?? []
        step = try? all.decode(Int.self, forKey: .step)
        misses = (try? all.decode(Int.self, forKey: .misses)) ?? 0
        hits = (try? all.decode(Int.self, forKey: .hits)) ?? 0
        doubt = (try? all.decode(Int.self, forKey: .doubt)) ?? 0
        unclear = (try? all.decode(Int.self, forKey: .unclear)) ?? 0
        soft = (try? all.decode(Int.self, forKey: .soft)) ?? 0
        turn = (try? all.decode(Int.self, forKey: .turn)) ?? 0
        notes = try? all.decode([String].self, forKey: .notes)
        tab = try? all.decode(String.self, forKey: .tab)
        game = try? all.decodeIfPresent(JSON.self, forKey: .game)
    }
}

extension BuddyWire.Answer {
    enum CodingKeys: String, CodingKey { case say, action, audio, gentle, care, memory, record, ready, reveal, show, wait, over, rest }

    /// 只有说的话和记忆是必须的。
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        self.init(say: try all.decode([BuddyWire.Line].self, forKey: .say),
                  action: try? all.decode(BuddyWire.Action.self, forKey: .action),
                  audio: try? all.decode(String.self, forKey: .audio),
                  gentle: (try? all.decode(Bool.self, forKey: .gentle)) ?? false,
                  care: (try? all.decode([String].self, forKey: .care)) ?? [],
                  memory: try all.decode(BuddyWire.Memory.self, forKey: .memory),
                  record: try? all.decodeIfPresent(JSON.self, forKey: .record),
                  ready: try? all.decode(String.self, forKey: .ready),
                  reveal: try? all.decode(String.self, forKey: .reveal),
                  show: try? all.decode(String.self, forKey: .show),
                  wait: try? all.decode(Double.self, forKey: .wait),
                  over: (try? all.decode(Bool.self, forKey: .over)) ?? false,
                  rest: try? all.decode(String.self, forKey: .rest))
    }
}
