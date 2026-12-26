import Foundation

/// 小熊总认错颜色，请孩子来教它。这里只管出什么题，和界面无关，可以单独测试。
/// 只问她自己涂的、只有一种说法的颜色；教过两次的颜色小熊就记住了，下次自己说对，孩子看得到自己教会了它。
struct BearLesson: Equatable {
    struct Choice: Equatable, Identifiable {
        let en: String
        let hex: String
        var id: String { en }
    }

    /// 可以拿来问的一个涂好的东西。
    struct Item: Equatable {
        let id: String
        let noun: String
        let color: String
        /// 她真正用的那种颜色。
        let hex: String
        /// 它身上所有的颜色，和孩子可能会叫成的颜色。
        let used: Set<String>
    }

    let item: Item
    /// 小熊说成了什么颜色；nil 是它记得，说对了。
    let mistake: String?
    /// 让孩子选的颜料，次序打乱。
    let choices: [Choice]

    var remembers: Bool { mistake == nil }

    /// 教过几次小熊就记住。
    static let learned = 2

    /// palette 是能拿来认错的颜色；heard：孩子听熟了这个颜色没有；lessons：每种颜色教过几次；visit：小熊第几次来。
    static func next(_ items: [Item], palette: [Choice], heard: (String) -> Bool, lessons: [String: Int],
                     visit: Int, last: String?, using rng: inout some RandomNumberGenerator) -> BearLesson? {
        // 白色和没涂一样，不问
        let able = items.filter { $0.color != "white" && heard($0.color) }
        let fresh = able.filter { $0.id != last }, pool = fresh.isEmpty ? able : fresh
        let known = pool.filter { lessons[$0.color, default: 0] >= learned }
        // 每三次有一次来报喜；没有别的可教时也报喜
        if visit % 3 == 2 || known.count == pool.count, let item = known.randomElement(using: &rng) {
            return BearLesson(item: item, mistake: nil, choices: [])
        }
        let fewest = pool.map { lessons[$0.color, default: 0] }.min()
        guard let item = pool.filter({ lessons[$0.color, default: 0] == fewest }).randomElement(using: &rng) else { return nil }
        // 认错的颜色：它身上一点都没有。先用孩子听熟的，她才听得出不对
        let others = palette.filter { $0.en != item.color && $0.en != "white" && !item.used.contains($0.en) }.shuffled(using: &rng)
        let ranked = others.filter { heard($0.en) } + others.filter { !heard($0.en) }
        guard let wrong = ranked.first else { return nil }
        var choices = [Choice(en: item.color, hex: item.hex), wrong]
        // 教过几次以后多一种来挑
        if lessons.values.reduce(0, +) >= 3, ranked.count > 1 { choices.append(ranked[1]) }
        return BearLesson(item: item, mistake: wrong.en, choices: choices.shuffled(using: &rng))
    }
}

/// 开口和当老师的记录，存在 Documents/talk.json。只有次数和听清的是哪个词：没有录音，没有听写的句子，也没有对错。
struct TalkRecord: Codable, Equatable {
    /// 每个口令玩过几次；其中几次听到孩子出声。
    var turns: [String: Int] = [:]
    var spoken: [String: Int] = [:]
    /// 每种颜色教过小熊几次；小熊来过几次。
    var lessons: [String: Int] = [:]
    var visits = 0
    /// 听清她说过哪些词。必须是可选的：旧存档里没有这一项。
    var said: [String: Said]?
}
