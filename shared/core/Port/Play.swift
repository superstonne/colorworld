import Foundation

/// 世界里的小任务：隔一会儿问一句「找一找」，听不懂就一层层加帮助，点错了只说她点的是什么。
/// 出什么题、几秒后给哪层帮助都是 iPad 那份规则（Quest、Ladder），这里照着 AppModel 的 offerTask、ask、answer 把它们串起来。
/// 时间跟着世界的画面走：在画板里、退到后台时自己停下。出声和画气泡在 Kotlin 那边，一件件从 next() 拿。
@MainActor
final class Play {
    struct Show: Encodable, Equatable {
        enum Kind: String, Encodable {
            /// 打断正在说的，说一句，气泡里放 symbols 和 picture。
            case say
            /// 慢慢再说一遍；接着补一句中文。
            case slowly, chinese
            /// 气泡里出小图、让 ids 发光、小手指着 ids。
            case picture, glow, finger
            /// 答对的那一声；收起来。
            case right, over
        }
        let kind: Kind
        var en: String?
        var zh: String?
        var symbols: [String] = []
        var ids: [String] = []
        /// 这一句是题目：点气泡能再听一遍。
        var isAsk = false
    }

    private let pack: WorldPack
    private let book: LanguageBook
    private let help: ChineseHelp
    private unowned let life: Life
    private var painted: [String: Ladder.Painted] = [:]
    private var shows: [Show] = []

    private var time: Double = 0
    private var offerAt = Double.random(in: 60...90)
    private var isBusy = false
    private var pace = TaskPace()
    private var variant = 0

    private(set) var quest: Quest?
    /// 题目念出来了，点到的才算回答。
    private var isAsking = false
    private var lastTouch: Double = 0
    /// 说好过一会儿要做的。mark 是哪一题的，换题就作废。
    private var later: [(at: Double, mark: Int, work: () -> Void)] = []
    private var mark = 0

    init(_ pack: WorldPack, book: LanguageBook, help: ChineseHelp, life: Life) {
        (self.pack, self.book, self.help, self.life) = (pack, book, help, life)
    }

    func next() -> Show? { shows.isEmpty ? nil : shows.removeFirst() }

    /// 她给一样东西用了哪些颜色。main 空着是还没活过来。
    func paint(_ id: String, main: String?, used: [String]) {
        painted[id] = Ladder.Painted(main: Voice.english(main), used: Set(used.compactMap(PaintColor.find).flatMap(\.looksLike)))
    }

    /// 正在涂、正说着话、小画笔还开着：等她忙完再问。
    func busy(_ isOn: Bool) { isBusy = isOn }

    func step(_ dt: Float) {
        time += Double(dt)
        let due = later.filter { $0.at <= time }
        later.removeAll { $0.at <= time }
        for one in due where one.mark == mark { one.work() }
        if quest != nil {
            if Turns.isIgnored(isPlay: false, quiet: time - lastTouch) { close() } // 没人理就悄悄收起
        } else if time >= offerAt, !isBusy, !life.isInCeremony {
            offerAt = time + .random(in: 60...90)
            guard pace.allows(Date()) else { return }
            offer(from: book)
        }
    }

    /// 出一题。from 是记在哪本学习记录里；试玩用一本用完就扔的。
    private func offer(from book: LanguageBook) {
        guard let q = Quest.task(world: pack, book: book, painted: painted, variant: variant), q.current?.usesGems == false else { return }
        variant += 1
        pace.ask(Date())
        quest = q
        mark += 1
        ask()
        startHelp()
    }

    /// 自动试玩用：当作名字都听熟了，马上出一题。
    func tryNow() {
        guard quest == nil else { return }
        offer(from: Self.known(pack))
    }

