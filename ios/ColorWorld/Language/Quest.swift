import Foundation

/// 一次语言任务（世界里的一问）或一场守护者挑战（一串问题）。和界面无关，可以单独测试。
/// 规则（SPEC 5.5、5.6）：点错不说错，只说出点的是什么，再念一遍题，并让对的东西发光（算有提示）；
/// 只看每题的第一下算不算对；挑战首次点对率 ≥ 80% 通过。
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

    let kind: Kind
    let world: String
    let questions: [Question]
    @Published private(set) var index = 0
    /// 每题第一下是否点对。
    @Published private(set) var firstTry: [Bool] = []
    private var tries = 0
    private(set) var hinted = false
    private let book: LanguageBook

    init(kind: Kind, world: String, questions: [Question], book: LanguageBook) {
        self.kind = kind
        self.world = world
        self.questions = questions
        self.book = book
    }

    var current: Question? { questions.indices.contains(index) ? questions[index] : nil }
    var isOver: Bool { index >= questions.count }
    var passed: Bool {
        guard !questions.isEmpty else { return false }
        return Double(firstTry.filter { $0 }.count) / Double(questions.count) >= Self.passShare
    }

    /// 给过提示（对的东西发光、重听不算）。
    func markHinted() { hinted = true }

    /// 孩子点了一个元素。element 是它的 id，word 是它的词。
    func answer(element: String, word: String?) -> Outcome {
        guard let q = current else { return .finished(passed: passed) }
        let correct = q.targets.contains(element)
        book.answered(q.word, correct: correct, firstTry: tries == 0, hinted: hinted, picked: correct ? nil : word,
                      inChallenge: kind == .challenge)
        if tries == 0 { firstTry.append(correct) }
        tries += 1
        guard correct else {
            hinted = true // 点错后会发光提示
            return .other(word: word)
        }
        index += 1
        tries = 0
        hinted = false
        return .correct(word: q.word)
    }

    var progressText: String { "\(min(index, questions.count))/\(questions.count)" }

    // MARK: 出题

    /// 第 1 阶梯的题：听音识物。两种问法轮着来，框架句在游戏里早就听熟了。
    static func prompt(for word: String, variant: Int) -> String {
        variant % 2 == 0 ? "Find the \(word)." : "Where is the \(word)?"
    }

    /// 守护者挑战：count 道题，掌握得最差的词先出，词不够就再轮一遍。
    static func challenge(world: WorldPack, book: LanguageBook, count: Int = 10) -> Quest {
        // 第 2 阶梯起：找魔法宝石，同时听懂大小、颜色、形状
        if !world.gems.isEmpty {
            let gems = world.gems.shuffled()
            let questions = (0..<min(count, gems.count * 2)).map { k -> Question in
                let gem = gems[k % gems.count]
                return Question(word: gem.phrase, prompt: "Find the \(gem.phrase).", targets: [gem.id])
            }
            return Quest(kind: .challenge, world: world.id, questions: questions, book: book)
        }
        let core = world.coreWords
        let order = core.sorted { book.level($0) < book.level($1) }
        var questions: [Question] = []
        var k = 0
        while questions.count < count, !order.isEmpty {
            let word = order[k % order.count]
            questions.append(Question(word: word, prompt: prompt(for: word, variant: k), targets: world.elements(for: word)))
            k += 1
        }
        return Quest(kind: .challenge, world: world.id, questions: questions, book: book)
    }

    /// 世界里的一个小任务：挑最该复习的词。没有听过的词就不出。
    static func task(world: WorldPack, book: LanguageBook, variant: Int) -> Quest? {
        guard let word = book.mostDue(among: world.coreWords).first else { return nil }
        let q = Question(word: word, prompt: prompt(for: word, variant: variant), targets: world.elements(for: word))
        return Quest(kind: .task, world: world.id, questions: [q], book: book)
    }
}

extension WorldPack {
    /// 这个世界考核的词：元素上的 word，按出现顺序去重。
    var coreWords: [String] {
        var seen = Set<String>()
        return elements.compactMap(\.word).filter { seen.insert($0).inserted }
    }

    /// 带这个词的所有元素：森林里有三棵树，点哪棵都算对。
    func elements(for word: String) -> Set<String> {
        Set(elements.filter { $0.word == word }.map(\.id))
    }
}
