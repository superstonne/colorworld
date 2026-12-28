import Foundation

/// 一个世界的守护者之门：什么时候出现、考什么、考几题。写在内容包 lesson 的 door 里。
struct DoorRule: Equatable, Decodable {
    enum Opens: String, Decodable {
        /// 主角都涂活了就出现：当天就有下一步，学得慢也不会卡在门外。会不会的，由后面每一级自己把关（Ladder.isOpen）。
        case heroesAwake
        /// 要考的说法都练过才出现：没练过的听不懂。
        case mastered
    }
    enum Asks: String, Decodable {
        /// 主角的名字，一个一题，正好一个个带回家。
        case heroNames
        /// 找魔法宝石，同时听懂大小、颜色、形状。
        case gems
    }
    let opens: Opens
    let asks: Asks
    /// 最多几题。
    let questions: Int
}

/// 一个世界教什么、怎么问、门怎么开，写在内容包的 lesson 里。
struct Lesson: Equatable, Decodable {
    /// 学到阶梯的哪几级，见 Ladder.Rung。写了的才会出题。
    let rungs: [Ladder.Rung]
    /// 问法，轮着用；{} 换成要找的东西，例如 "Find the {}."
    let prompts: [String]
    let door: DoorRule

    static let usualPrompts = ["Find the {}.", "Where is the {}?"]
    /// 内容包没写时：只教名字。
    static let words = Lesson(rungs: [.word], prompts: usualPrompts, door: DoorRule(opens: .heroesAwake, asks: .heroNames, questions: 10))
}

extension WorldPack {
    var doorRule: DoorRule { lesson.door }
}

/// 一次语言任务（世界里的一问）或一场守护者挑战（一串问题）。和界面无关，可以单独测试。
/// 规则（SPEC 5.5、5.6）：点错不说错，只说出点的是什么，再念一遍题，并让对的东西发光（算有提示）；
/// 只看每题的第一下算不算对。挑战走完就开门；首次点对率 ≥ 80% 另外记成「通过」，不影响开门。
@MainActor
final class Quest: ObservableObject {
    enum Kind { case task, challenge }

    struct Question: Equatable {
        /// 记掌握度用的词。
        let word: String
        /// 念出来的题目，例如 "Find the rabbit."
        let prompt: String
        /// 点到哪些元素算对。
        let targets: Set<String>
        /// 说出来的那个东西，例如 "big bird"。
        let phrase: String
        /// 没靠提示、第一下就点对时，一起算会的其他词。
        let skills: [String]
        let rung: Ladder.Rung
        /// 卡住时补的中文，没有就不补。
        let chinese: String?
        /// 要演出来的题：谁在做动作、把吃的给谁。没有就是找一找。
        let play: TaskPlay?
        /// 答对时说的整句；没写就说 "The bird!"。
        let cheer: String

        init(word: String, prompt: String, targets: Set<String>, phrase: String? = nil, skills: [String] = [],
             rung: Ladder.Rung = .word, chinese: String? = nil, play: TaskPlay? = nil, cheer: String? = nil) {
            self.word = word
            self.prompt = prompt
            self.targets = targets
            self.phrase = phrase ?? word
            self.skills = skills
            self.rung = rung
            self.chinese = chinese
            self.play = play
            self.cheer = cheer ?? "The \(phrase ?? word)!"
        }

        var give: Give? { if case .give(let give) = play { return give } else { return nil } }

        var isBuying: Bool { if case .buy = play { return true } else { return false } }

        /// 问的时候气泡里放什么。
        var askSymbols: [String] {
            switch play {
            case .give: return ["fork.knife", "arrow.right", "pawprint.fill"]
            case .buy: return ["bag.fill", "questionmark"]
            case .seek: return ["wind", "questionmark"]
            case nil, .act: return ["magnifyingglass", "questionmark"]
            }
        }

        /// 提示时世界里谁发光。听它自己说想吃什么时，该亮的是盘子里的，不是它。
        var lights: Set<String> {
            switch play {
            case nil, .buy, .seek: return targets
            case .act(_, let who): return [who]
            case .give(let give): return give.stage == .what ? [] : Set(give.who)
            }
        }

