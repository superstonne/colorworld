import Foundation

/// 语言阶梯：先听懂东西的名字，再加大小、颜色、形状，最后几个特征一起听。
/// 顺序和用词对照剑桥少儿英语 Pre A1 Starters 的听力和词表（它只有 big/small、long/short 和颜色，形状词是我们加的，所以放在后面）。
/// 每一级都用已经会的词带一个新东西：新的是 big，bird 就得先会。
@MainActor
enum Ladder {
    enum Rung: Int, CaseIterable, Comparable {
        nonisolated static func < (a: Rung, b: Rung) -> Bool { a.rawValue < b.rawValue }
        /// "Find the bird."
        case word
        /// "Find the big bird."
        case size
        /// "Find the blue bird." 问的是孩子自己涂的颜色
        case color
        /// "Find the heart." 从这里起用魔法宝石
        case shape
        /// "Find the red heart."
        case pair
        /// "Find the big red heart."
        case trio

        var title: String {
            switch self {
            case .word: return "东西的名字"
            case .size: return "大小长短"
            case .color: return "颜色"
            case .shape: return "形状"
            case .pair: return "颜色和形状一起听"
            case .trio: return "大小、颜色、形状一起听"
            }
        }
    }

    /// 一个涂好的东西用了哪些颜色（英文）。main 是用得最多的。
    struct Painted: Equatable {
        let main: String?
        let used: Set<String>
    }

    static let opposites = ["big": "small", "small": "big", "long": "short", "short": "long"]
    private static let sizeNames = ["big": "大", "small": "小", "long": "长", "short": "短"]
    private static let shapeNames = ["circle": "圆形", "square": "正方形", "triangle": "三角形", "star": "星星", "heart": "爱心"]

    // 掌握度里的名字：和东西的词分开记，orange 可以是橘子也可以是橙色，star 可以是天上的也可以是宝石。
    static func size(_ s: String) -> String { "size:" + s }
    static func color(_ c: String) -> String { "color:" + c }
    static func shape(_ s: String) -> String { "shape:" + s }
    static let pairKey = "phrase:2", trioKey = "phrase:3"

    // MARK: 哪几级开了

    /// 上一级听懂得差不多了才开下一级。
    static func isOpen(_ rung: Rung, in world: WorldPack, book: LanguageBook) -> Bool {
        switch rung {
        case .word: return true
        case .size: return world.level >= 2 && !keys(.size, in: world).isEmpty
        case .color: return world.level >= 2 && share(keys(.size, in: world), of: .m3, book) >= 0.5
        case .shape: return !world.gems.isEmpty && share(keys(.size, in: world), of: .m3, book) >= 0.5
        case .pair: return !world.gems.isEmpty && share(keys(.shape, in: world), of: .m3, book) >= 0.6
        case .trio: return !world.gems.isEmpty && book.level(pairKey) >= .m3
        }
    }

    /// 这一级在这个世界里要学的东西。
    static func keys(_ rung: Rung, in world: WorldPack) -> [String] {
        switch rung {
        case .word: return world.coreWords
        case .size: return Set(sizePairs(in: world).map(\.size)).sorted().map(size)
        case .color: return Set(world.gems.map(\.color)).sorted().map(color)
        case .shape: return Set(world.gems.map(\.shape)).sorted().map(shape)
        case .pair: return world.gems.isEmpty ? [] : [pairKey]
        case .trio: return world.gems.isEmpty ? [] : [trioKey]
        }
    }

    /// 守护者之门开不开：名字有八成能独立听懂；有宝石的世界，挑战要考的大小、颜色、形状也都练过，三个一起听也答对过。
    static func isReadyForChallenge(_ world: WorldPack, book: LanguageBook) -> Bool {
        guard book.shareIndependent(world.coreWords) >= 0.8 else { return false }
        guard !world.gems.isEmpty else { return true }
        let tested = Set(world.gems.map { size($0.size) }).sorted() + keys(.color, in: world) + keys(.shape, in: world)
        return share(tested, of: .m3, book) >= 0.8 && book.level(trioKey) >= .m3
    }

