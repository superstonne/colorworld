import Foundation

/// 我的星空电影：她从自己的画里挑三样，固定的句式连成一小段，边说边演。不联网。
/// 还有「帮它记起来」：它忘了名字，猜一个问她是不是。
/// 点哪个开始、在哪演写在内容包的 movie 里，没有就没有。和界面无关，可以单独测试。
struct Movie: Decodable, Equatable {
    /// 不当主角的："It's a mother!"、"A blue mother!" 没有人这么说。
    static let family: Set<String> = ["mother", "father"]

    /// 点哪个放电影；点哪个玩「记起来」；谁来讲。
    let by: String
    let forget: String
    let who: String
    /// 台子正中 [x, y, z]，和观众站哪 [x, z]，第一处是讲的那只。
    let at: [Float]
    let seats: [[Float]]

    /// 一部请几样，再多 iPad 6 吃不消；一次摆几张给她挑；「记起来」玩几样。
    static let cast = 3, choices = 8, rounds = 3

    var mistake: String? {
        if by == forget { return "by 和 forget 不能是同一个" }
        if at.count != 3 || seats.isEmpty || seats.contains(where: { $0.count != 2 }) { return "at 写 [x, y, z]，seats 至少一处 [x, z]" }
        return nil
    }

    /// 她画过的一样东西，哪个世界的都行。
    struct Star: Equatable {
        let world: String
        let id: String
        let word: String
        let zh: String
        /// 她涂得最多的颜色，说不出来就是空的。
        var color: String?
        var tone: String?
        var isAlive = false
        var can: [String] = []
        /// 能穿的穿在哪。
        var slot: Wear.Slot?

        /// "blue rabbit"、「蓝色的兔子」。
        var phrase: String { [color, word].compactMap { $0 }.joined(separator: " ") }
        var name: String { (tone.map { $0 + "的" } ?? "") + zh }
    }

    /// 台上怎么动。数字是第几样（剧本里的次序）。
    enum Move: Equatable {
        case enter(Int), act(Int, Act), wear(Int), hold(Int), look
        case place(Int, on: Int, isUnder: Bool)
    }

    enum Act: String, CaseIterable {
        case jump, fly, swim, run, dance, spin
        var zh: String {
            switch self {
            case .jump: return "跳"
            case .fly: return "飞"
            case .swim: return "游泳"
            case .run: return "跑"
            case .dance: return "跳舞"
            case .spin: return "转圈"
            }
        }
    }

    struct Shot: Equatable {
        let line: Wish.Line
        let move: Move
    }

    /// 排好谁是主角（会动的先来），谁是它穿的、拿的，谁躲起来。
    static func ordered(_ stars: [Star]) -> [Star] {
        guard let lead = stars.firstIndex(where: { $0.isAlive }) ?? stars.indices.first else { return [] }
        var rest = stars
        let hero = rest.remove(at: lead)
        let clothes = rest.firstIndex { $0.slot != nil } ?? 0
        guard !rest.isEmpty else { return [hero] }
        let second = rest.remove(at: clothes)
        return [hero, second] + rest
    }

    /// 剧本。cast 是 ordered 排好的三样；同样三样换个 round，动作和位置也不一样。
    @MainActor
    static func script(_ cast: [Star], round: Int) -> [Shot] {
        guard cast.count == Self.cast else { return [] }
        let hero = cast[0], second = cast[1], third = cast[2]
        let known = Act.allCases.filter { hero.can.contains($0.rawValue) }
        // 会动的只演它真会的；车子、月亮在电影里都会飞
        let able = known.isEmpty ? [hero.isAlive ? Act.jump : .fly] : known
        let act = able[round % able.count], isUnder = round % 2 == 1
        let host = second.slot == nil ? 1 : 0, base = cast[host], how = isUnder ? "under" : "on"
        let has = second.slot == nil ? "It has" : "It's wearing", hasZh = second.slot == nil ? "它有" : second.slot == .head ? "它戴着" : "它穿着"
        let thing = Voice.article(second.phrase)
        return [
            Shot(line: line("Look! \(Voice.article(hero.phrase).capitalizedFirst)!", "看！\(hero.name)！", key: hero.word), move: .enter(0)),
            Shot(line: line("It can \(act.rawValue)!", "它会\(act.zh)！", key: "movie:can"), move: .act(0, act)),
            Shot(line: line("\(has) \(thing)!", "\(hasZh)\(second.name)！", key: second.word), move: second.slot == nil ? .hold(1) : .wear(1)),
            Shot(line: line("Where is the \(third.word)?", "\(third.zh)在哪里呀？", key: third.word), move: .look),
            Shot(line: line("It's \(how) the \(base.word)!", "在\(Count.placeChinese(how, base.zh))！", key: Ladder.place(how)), move: .place(2, on: host, isUnder: isUnder)),
            Shot(line: line("\(act.rawValue.capitalizedFirst), \(hero.word), \(act.rawValue)!", "\(hero.zh)，\(act.zh)！", key: "movie:go"), move: .act(0, act)),
        ]
    }

    /// 摆哪几张：会动的、能穿的、别的都有一些，同一个词只要一张。
    static func shelf(_ all: [Star], shuffle: ([Star]) -> [Star] = { $0.shuffled() }) -> [Star] {
        var words = Set<String>()
        let mixed = shuffle(all).filter { words.insert($0.word).inserted }
        let alive = mixed.filter { $0.isAlive }, clothes = mixed.filter { !$0.isAlive && $0.slot != nil }, things = mixed.filter { !$0.isAlive && $0.slot == nil }
        var picked = Array(alive.prefix(3)) + Array(clothes.prefix(2)) + Array(things.prefix(3))
        for one in mixed where picked.count < choices && !picked.contains(one) { picked.append(one) }
        return shuffle(Array(picked.prefix(choices)))
    }

    /// 「记起来」这一轮先猜错几次再猜对：有时一下就猜对，不能总按「不是」。
    static func wrongGuesses(round: Int) -> Int { [1, 0, 2][round % 3] }

    @MainActor static let end = line("Bye-bye!", "再见！", key: "bye")
    @MainActor static let yes = line("Yes, it is!", "是的！", key: "movie:yes")
    @MainActor static let no = line("No, it isn't!", "不是！", key: "movie:no")
    @MainActor static func isIt(_ star: Star) -> Wish.Line { line("Is it \(Voice.article(star.word))?", "是\(star.zh)吗？", key: star.word) }

    @MainActor private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