        /// 找的是魔法宝石。宝石没有画，给不出小图。
        var usesGems: Bool { [.shape, .pair, .trio].contains(rung) }
    }

    enum Outcome: Equatable {
        /// 点对了。
        case correct(word: String)
        /// 点到了别的东西：说出它是什么，再念一遍题。
        case other(word: String?)
        /// 挑战结束。
        case finished(passed: Bool)
    }

    static let passShare = 0.8

    /// 听不懂时一层层加的帮助。慢慢再说一遍不算提示，其余都算。
    enum Help: Int, Comparable {
        case none, slowly, picture, chinese, glow, finger
        static func < (a: Help, b: Help) -> Bool { a.rawValue < b.rawValue }
    }

    /// 几秒后给哪一层帮助。刚学的词马上配小图；答对过的先只听声音；会了的等得最久。
    /// 挑战是考核，小图也不会马上出来。
    /// 中文在英文说完几秒以后才补，孩子先有机会自己想；挑战里不说中文。
    static func plan(for record: WordRecord?, kind: Kind, chinese: ChineseHelp = .off) -> [(after: Double, help: Help)] {
        let steps = basePlan(for: record, kind: kind)
        guard kind == .task, chinese != .off else { return steps }
        let known = (record?.level ?? .m0) >= .m4, tried = (record?.successes ?? 0) > 0
        // 「每次都说」也留几秒只有英文：说了中文再点对算有提示，一上来就说会永远升不了级
        let wait: Double = chinese == .always ? (known ? 6 : tried ? 5 : 2) : (known ? 16 : tried ? 9 : 6)
        return (steps + [(after: wait, help: Help.chinese)]).sorted { $0.after < $1.after }
    }

    private static func basePlan(for record: WordRecord?, kind: Kind) -> [(after: Double, help: Help)] {
        let known = (record?.level ?? .m0) >= .m4, tried = (record?.successes ?? 0) > 0
        // 挑战不限时：慢慢想也算自己会，过很久还没点才给提示
        if kind == .challenge { return [(5, .slowly), (16, .picture), (22, .glow), (28, .finger)] }
        if known { return [(5, .slowly), (10, .picture), (14, .glow), (18, .finger)] }
        if tried { return [(4, .slowly), (7, .picture), (11, .glow), (15, .finger)] }
        return [(0, .picture), (4, .slowly), (8, .glow), (12, .finger)]
    }

    let kind: Kind
    let world: String
    let questions: [Question]
    @Published private(set) var index = 0
    /// 这一题已经给到哪一层帮助。
    @Published private(set) var help = Help.none
    /// 每题是不是没靠提示、第一下就点对。
    @Published private(set) var firstTry: [Bool] = []
    private var tries = 0
    private(set) var hinted = false
    /// 答得怎么样记在哪。家长试玩时是一本用完就扔的，不混进孩子的记录。
    let book: LanguageBook

    init(kind: Kind, world: String, questions: [Question], book: LanguageBook) {
        self.kind = kind
        self.world = world
        self.questions = questions
        self.book = book
    }

    /// 现在这一题几秒后给哪一层帮助。给不出来的那层直接去掉：什么都没出现，就不能算她靠了提示。
    /// isSilent：家长关了朗读，听不到要找谁，马上给图。
    func helpPlan(chinese: ChineseHelp, isSilent: Bool = false) -> [(after: Double, help: Help)] {
        guard let q = current else { return [] }
        let steps = isSilent ? [(after: 0.0, help: Help.picture), (after: 4.0, help: Help.glow), (after: 8.0, help: Help.finger)] : Self.plan(for: book.words[q.word], kind: kind, chinese: chinese)
        return steps.filter { step in
            switch step.help {
            case .picture:
                // 看谁在做动作：放出它的画就等于告诉她答案，图又说不清动作
                if case .act = q.play { return false }
                return !q.usesGems
            case .chinese: return q.chinese != nil
            default: return true
            }
        }
    }