    /// 小动物许愿这类短句（"I want an apple!"）：句子里的词都先会了才说，孩子只需要听懂句子。
    static func canHearSentence(with words: [String], book: LanguageBook) -> Bool {
        words.allSatisfy { book.level($0) >= .m3 }
    }

    /// 家长页：每一级听懂了几个。
    static func report(_ world: WorldPack, book: LanguageBook) -> [(rung: Rung, done: Int, total: Int)] {
        Rung.allCases.compactMap { rung in
            let all = keys(rung, in: world)
            return all.isEmpty ? nil : (rung, all.filter { book.level($0) >= .m3 }.count, all.count)
        }
    }

    private static func share(_ keys: [String], of level: Mastery, _ book: LanguageBook) -> Double {
        keys.isEmpty ? 1 : Double(keys.filter { book.level($0) >= level }.count) / Double(keys.count)
    }

    // MARK: 出题

    /// 下一题。三题里两题往上走，一题复习名字；这边没有可问的就换另一边。
    static func next(in world: WorldPack, book: LanguageBook, painted: [String: Painted], variant: Int) -> Quest.Question? {
        let words = pick(questions(.word, in: world, book: book, painted: painted, variant: variant), book)
        let steps = pick(Rung.allCases.dropFirst().filter { isOpen($0, in: world, book: book) }
            .flatMap { questions($0, in: world, book: book, painted: painted, variant: variant) }, book)
        return variant % 3 == 2 ? words ?? steps : steps ?? words
    }

    /// 先到期最久的，再看最不熟的，再从低的一级开始。今天答对过、还没到复习日子的不再问。
    private static func pick(_ list: [Quest.Question], _ book: LanguageBook) -> Quest.Question? {
        let ranked = list.shuffled().filter { book.isWorthAsking($0.word) }.map { q in
            (q: q, overdue: book.overdue(q.word), level: book.level(q.word).rawValue,
             rest: q.skills.map { book.level($0).rawValue }.reduce(0, +))
        }
        return ranked.min { a, b in
            if a.overdue != b.overdue { return a.overdue > b.overdue }
            if a.level != b.level { return a.level < b.level }
            if a.q.rung != b.q.rung { return a.q.rung.rawValue < b.q.rung.rawValue }
            return a.rest < b.rest
        }?.q
    }

    static func questions(_ rung: Rung, in world: WorldPack, book: LanguageBook, painted: [String: Painted],
                          variant: Int = 0) -> [Quest.Question] {
        func ask(_ phrase: String) -> String { Quest.prompt(for: phrase, variant: variant) }
        /// 只拿会了的名字来带新东西。
        func knows(_ noun: String) -> Bool { book.level(noun) >= .m3 }
        switch rung {
        case .word:
            return world.coreWords.filter { book.level($0) >= .m2 }.map {
                Quest.Question(word: $0, prompt: ask($0), targets: world.elements(for: $0), chinese: chinese($0, in: world))
            }
        case .size:
            return sizePairs(in: world).filter { knows($0.noun) }.map { s in
                let phrase = "\(s.size) \(s.noun)"
                return Quest.Question(word: size(s.size), prompt: ask(phrase), targets: s.targets, phrase: phrase, skills: [s.noun], rung: .size,
                                      chinese: (sizeNames[s.size] ?? "") + chinese(s.noun, in: world))
            }
        case .color:
            return world.coreWords.filter(knows).flatMap { noun -> [Quest.Question] in
                let same = world.elements(for: noun)
                // 没涂的是白的，所以不问白色
                return Set(same.compactMap { painted[$0]?.main }).subtracting(["white"]).sorted().compactMap { c in
                    let targets = same.filter { painted[$0]?.main == c }
                    let others = same.subtracting(targets)
                    // 要有别的同类可选，而且它们身上一点这种颜色都没有，不然点哪个都说得通
                    guard !others.isEmpty, others.allSatisfy({ painted[$0]?.used.contains(c) != true }) else { return nil }
                    let phrase = "\(c) \(noun)"
                    return Quest.Question(word: color(c), prompt: ask(phrase), targets: targets, phrase: phrase, skills: [noun], rung: .color,
                                          chinese: colorName(c) + "的" + chinese(noun, in: world))
                }
            }
        case .shape:
            return Dictionary(grouping: world.gems, by: \.shape).sorted { $0.key < $1.key }.map { s, gems in
                Quest.Question(word: shape(s), prompt: ask(s), targets: Set(gems.map(\.id)), phrase: s, rung: .shape, chinese: shapeNames[s])
            }
        case .pair:
            return Dictionary(grouping: world.gems) { "\($0.color) \($0.shape)" }.sorted { $0.key < $1.key }.map { phrase, gems in
                Quest.Question(word: pairKey, prompt: ask(phrase), targets: Set(gems.map(\.id)), phrase: phrase,
                               skills: [color(gems[0].color), shape(gems[0].shape)], rung: .pair,
                               chinese: colorName(gems[0].color) + "的" + (shapeNames[gems[0].shape] ?? ""))
            }
        case .trio:
            return world.gems.map { gem in
                Quest.Question(word: trioKey, prompt: ask(gem.phrase), targets: [gem.id], phrase: gem.phrase,
                               skills: [size(gem.size), color(gem.color), shape(gem.shape)], rung: .trio,
                               chinese: (sizeNames[gem.size] ?? "") + "的" + colorName(gem.color) + (shapeNames[gem.shape] ?? ""))
            }
        }
    }