    static func known(_ pack: WorldPack, isSolid: Bool = false) -> LanguageBook {
        let book = LanguageBook(file: nil)
        for word in pack.coreWords + pack.elements.compactMap(\.spoken) + Command.all.map(\.key) {
            for k in 0..<6 { book.heard(word, in: ["tap", "wake", "paint"][k % 3]) }
            if isSolid { book.answered(word, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
        }
        return book
    }

    /// 念题，也是「再听一遍」。
    func ask() {
        guard let quest, let q = quest.current else { return }
        isAsking = true
        lastTouch = time
        shows.append(Show(kind: .say, en: q.prompt, symbols: q.askSymbols, isAsk: true))
        for word in [q.word] + q.skills { quest.book.heard(word, in: "task") }
    }

    /// 她点气泡。
    func again() { if isAsking { ask() } }

    private func after(_ seconds: Double, _ work: @escaping () -> Void) { later.append((time + seconds, mark, work)) }

    private func startHelp() {
        guard let q = quest else { return }
        for step in q.helpPlan(chinese: help) { after(step.after) { [weak self] in self?.give(step.help) } }
    }

    private func give(_ help: Quest.Help) {
        guard let q = quest, let now = q.current else { return }
        q.give(help)
        let one = example(of: now)
        switch help {
        case .slowly: shows.append(Show(kind: .slowly, en: now.phrase))
        case .picture: shows.append(Show(kind: .picture, ids: one.map { [$0] } ?? []))
        case .chinese: shows.append(Show(kind: .chinese, zh: now.chinese))
        case .glow: nudge(now)
        case .finger:
            life.overview()
            shows.append(Show(kind: .slowly, en: now.phrase))
            shows.append(Show(kind: .finger, ids: one.map { [$0] } ?? []))
        case .none: break
        }
    }

    /// 让该找的那个动一动、亮一亮。
    private func nudge(_ q: Quest.Question) {
        for id in q.lights.sorted() { life.tapped(id) }
        shows.append(Show(kind: .glow, ids: q.lights.sorted()))
    }

    /// 算对的有好几个时拿哪个做提示：问树就给树，不给苹果树；再挑涂过的。
    private func example(of q: Quest.Question) -> String? {
        func rank(_ id: String) -> Int { (pack.element(id)?.also == nil ? 0 : 2) + (life.awake.contains(id) ? 0 : 1) }
        return q.lights.sorted().min { rank($0) < rank($1) }
    }

    /// 点到一样东西。正问着的时候返回 true：这一下算回答，不进画板。
    func tapped(_ id: String) -> Bool {
        guard let q = quest else { return false }
        lastTouch = time
        guard let element = pack.element(id) else { return true }
        life.tapped(id)
        guard isAsking, let asked = q.current else { return true }
        let colors = painted[id].flatMap { life.awake.contains(id) ? $0 : nil }
        switch q.answer(element: id, word: Ladder.tapped(element, for: asked, painted: colors)) {
        case .correct:
            shows.append(Show(kind: .right))
            shows.append(Show(kind: .say, en: "Yes! " + asked.cheer, symbols: ["star.fill"], ids: [id]))
            isAsking = false
            mark += 1
            after(2.6) { [weak self] in self?.close() }
        case .other(let word):
            // 不说错：只说她点的是什么，再念一遍题，让对的东西发光
            shows.append(Show(kind: .say, en: word.map(Count.thats) ?? "Hmm!", ids: [id]))
            after(1.5) { [weak self] in
                guard let self, let now = self.quest?.current else { return }
                self.shows.append(Show(kind: .say, en: now.prompt, zh: now.chinese, symbols: now.askSymbols, isAsk: true))
                self.nudge(now)
            }
        case .finished: close()
        }
        return true
    }

    func close() {
        guard quest != nil else { return }
        quest = nil
        isAsking = false
        mark += 1
        later = []
        offerAt = time + .random(in: 60...90)
        shows.append(Show(kind: .over))
    }

    /// 小任务里会念到的每一句，打包时带上这些录音。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, slow: Set<String>, zh: Set<String>) {
        let book = known(pack, isSolid: true), colors = Set(PaintColor.all.compactMap(\.en))
        var all: [Quest.Question] = Ladder.riddles(in: pack, book: book)
        for variant in 0..<max(2, pack.lesson.prompts.count) {
            for rung in [Ladder.Rung.word, .size, .number, .place] where rung == .word || pack.lesson.rungs.contains(rung) {
                all += Ladder.questions(rung, in: pack, book: book, painted: [:], variant: variant)
            }
            guard pack.lesson.rungs.contains(.color) else { continue }
            for noun in pack.coreWords {
                let same = pack.elements(for: noun).sorted()
                for c in colors where same.count > 1 {
                    let painted = [same[0]: Ladder.Painted(main: c, used: [c])]
                    all += Ladder.questions(.color, in: pack, book: book, painted: painted, variant: variant).filter { $0.phrase == "\(c) \(noun)" }
                }
            }
        }
        var en: Set<String> = ["Hmm!"]
        for q in all {
            en.insert(q.prompt)
            en.insert("Yes! " + q.cheer)
        }
        for one in pack.elements {
            for rung in [Ladder.Rung.word, .size, .number] {
                let q = Quest.Question(word: "", prompt: "", targets: [], rung: rung)
                if let word = Ladder.tapped(one, for: q, painted: nil) { en.insert(Count.thats(word)) }
            }
            if pack.lesson.rungs.contains(.color), let word = one.word, !one.isMany { for c in colors { en.insert(Count.thats("\(c) \(word)")) } }
        }
        return (en, Set(all.map(\.phrase)), Set(all.compactMap(\.chinese)))
    }
}