    var current: Question? { questions.indices.contains(index) ? questions[index] : nil }
    var isOver: Bool { index >= questions.count }
    var passed: Bool {
        guard !questions.isEmpty else { return false }
        return Double(firstTry.filter { $0 }.count) / Double(questions.count) >= Self.passShare
    }

    /// 给一层帮助。出了小图、发光、伸手指以后再点对，都算有提示。
    func give(_ next: Help) {
        guard next > help else { return }
        help = next
        if next >= .picture { hinted = true }
    }

    /// 孩子点了一个元素。element 是它的 id，word 是它的词。
    func answer(element: String, word: String?) -> Outcome {
        guard let q = current else { return .finished(passed: passed) }
        let correct = q.targets.contains(element)
        book.answered(q.word, correct: correct, firstTry: tries == 0, hinted: hinted, picked: correct ? nil : word,
                      inChallenge: kind == .challenge)
        if correct, tries == 0, !hinted {
            for skill in q.skills {
                book.answered(skill, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: kind == .challenge)
            }
        }
        if tries == 0 { firstTry.append(correct && !hinted) }
        tries += 1
        guard correct else {
            hinted = true // 点错后会发光提示
            help = max(help, .glow)
            return .other(word: word)
        }
        index += 1
        tries = 0
        hinted = false
        help = .none
        return .correct(word: q.phrase)
    }

    var progressText: String { "\(min(index, questions.count))/\(questions.count)" }

    // MARK: 出题

    /// 听音识物。几种问法轮着来，框架句在游戏里早就听熟了。
    static func prompt(for word: String, variant: Int, from prompts: [String] = Lesson.usualPrompts) -> String {
        let prompt = prompts[variant % prompts.count]
        return (Count.isPair(word) ? prompt.replacingOccurrences(of: "is the {}", with: "are the {}") : prompt).replacingOccurrences(of: "{}", with: word)
    }

    /// 守护者挑战，考什么、几题在 DoorRule。考名字时先来一个最熟的开个好头，后面从最不熟的开始。
    static func challenge(world: WorldPack, book: LanguageBook) -> Quest {
        let rule = world.doorRule, count = rule.questions
        if rule.asks == .gems, !world.gems.isEmpty {
            let gems = Ladder.questions(.trio, in: world, book: book, painted: [:]).shuffled()
            let questions = (0..<min(count, gems.count * 2)).map { gems[$0 % gems.count] }
            return Quest(kind: .challenge, world: world.id, questions: questions, book: book)
        }
        let heroes = Set(world.heroes.compactMap(\.word))
        var order = world.coreWords.filter { heroes.isEmpty || heroes.contains($0) }.sorted { book.level($0) < book.level($1) }
        if let best = order.popLast() { order.insert(best, at: 0) }
        let questions = order.prefix(count).enumerated().map { k, word in
            let said = world.asking(word, variant: k)
            return Question(word: word, prompt: said.prompt, targets: world.elements(for: word), phrase: said.phrase)
        }
        return Quest(kind: .challenge, world: world.id, questions: questions, book: book)
    }

    /// 世界里的一个小任务，按语言阶梯挑，见 Ladder。没学熟的名字不问：至少在两种情境里听过 3 次。
    static func task(world: WorldPack, book: LanguageBook, painted: [String: Ladder.Painted] = [:],
                     here: Ladder.Here = .nobody, variant: Int) -> Quest? {
        guard let q = Ladder.next(in: world, book: book, painted: painted, here: here, variant: variant) else { return nil }
        return Quest(kind: .task, world: world.id, questions: [q], book: book)
    }
}

extension WorldPack {
    /// 这个世界考核的词：元素上的 word，按出现顺序去重。
    var coreWords: [String] {
        var seen = Set<String>()
        return elements.compactMap(\.word).filter { seen.insert($0).inserted }
    }

    /// 带这个词的所有元素：森林里有三棵树，点哪棵都算对；苹果树也是树。
    func elements(for word: String) -> Set<String> {
        Set(elements.filter { $0.isA(word) }.map(\.id))
    }
}