    /// 同一种东西里一大一小（一长一短）的，才能拿来问大小。
    private static func sizePairs(in world: WorldPack) -> [(noun: String, size: String, targets: Set<String>)] {
        world.coreWords.flatMap { noun -> [(noun: String, size: String, targets: Set<String>)] in
            let same = world.elements.filter { $0.isA(noun) }
            let sizes = Set(same.compactMap(\.size))
            return sizes.sorted().compactMap { s in
                guard let other = opposites[s], sizes.contains(other) else { return nil }
                return (noun, s, Set(same.filter { $0.size == s }.map(\.id)))
            }
        }
    }

    private static func chinese(_ noun: String, in world: WorldPack) -> String {
        world.elements.first { $0.word == noun }?.chinese ?? ""
    }

    private static func colorName(_ en: String) -> String {
        PaintColor.all.last { $0.en == en }?.spokenName ?? ""
    }

    // MARK: 怎么说一个东西

    /// 平时念到一个东西时带不带大小、颜色，孩子先在玩里听熟，再拿来问。
    /// 名字还不熟时不带大小；大小没学会时一次只加一个，不和颜色挤在一起。waking：刚涂好，一定说她涂的颜色。
    static func naming(_ element: WorldPack.Element, color hex: String?, waking: Bool, book: LanguageBook) -> (size: String?, color: String?) {
        guard let s = element.size, element.also == nil, let word = element.word, book.level(word) >= .m2 else { return (nil, hex) }
        if book.level(size(s)) >= .m4 { return (s, hex) }
        return waking ? (nil, hex) : (s, nil)
    }

    /// 答题时点了别的东西，说出它是什么；问的是大小就说大小，问的是颜色就说颜色。
    static func tapped(_ element: WorldPack.Element, for question: Quest.Question?, painted: Painted?) -> String? {
        guard let word = element.word else { return element.spoken }
        if question?.rung == .size, element.also == nil, let s = element.size { return "\(s) \(word)" }
        if question?.rung == .color, let c = painted?.main { return "\(c) \(word)" }
        return word
    }
}

/// 小任务的节奏：每玩 10 分钟最多 3 题。按时间算，不按打开 App 的次数算，App 一直留在后台也会恢复。
struct TaskPace {
    static let limit = 3
    static let window: TimeInterval = 600
    private var asked: [Date] = []

    func allows(_ now: Date) -> Bool {
        asked.filter { abs(now.timeIntervalSince($0)) < Self.window }.count < Self.limit
    }

    mutating func ask(_ now: Date) {
        asked = asked.filter { abs(now.timeIntervalSince($0)) < Self.window } + [now]
    }
}
