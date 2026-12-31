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
            /// 接在正在说的后面。
            case add
            /// 慢慢再说一遍；接着补一句中文。
            case slowly, chinese
            /// 气泡里出小图、让 ids 发光、小手指着 ids。
            case picture, glow, finger
            /// 答对的那一声；收起来。
            case right, over
            /// 门长出来、一颗星星亮了、门打开了；穿过门去 ids 那个世界。
            case door, lit, open, pass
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
    private let teacher: Teacher
    private var book: LanguageBook { teacher.book }
    private var help: ChineseHelp { teacher.help }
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

    init(_ pack: WorldPack, teacher: Teacher, life: Life) {
        (self.pack, self.teacher, self.life) = (pack, teacher, life)
        life.door?.onLit = { [weak self] in self?.shows.append(Show(kind: .lit)) }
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
            // 没人理就悄悄收起；帮大家回家的多等一会儿，门还在，再点就重新来
            if quest?.kind == .challenge ? time - lastTouch > 90 : Turns.isIgnored(isPlay: quest?.current?.play != nil, quiet: time - lastTouch) { close() }
        } else if isDoorMoment || isPassing || checkDoor() {
        } else if time >= offerAt, !isBusy, !life.isInCeremony {
            offerAt = time + .random(in: 60...90)
            guard pace.allows(Date()) else { return }
            // 要演的那几只正忙着：过几秒再请，请了十次还不行就问别的
            if offer(from: book, acts: tries < 10) == .busy {
                tries += 1
                offerAt = time + 3
            } else { tries = 0 }
        }
    }

    /// 出一题。from 是记在哪本学习记录里；试玩用一本用完就扔的。
    @discardableResult
    private func offer(from book: LanguageBook, acts: Bool = true) -> Offer {
        // 喂食、店里的还没搬过来，先不报有什么吃的，轮到店里就换成找一找
        let here = acts ? Ladder.Here(actors: life.acting.free, awake: life.awake) : .nobody
        var next = Quest.task(world: pack, book: book, painted: painted, here: here, variant: variant)
        switch next?.current?.play {
        case .buy, .seek, .give: next = Quest.task(world: pack, book: book, painted: painted, variant: variant)
        case .act, nil: break
        }
        guard let q = next, q.current?.usesGems == false else { return .nothing }
        if case .act(let id, let who) = q.current?.play {
            guard let command = Command.shown.first(where: { $0.id == id }), life.acting.begin(command, by: who, awake: life.awake) else { return .busy }
            life.overview()
        }
        variant += 1
        pace.ask(Date())
        quest = q
        mark += 1
        ask()
        startHelp()
        return .asked
    }

    private enum Offer { case asked, nothing, busy }
    private var tries = 0

    // MARK: 点到了做个动作

    private var taps = 0
    private var lastAct: String?

    /// 每点三次涂好的小动物，有一次它做个动作，说出在做什么："Jump!" 听熟了就说 "I'm jumping!"。
    /// 动作词这样听熟了，之后才拿来问 "Who is jumping?"（Ladder.acts）。一次只带一个新的。
    func acts(_ id: String) -> Bool {
        guard quest == nil, !life.isInCeremony, let element = pack.element(id), element.kind == .actor, life.awake.contains(id) else { return false }
        taps += 1
        guard taps % 3 == 2, let command = nextAct(for: element), life.acting.show(command, by: id) else { return false }
        lastAct = command.id
        let line = command.telling(heard: book.words[command.key]?.heard ?? 0)
        let said = teacher.say(line.en, line.told(by: element.chinese), word: command.key, again: false, waits: false)
        shows.append(Show(kind: .add, en: said.en, zh: said.zh))
        book.heard(command.key, in: "tap")
        return true
    }

    private func nextAct(for element: WorldPack.Element) -> Command? {
        let ways = pack.elements.filter { $0.kind == .actor && life.awake.contains($0.id) }.map(\.behavior)
        let all = Command.all.filter { c in c.doing != nil && ways.contains { c.fits($0) } }
        let heard = Dictionary(uniqueKeysWithValues: all.map { ($0.id, book.words[$0.key]?.heard ?? 0) })
        return TalkPlan.next(for: element.behavior, open: TalkPlan.open(all, turns: heard, enough: Ladder.familiar), turns: heard, last: lastAct)
    }

    /// 自动试玩用：当作名字都听熟了，马上出一题。
    func tryNow() {
        guard quest == nil else { return }
        offer(from: Self.known(pack))
    }

    /// 检查用：一直换到出一道看动作的。
    func tryAct() {
        for _ in 0..<12 where quest == nil {
            offer(from: Self.known(pack))
            if case .act = quest?.current?.play { return }
            close()
            shows = []
        }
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
        for id in q.lights.sorted() {
            if q.play != nil { life.praise(id) } else { life.tapped(id) }
        }
        shows.append(Show(kind: .glow, ids: q.lights.sorted()))
    }

    /// 算对的有好几个时拿哪个做提示：问树就给树，不给苹果树；再挑涂过的。
    private func example(of q: Quest.Question) -> String? {
        func rank(_ id: String) -> Int { (pack.element(id)?.also == nil ? 0 : 2) + (life.awake.contains(id) ? 0 : 1) }
        return q.lights.sorted().min { rank($0) < rank($1) }
    }

    /// 点到一样东西。正问着的时候返回 true：这一下算回答，不进画板。
    func tapped(_ id: String) -> Bool {
        guard let q = quest else { return isPassing }
        lastTouch = time
        guard let element = pack.element(id) else { return true }
        life.tapped(id)
        guard isAsking, let asked = q.current else { return true }
        let colors = painted[id].flatMap { life.awake.contains(id) ? $0 : nil }
        let index = q.index
        switch q.answer(element: id, word: Ladder.tapped(element, for: asked, painted: colors)) {
        case .correct:
            shows.append(Show(kind: .right))
            shows.append(Show(kind: .say, en: "Yes! " + asked.cheer, symbols: ["star.fill"], ids: [id]))
            isAsking = false
            mark += 1
            guard q.kind == .challenge else {
                after(2.6) { [weak self] in self?.close() }
                return true
            }
            life.bringHome(id, index: index, of: q.questions.count)
            if q.isOver { finish(q) } else { askNext(after: 2.2) }
        case .other(let word):
            // 不说错：只说她点的是什么，再念一遍题，让对的东西发光
            shows.append(Show(kind: .say, en: word.map(Count.thats) ?? "Hmm!", ids: [id]))
            after(1.5) { [weak self] in
                guard let self, let now = self.quest?.current else { return }
                self.shows.append(Show(kind: .say, en: now.prompt, zh: self.quest?.kind == .task ? now.chinese : nil, symbols: now.askSymbols, isAsk: true))
                self.nudge(now)
            }
        case .finished: close()
        }
        return true
    }

    func close() {
        guard quest != nil else { return }
        if quest?.kind == .challenge { life.door?.close() }
        quest = nil
        life.acting.end()
        isAsking = false
        mark += 1
        later = []
        offerAt = time + .random(in: 60...90)
        shows.append(Show(kind: .over))
    }

    // MARK: 守护者的门

    /// 门正长出来、正请她点门。
    private var isDoorMoment = false
    /// 都找回来了，门正打开。
    private var isPassing = false
    private var nextDoorLook: Double = 3
    /// 自动试玩、截图时不要门自己冒出来。
    var hidesDoor = false

    /// 该有门了就让它出现；这一刻正长出来就返回 true。规则在 Ladder.isDoorDue。
    private func checkDoor() -> Bool {
        guard let door = life.door, !door.isShown, !hidesDoor, time >= nextDoorLook else { return false }
        nextDoorLook = time + 0.5
        let now = teacher.progress.progress
        if now.guarded.contains(pack.id) || now.isDone(pack.id) || now.attempts[pack.id, default: 0] > 0 {
            door.show(growing: false) // 进过门的，门一直留着
            return false
        }
        guard Ladder.isDoorDue(in: pack, awake: life.awake, book: book), !isBusy, !life.isInCeremony else { return false }
        isDoorMoment = true
        door.show(growing: true)
        life.watchDoor()
        shows.append(Show(kind: .door))
        shows.append(Show(kind: .say, en: "Look! A magic door!", zh: "看！魔法门出现了！", symbols: ["door.left.hand.open", "star.fill"]))
        mark += 1
        after(5) { [weak self] in
            self?.life.overview()
            self?.shows.append(Show(kind: .say, en: "Tap the door!", zh: "点一点这扇门", symbols: ["hand.tap.fill", "door.left.hand.open"]))
            self?.shows.append(Show(kind: .finger, ids: [Door.id]))
        }
        after(16) { [weak self] in
            self?.isDoorMoment = false
            self?.shows.append(Show(kind: .over))
        }
        return true
    }

    /// 点了门：帮迷路的大家回家。
    func enterDoor() {
        guard quest == nil, !isPassing, life.door?.isShown == true else { return }
        let q = Quest.challenge(world: pack, book: book)
        guard !q.isOver else { return }
        isDoorMoment = false
        teacher.progress.attempted(pack.id)
        life.door?.prepare(q.questions.count)
        quest = q
        isAsking = false
        later = []
        mark += 1
        lastTouch = time
        life.overview()
        shows.append(Show(kind: .over))
        shows.append(Show(kind: .say, en: "Oh no, they are lost! Help them come home!", zh: "大家迷路了，帮它们回家吧！", symbols: ["pawprint.fill", "arrow.right", "door.left.hand.open"]))
        askNext(after: 6.5)
    }

    private func askNext(after seconds: Double) {
        after(seconds) { [weak self] in
            self?.ask()
            self?.startHelp()
        }
    }

    /// 走完就开门。马上记下来：这时退出去，新世界也已经是她的了。
    private func finish(_ q: Quest) {
        let next = teacher.next(after: pack.id), isNew = next.map { !teacher.progress.isUnlocked($0.id) } ?? false
        teacher.progress.finished(pack.id, passed: q.passed, opening: next?.id)
        quest = nil
        isPassing = true
        after(2.4) { [weak self] in // 等最后一颗星星飞到门上
            guard let self else { return }
            self.life.watchDoor()
            self.life.door?.open()
            self.life.cheerAll()
            self.shows.append(Show(kind: .open))
            self.shows.append(Show(kind: .say, en: "You did it! The door is open!", zh: "你做到了！门打开了！", symbols: ["star.fill", "door.left.hand.open"]))
        }
        guard let next else {
            return after(8) { [weak self] in
                guard let self else { return }
                self.isPassing = false
                self.life.door?.close()
                self.life.overview()
                self.shows.append(Show(kind: .over))
            }
        }
        after(6.6) { [weak self] in self?.life.enterDoor() }
        // symbols 里有 new：这个世界是刚打开的，宇宙里当着她的面开锁
        after(7.3) { [weak self] in self?.shows.append(Show(kind: .pass, symbols: isNew ? ["new"] : [], ids: [next.id])) }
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
        var en: Set<String> = ["Hmm!", "Look! A magic door!", "Tap the door!", "Oh no, they are lost! Help them come home!", "You did it! The door is open!"]
        for k in 0..<max(1, pack.lesson.prompts.count) {
            for word in pack.coreWords {
                let said = pack.asking(word, variant: k)
                all.append(Quest.Question(word: word, prompt: said.prompt, targets: [], phrase: said.phrase))
            }
        }
        for q in all {
            en.insert(q.prompt)
            en.insert("Yes! " + q.cheer)
        }
        var slow = Set(all.map(\.phrase)), zh = Set(all.compactMap(\.chinese)).union(["看！魔法门出现了！", "点一点这扇门", "大家迷路了，帮它们回家吧！", "你做到了！门打开了！"])
        let animals = pack.elements.filter { $0.kind == .actor }
        for c in Command.all {
            guard let doing = c.doing else { continue }
            let able = animals.filter { c.fits($0.behavior) }
            for heard in [0, Ladder.familiar] where !able.isEmpty { en.insert(c.telling(heard: heard).en) }
            for one in able { zh.insert(c.telling(heard: 0).told(by: one.chinese)) }
            guard c.isShown == true, pack.lesson.rungs.contains(.act), !able.isEmpty else { continue }
            en.insert("Who is \(doing)?")
            slow.insert(doing)
            zh.insert("谁在\(c.during)？")
            for one in able { if let noun = one.word { en.insert("Yes! The \(noun) is \(doing)!") } }
        }
        for one in pack.elements {
            for rung in [Ladder.Rung.word, .size, .number] {
                let q = Quest.Question(word: "", prompt: "", targets: [], rung: rung)
                if let word = Ladder.tapped(one, for: q, painted: nil) { en.insert(Count.thats(word)) }
            }
            if pack.lesson.rungs.contains(.color), let word = one.word, !one.isMany { for c in colors { en.insert(Count.thats("\(c) \(word)")) } }
        }
        return (en, slow, zh)
    }
}
