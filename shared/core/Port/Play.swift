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
            /// 小动物许愿：ids 那只头上冒出泡泡；去画（ticket 里写着画什么）；收起来；吃的落地弹一下；咬一口；叫一声。
            case wish, paint, unwish, bounce, bite, call
            /// 喂食：摆出盘子（ids 是吃的，symbols 是她画过的那张在哪个愿望里，没画过是空的）；拿起 ids；ids 那样发亮；吃了一口。
            case tray, pick, light, chew
            /// 随便画的白纸按钮：ids 不空是摆出来，空着是收起来。
            case blank
            /// 小故事：开始演 ids 那个，空着是散场了；ids 那只小声叫一下。
            case story, greet
            /// 每天的惊喜（Gifts.swift）：只说一句，不出气泡；ids[0] 那一格摆上 ticket 那张画、最长一边 ids[1] 米；那一格空了；一声响；ids 那里撒一把彩点。
            case speak, toy, untoy, chime, sparkle
            /// ids 那只头上想起 ticket 那张画；收起来；信里是 ticket 那张画，ids 写的；收起来。
            case think, unthink, card, uncard
            /// 开口说、教小熊（Talking.swift）：台上变成 scene 那样，空着是收场了；右下角摆 ids 那几个按钮；开麦克风，ids 是可能说的词；关掉；别说了。
            case talk, offer, listen, unlisten, hush
            /// 穿衣服（Wearing.swift）：先读好 ids（谁、"衣服:哪一版"）；ids 第一个是谁，身上就穿后面这几件，symbols 是占着哪几类；
            /// 衣柜打开，ids 是哪件、身上那一版、摆着的几版，空着是收起来。
            case load, wear, rack
            /// 种菜（Farm.swift）：翻好的土，ids 是几个压扁的圆球，每个六个数（位置、三个方向多大）；摆出 ids 这几样种子，空着是收起来。
            case till, seeds
            /// 小玩法（Games.swift）：她点开了一样，说着的名字、亮着的小画笔收起来；一声响，ids 是频率、几秒、多响、滑到哪；下面那一排变成 tray，空着是收起来。
            case started, tone, shelf
        }
        let kind: Kind
        var en: String?
        var zh: String?
        var symbols: [String] = []
        var ids: [String] = []
        /// 这一句是题目：点气泡能再听一遍。
        var isAsk = false
        var ticket: Ticket?
        var scene: Talking.Scene?
        /// 气泡里放哪张画（Stage.swift 的 CGImage）。
        var picture: String?
        var tray: AppModel.Tray?
    }
    /// 一个愿：画在 worlds/_wishes/<世界>/<id>。kind 是 food、color、surprise；color 是想要的颜色。惊喜里另有用法，见 Gifts.ticket。
    struct Ticket: Encodable, Equatable { let id: String, kind: String, word: String?, color: String? }

    private let pack: WorldPack
    /// 晚上小动物一只只睡着（iPad 的 Days/DayBedtime.swift，原样共用）。
    private let bedtime: DayBedtime
    private var isWindingDown: Bool { bedtime.isOn }
    /// 大家都睡了。
    private var isNight = false
    /// 每天的惊喜；它正演着、就要来了，别的先等等。
    private(set) var gifts: Gifts?
    private var isGifting: Bool { gifts?.isHolding ?? false || isTalking || wearing.isBusy || isFarming || isGaming }
    /// 开口说、教小熊。
    let talking: Talking
    /// 正和小动物聊天，或者马上要聊。
    private var isChatting: Bool { games?.buddy.isActive ?? false }
    private var isTalking: Bool { talking.isActive || isChatting }
    /// 穿衣服。
    let wearing: Wearing
    /// 种菜；没有菜地的世界没有。
    private(set) var farm: Farm?
    private var isFarming: Bool { farm?.isBusy ?? false }
    /// 水果宴、喷泉、小故事帮忙这些她点开的小玩法。
    private(set) var games: AppModel!
    private var isGaming: Bool { games.isPlaying }
    /// 小玩法以外，现在有哪些事占着。
    var turns: Turns.Busy {
        var now: Turns.Busy = []
        func add(_ one: Turns.Busy, _ isOn: Bool) { if isOn { now.insert(one) } }
        add(.passage, isDoorMoment || isPassing)
        add(.awakening, life.isInCeremony)
        add(.quest, quest != nil)
        add(.talk, isTalking)
        add(.wish, wish != nil || life.wishes.isActive)
        add(.day, gifts?.isBusy == true)
        add(.dayNext, gifts?.isHolding == true)
        add(.bedtime, isWindingDown)
        add(.story, life.stories.isPlaying)
        add(.wear, wearing.isBusy)
        add(.garden, isFarming)
        return now
    }
    func mainColor(of id: String) -> String? { mains[id] }
    private let teacher: Teacher
    private var book: LanguageBook { teacher.book }
    private var help: ChineseHelp { teacher.help }
    private unowned let life: Life
    private var painted: [String: Ladder.Painted] = [:]
    /// 每样用得最多的颜色，念名字用。
    private var mains: [String: String] = [:]
    private var shows: [Show] = []

    private var time: Double = 0
    private var offerAt = Double.random(in: 60...90)
    private var isBusy = false
    /// 会不会来许愿；自动试玩别的玩法时先不来。
    var wishesCome = true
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
        var post: (Show) -> Void = { _ in }
        talking = Talking(pack, teacher: teacher, life: life) { post($0) }
        wearing = Wearing(pack, teacher: teacher, life: life) { post($0) }
        bedtime = DayBedtime(world: life.acting.world, grace: DayContent.bundled?.bedtime.grace ?? 6)
        bedtime.onSleepy = { [weak self] who in self?.tell(DayGift.sleepy, as: who, symbols: ["moon.fill"]) }
        bedtime.onNight = { [weak self] in
            self?.isNight = true
            self?.tell(DayGift.night, as: "", symbols: ["moon.stars.fill"])
        }
        post = { [weak self] in self?.shows.append($0) }
        wearing.paint = { [weak self] in self?.mains[$0] }
        talking.paint = { [weak self] id in
            guard let self, let hex = self.mains[id], let one = self.painted[id], let en = one.main else { return nil }
            return (hex, en, one.used)
        }
        gifts = DayContent.bundled.map { Gifts(pack, teacher: teacher, life: life, content: $0) { [weak self] in self?.shows.append($0) } }
        farm = Farm(pack, teacher: teacher, life: life) { [weak self] in self?.shows.append($0) }
        games = AppModel(pack, teacher: teacher, play: self, world: life.acting.world) { [weak self] in self?.shows.append($0) }
        life.wishes.onEvent = { [weak self] in self?.heard($0) }
        life.door?.onLit = { [weak self] in self?.shows.append(Show(kind: .lit)) }
        let stories = life.stories
        life.acting.world.relay.play = { [weak self] id, _, _ in self?.shows.append(Show(kind: .greet, ids: [id])) }
        stories.mayStart = { [weak self] in self.map { $0.quest == nil && !$0.isDoorMoment && !$0.isPassing && !$0.isWindingDown && !$0.isGifting } ?? false }
        stories.isWishWaiting = { [weak self] in
            guard let self else { return false }
            return self.hasWishers && !self.isGifting && self.quest == nil && !self.isDoorMoment && !self.isPassing && !self.isBusy && !self.life.isInCeremony && self.life.acting.cast.isEmpty
        }
        // 挑战要用所有动物，马上散
        stories.isSomeoneWaiting = { [weak self] in self?.quest?.kind == .challenge ? .now : .no }
    }

    func next() -> Show? { shows.isEmpty ? nil : shows.removeFirst() }

    /// 她给一样东西用了哪些颜色。main 空着是还没活过来。
    func paint(_ id: String, main: String?, used: [String]) {
        mains[id] = main
        painted[id] = Ladder.Painted(main: Voice.english(main), used: Set(used.compactMap(PaintColor.find).flatMap(\.looksLike)))
    }

    /// 正在涂、正说着话、小画笔还开着：等她忙完再问。
    func busy(_ isOn: Bool) { isBusy = isOn }

    /// 上一帧正演着哪个小故事，换了就说一声。
    private var story: StoryPlan.Kind?
    /// 自动试玩用：下一个演第几个。
    private var nextStory = 0
    /// 正一个个从头试演：不许愿、不出题，让它们演完整。
    var isRehearsing = false

    /// 家长区的开关；没开的时候小动物不自己演。
    func tellsStories(_ isOn: Bool) { life.stories.isOn = isOn }

    /// 自动试玩用：从头到尾每个故事演一遍，正演着就等着。
    func tryStory() {
        isRehearsing = true
        let kinds = life.stories.kinds
        guard quest == nil, nextStory < kinds.count, life.stories.start(kinds[nextStory]) else { return }
        nextStory += 1
    }

    func step(_ dt: Float) {
        time += Double(dt)
        if isRehearsing { offerAt = time + 60 }
        if story != life.stories.now {
            story = life.stories.now
            shows.append(Show(kind: .story, ids: story.map { [$0.rawValue] } ?? []))
        }
        games.update()
        let isGaming = self.isGaming, isOnStage = quest != nil || isDoorMoment || isPassing || life.isInCeremony || life.wishes.isActive || isGaming
        if !life.hours.isBedtime { isNight = false }
        gifts?.update(min(max(dt, 0), 0.1), isFree: !isTalking && !wearing.isBusy && !isFarming && !isGaming && !isBusy && !life.stories.isPlaying && life.acting.cast.isEmpty && !isRehearsing, mustStop: isOnStage, isWindingDown: isWindingDown, isNight: isNight)
        talking.update(min(max(dt, 0), 0.1), isFree: gifts?.isHolding != true && !isChatting && !wearing.isBusy && !isFarming && !isOnStage && !isBusy && !isWindingDown && !isRehearsing && !life.stories.isPlaying && life.acting.cast.isEmpty,
                       mustStop: isOnStage || isChatting || gifts?.isBusy == true || wearing.isBusy || isFarming)
        // 小画笔亮着没关系，说着话要等（Wearing 自己等）
        wearing.update(min(max(dt, 0), 0.1), isFree: gifts?.isHolding != true && !isTalking && !isFarming && !isOnStage && !isWindingDown && !isRehearsing && life.acting.cast.isEmpty, mustStop: isOnStage || gifts?.isBusy == true)
        farm?.update(min(max(dt, 0), 0.1), mustStop: isOnStage || gifts?.isBusy == true || isTalking || wearing.isBusy)
        life.wishes.update(min(max(dt, 0), 0.1), isFree: wishesCome && !isGifting && quest == nil && !isDoorMoment && !isPassing && !isBusy && !life.isInCeremony && life.acting.cast.isEmpty && !life.stories.isPlaying)
        bedtime.update(dt: min(max(dt, 0), 0.1), isDue: life.hours.isBedtime && !isRehearsing, isFree: gifts?.isBusy != true && !isTalking && !wearing.isBusy && !isFarming && !isGaming && quest == nil && !isDoorMoment && !isPassing && !isBusy && !life.isInCeremony && !life.wishes.isActive && life.acting.cast.isEmpty, now: Hours.preview == .night)
        let due = later.filter { $0.at <= time }
        later.removeAll { $0.at <= time }
        for one in due where one.mark == mark { one.work() }
        if quest != nil {
            // 没人理就悄悄收起；帮大家回家的多等一会儿，门还在，再点就重新来
            if quest?.kind == .challenge ? time - lastTouch > 90 : Turns.isIgnored(isPlay: quest?.current?.play != nil, quiet: time - lastTouch) { close() }
        } else if isDoorMoment || isPassing || (!life.wishes.isActive && checkDoor()) {
        } else if life.wishes.isActive {
            offerAt = max(offerAt, time + 15)
        } else if time >= offerAt, !isBusy, !isGifting, !life.isInCeremony, !isWindingDown {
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
        life.stories.isTaskWaiting = false
        // 轮到要演的题，可是正演着小故事：让它早点散场，过几秒再来
        if acts, life.stories.isPlaying, Ladder.isPlayTurn(variant, in: pack) {
            life.stories.isTaskWaiting = true
            return .busy
        }
        // 店里的还没搬过来，轮到就换成找一找
        let here = acts ? Ladder.Here(actors: life.acting.free, foods: Food.all.map(\.word), awake: life.awake) : .nobody
        var next = Quest.task(world: pack, book: book, painted: painted, here: here, variant: variant)
        switch next?.current?.play {
        case .buy, .seek: next = Quest.task(world: pack, book: book, painted: painted, variant: variant)
        case .act, .give, nil: break
        }
        guard let q = next, q.current?.usesGems == false else { return .nothing }
        if case .act(let id, let who) = q.current?.play {
            guard let command = Command.shown.first(where: { $0.id == id }), life.acting.begin(command, by: who, awake: life.awake) else { return .busy }
            life.overview()
        }
        if let give = q.current?.give {
            guard life.acting.gather(give.stage == .what ? give.who.first : nil) else { return .busy }
            life.overview()
            let drawn = teacher.wishes.all(in: pack.id).filter { $0.granted != nil }
            shows.append(Show(kind: .tray, symbols: give.tray.map { food in drawn.first { $0.word == food }?.id ?? "" }, ids: give.tray))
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
        // 家长打开了聊天：点它就开始聊
        if quest == nil, !isFarming, life.awake.contains(id), let element = pack.element(id), games.buddy.start(element, in: life.acting.world) { return true }
        guard quest == nil, gifts?.isBusy != true, !isTalking, !wearing.isBusy, !isFarming, !isGaming, !life.isInCeremony, !life.wishes.isActive, let element = pack.element(id), element.kind == .actor, life.awake.contains(id) else { return false }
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
        guard quest == nil, !life.wishes.isActive else { return }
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

    /// 自动试玩用：马上喂一次。
    func tryFeed() {
        let book = Self.known(pack)
        for food in Food.all { for _ in 0..<3 { book.heard(food.word, in: "wish"); book.heard(food.word, in: "tap") } }
        for _ in 0..<12 where quest == nil {
            offer(from: book)
            if quest?.current?.give != nil { return }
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
        // 想吃东西的自己开口：叫一声、动一动，气泡里是它
        let asker = q.give.flatMap { $0.stage == .what ? $0.who.first : nil }
        if let asker {
            shows.append(Show(kind: .call, ids: [asker]))
            life.tapped(asker)
        }
        shows.append(Show(kind: .say, en: q.prompt, symbols: q.askSymbols, ids: asker.map { [$0] } ?? [], isAsk: true))
        for word in [q.word] + q.skills { quest.book.heard(word, in: "task") }
    }

    /// 她点气泡。
    func again() { if isAsking { ask() } }

    private func after(_ seconds: Double, _ work: @escaping () -> Void) { later.append((time + seconds, mark, work)) }

    private func startHelp() {
        guard let q = quest else { return }
        for step in q.helpPlan(chinese: help, isSilent: teacher.isSilent) { after(step.after) { [weak self] in self?.give(step.help) } }
    }

    private func give(_ help: Quest.Help) {
        guard let q = quest, let now = q.current else { return }
        q.give(help)
        let one = example(of: now)
        switch help {
        case .slowly: shows.append(Show(kind: .slowly, en: now.phrase))
        case .picture where now.give.map { $0.stage != .who } == true: shows.append(Show(kind: .light, ids: now.give.map { [$0.food] } ?? []))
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
        guard let q = quest else {
            if games.buddy.tapped(id) { return true }
            farm?.tapped(id)
            // 菜地里正忙着：点到别的只弹一下、念名字，不会跑去画别的
            if isFarming {
                if farm?.isGuest(id) != true, let element = pack.element(id) { greet(element) }
                return true
            }
            if talking.isActive { return talking.tapped(id) }
            if gifts?.isBusy != true, !wearing.isBusy, let element = pack.element(id), games.tapped(element) { return true }
            if isWishing, life.wishes.who == id {
                acceptWish()
                return true
            }
            if life.wishes.isDelivering { life.praise(id) } // 乌云来了到吃完：这时不进画板
            return isPassing || life.wishes.isDelivering
        }
        lastTouch = time
        guard let element = pack.element(id) else { return true }
        if let give = q.current?.give {
            tapped(element, give)
            return true
        }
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

    // MARK: 喂食（照着 AppModel 的「喂食」一段；盘子在 Kotlin 的 TrayView）

    /// 拿在手里的，等她点小动物。
    private var picked: String?

    /// 正拖着吃的：别当成没人理。
    func holdsFood() { lastTouch = time }

    /// 点了盘子里的一样：它自己说想吃什么时，点一下就给它；别的时候先拿着，等她点小动物。
    func pick(_ food: String) {
        guard isAsking, let give = quest?.current?.give else { return }
        lastTouch = time
        if give.stage == .what, let who = give.who.first { return feed(food, to: who) }
        picked = food
        shows.append(Show(kind: .pick, ids: [food]))
    }

    /// 拖到 who 身上松手。说想吃的只有一只，拖到旁边那只身上也是给它的。
    func drop(_ food: String, on who: String) {
        guard isAsking, let give = quest?.current?.give, life.awake.contains(who) else { return }
        lastTouch = time
        feed(food, to: give.stage == .what ? give.who.first ?? who : who)
    }

    /// 喂食时点了世界里的东西：拿着吃的点小动物就是喂它；没拿就只念名字。
    private func tapped(_ element: WorldPack.Element, _ give: Give) {
        if element.kind == .actor, life.awake.contains(element.id), let food = picked ?? (give.tray.count == 1 ? give.tray.first : nil) { return feed(food, to: element.id) }
        greet(element)
    }

    /// 动一下，念名字。
    private func greet(_ element: WorldPack.Element) {
        life.tapped(element.id)
        guard let said = teacher.name(element.id, in: pack.id, color: mains[element.id], waking: false, again: false) else { return }
        shows.append(Show(kind: .add, en: said.en, zh: said.isLater ? nil : said.zh))
    }

    private func feed(_ food: String, to who: String) {
        guard isAsking, let q = quest, let now = q.current, let give = now.give, let element = pack.element(who) else { return }
        let zh = Food.find(food)?.zh ?? food
        picked = nil
        isAsking = false
        mark += 1 // 帮助先停，不打断它道谢
        life.tapped(who)
        shows.append(Show(kind: .chew, ids: [who]))
        switch q.answer(element: give.answer(food, to: who), word: food) {
        case .correct:
            shows.append(Show(kind: .right))
            shows.append(Show(kind: .say, en: "Yes! " + now.cheer, symbols: ["star.fill"], ids: [who]))
            let thanks = Wish(world: pack.id, who: who, kind: .food, word: food).thanks
            let said = teacher.say(thanks.en, thanks.told(by: element.chinese), word: thanks.key, again: false, waits: false)
            shows.append(Show(kind: .add, en: said.en, zh: said.zh))
            after(4.2) { [weak self] in self?.close() }
        case .other:
            // 喂给谁都吃得高兴，只说出它拿到的是什么；过一会儿再说一遍要什么
            let said = teacher.say(Self.mine(food), "\(element.chinese)吃到了\(zh)！", word: food, again: false, waits: false)
            shows.append(Show(kind: .say, en: said.en, zh: said.zh, symbols: ["heart.fill"], ids: [who]))
            after(4) { [weak self] in
                guard let self, let now = self.quest?.current else { return }
                self.isAsking = true
                self.lastTouch = self.time
                self.shows.append(Show(kind: .say, en: now.prompt, zh: now.chinese, symbols: now.askSymbols, ids: give.stage == .what ? give.who : [], isAsk: true))
                self.nudge(now)
                self.startHelp()
            }
        case .finished: close()
        }
    }

    private static func mine(_ food: String) -> String { "\(Voice.article(food).capitalizedFirst) for me! Yummy!" }

    // MARK: 点了空地

    /// 叫最近的小动物过来。台上有别的事、没有谁过得去就返回 false。
    func call(to finger: SIMD2<Float>) -> Bool {
        guard quest == nil, gifts?.isBusy != true, !isTalking, !wearing.isBusy, !isFarming, !isGaming, !isPassing, !isDoorMoment, !life.isInCeremony, !life.wishes.isActive else { return false }
        return life.call(to: finger) { [weak self] who in
            guard let self, self.quest == nil, !self.life.wishes.isActive, let zh = self.pack.element(who)?.chinese, let here = TalkContent.bundled?.here.filled(["zh": zh]) else { return }
            let said = self.teacher.say(here.en, here.told ?? here.zh, word: here.en, again: false, waits: false)
            self.shows.append(Show(kind: .add, en: said.en, zh: said.zh))
        }
    }

    func close() {
        guard quest != nil else { return }
        picked = nil
        if quest?.kind == .challenge { life.door?.close() }
        quest = nil
        life.acting.end()
        isAsking = false
        mark += 1
        later = []
        offerAt = time + .random(in: 60...90)
        shows.append(Show(kind: .over))
    }

    // MARK: 许愿（照着 AppModel 的「小动物许愿」一段）

    private(set) var wish: Wish?
    /// 泡泡冒出来了，等她点。
    private var isWishing = false
    private var wishColor: String?

    /// 有谁能许愿：主角涂好几个以后才开始，刚来时先涂色。
    private var hasWishers: Bool { !isRehearsing && !isWindingDown && !life.walkers.isEmpty && pack.heroIDs.filter(life.awake.contains).count >= min(4, pack.heroIDs.count) }

    private func offerWish() {
        guard hasWishers else { return }
        let walkers = life.walkers
        var next = teacher.wishes.pending(in: pack.id).flatMap { walkers.contains($0.who) ? $0 : nil }
        if next == nil {
            next = Wish.next(in: pack.id, words: pack.coreWords, walkers: walkers, past: teacher.wishes.all(in: pack.id), rested: { book.rested($0) }) { painted[$0]?.main }
            if let next { teacher.wishes.add(next) }
        }
        guard let next else { return }
        wish = next
        life.wishes.begin(next.who)
    }

    private func ticket(_ wish: Wish) -> Ticket { Ticket(id: wish.id, kind: wish.kind.rawValue, word: wish.word, color: wish.tint?.hex) }

    private func tell(_ line: Wish.Line, as who: String, symbols: [String]) {
        let said = teacher.say(line.en, line.told(by: pack.element(who)?.chinese ?? ""), word: line.key, again: false, waits: false)
        shows.append(Show(kind: .say, en: said.en, zh: said.zh, symbols: symbols))
    }

    private func heard(_ event: WishStage.Event) {
        switch event {
        case .ready: offerWish()
        case .asks:
            guard let wish else { return }
            shows.append(Show(kind: .call, ids: [wish.who]))
            let whole = wish.frame.map { Ladder.canHearSentence(with: wish.key.map { [$0] } ?? [], frame: $0, in: pack, book: book) } ?? true
            let isNew = wish.frame.map { !Ladder.knowsFrame($0, book: book) } ?? false
            tell(wish.asking(knows: whole, newFrame: isNew), as: wish.who, symbols: wish.symbols)
            if whole, let frame = wish.frame { book.heard(frame, in: "wish") }
            if let key = wish.key { book.heard(key, in: "wish") }
            isWishing = true
            shows.append(Show(kind: .wish, ids: [wish.who], ticket: ticket(wish)))
        case .ignored, .over: clearWish()
        case .bounce: shows.append(Show(kind: .bounce))
        case .bite: shows.append(Show(kind: .bite))
        case .landed:
            guard let wish else { return }
            if let word = wish.word {
                let said = teacher.say(Voice.describe(word: word, color: wishColor), Voice.describeChinese(name: Food.find(word)?.zh ?? word, color: wishColor),
                                       word: word, again: false, waits: false)
                shows.append(Show(kind: .say, en: said.en, zh: said.zh))
                book.heard(word, in: "paint")
            } else { shows.append(Show(kind: .say, en: "Wow!", symbols: ["star.fill"])) }
        case .thanks:
            guard let wish else { return }
            shows.append(Show(kind: .call, ids: [wish.who]))
            tell(wish.thanks, as: wish.who, symbols: ["heart.fill"])
        }
    }

    /// 点了泡泡，或者点了它自己：去画。
    func acceptWish() {
        guard isWishing, let wish else { return }
        isWishing = false
        if wish.kind == .color { teacher.wishes.keep(for: wish) }
        life.wishes.startPainting()
        shows.append(Show(kind: .unwish))
        shows.append(Show(kind: .paint, ids: [wish.who], ticket: ticket(wish)))
    }

    /// 没画完就回来：泡泡还在，接着等。
    func keepWish() {
        guard let wish, life.wishes.phase == .painting else { return }
        life.wishes.keepWaiting()
        isWishing = true
        shows.append(Show(kind: .wish, ids: [wish.who], ticket: ticket(wish)))
    }

    /// 画好了。color 是用得最多的颜色。吃的交给乌云；换颜色的道谢。
    func serve(color: String?) {
        guard let wish, life.wishes.phase == .painting else { return }
        teacher.wishes.grant(wish)
        wishColor = color
        guard wish.kind == .color else { return life.wishes.deliver() }
        after(3.2) { [weak self] in
            guard let self, self.wish?.id == wish.id else { return }
            self.tell(wish.thanks, as: wish.who, symbols: ["heart.fill"])
            self.life.tapped(wish.who)
        }
        after(6.7) { [weak self] in
            guard let self, self.wish?.id == wish.id else { return }
            self.life.wishes.end()
            self.clearWish()
        }
    }

    /// 去涂别的、去推门了：愿望先放下，下次还是它。
    func dropWish() {
        games.buddy.cancel()
        gifts?.interrupt()
        talking.cancel()
        wearing.stop()
        wearing.closeRack()
        farm?.stop()
        games.stop()
        guard wish != nil, !life.wishes.isDelivering else { return }
        life.wishes.end(rest: WishStage.ignoredGap)
        clearWish()
    }

    /// 家长想先看一遍：台上的先收起来，马上来一个惊喜。
    func rehearseGift() {
        close()
        dropWish()
        gifts?.rehearse()
    }

    /// 点到了惊喜里第 slot 格的那件；返回 true 就是这里办了。
    func tappedGift(_ slot: Int) -> Bool {
        guard let gifts else { return false }
        let can = quest == nil && !isPassing && !life.isInCeremony && !life.wishes.isDelivering && !isFarming && !isGaming
        if can, life.wishes.isActive || isTalking || wearing.isBusy { dropWish() }
        return gifts.tapped(slot, canPlay: can)
    }

    /// 点到了菜地里第 slot 格的那件。台上是别人的事就只动一下。
    func tappedFarm(_ slot: Int) -> Bool {
        guard let farm, quest == nil, !isPassing, !life.isInCeremony, !life.wishes.isDelivering else { return false }
        return farm.tapped(slot, isFree: gifts?.isBusy != true && !isTalking && !wearing.isBusy && !isGaming && !isDoorMoment && !life.wishes.isActive)
    }

    /// 她自己点了右下角的按钮：对小动物说话、教小熊。正演着的小故事先散场。
    func startTalk(teaching: Bool) {
        guard quest == nil, !isDoorMoment, !isPassing, !life.isInCeremony, !life.wishes.isActive, gifts?.isBusy != true, !isFarming, !isGaming else { return }
        if teaching { talking.teach() } else { talking.talk(isHers: true) }
    }

    /// 点了一件挂着的衣服：打开衣柜（Wearing.tapped）。
    func tappedGarment(_ id: String, print: String) -> Bool {
        wearing.tapped(id, print: print, isFree: quest == nil && !isDoorMoment && !isPassing && !life.isInCeremony && !life.wishes.isActive && gifts?.isHolding != true && !isTalking && !isFarming && !isGaming && !isWindingDown)
    }

    /// 自动试玩用：当作名字和颜色都听熟了，演 what：jump、call、choose、guess、teach。
    func tryTalk(_ what: String) {
        let words = pack.coreWords + pack.elements.compactMap(\.word) + ["apple", "banana", "carrot"] + PaintColor.all.compactMap(\.en).map(Ladder.color)
        for word in words where book.level(word) < .m2 { for k in 0..<6 { book.heard(word, in: ["tap", "wake", "paint"][k % 3]) } }
        if what == "teach" { talking.teach() } else if let kind = Chat.Kind(rawValue: what) { talking.talk(chat: kind) } else { talking.talk(command: what) }
    }

    /// 自动试玩用：马上许一个。
    func tryWish() { life.wishes.hurry() }

    private func clearWish() {
        (wish, wishColor, isWishing) = (nil, nil, false)
        shows.append(Show(kind: .unwish))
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
        guard Ladder.isDoorDue(in: pack, awake: life.awake, book: book), !isBusy, !isGifting, !life.isInCeremony else { return false }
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
        guard quest == nil, !isPassing, !life.wishes.isDelivering, life.door?.isShown == true else { return }
        dropWish()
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
        var en: Set<String> = ["Hmm!", "Look! A magic door!", "Tap the door!", "Oh no, they are lost! Help them come home!", "You did it! The door is open!", "Wow!", DayGift.sleepy.en, DayGift.night.en]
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
        var slow = Set(all.map(\.phrase)), zh = Set(all.compactMap(\.chinese)).union(["看！魔法门出现了！", "点一点这扇门", "大家迷路了，帮它们回家吧！", "你做到了！门打开了！", DayGift.night.zh])
        let animals = pack.elements.filter { $0.kind == .actor }
        for one in animals { zh.insert(DayGift.sleepy.told(by: one.chinese)) }
        var wishes = [Wish(world: pack.id, who: "", kind: .surprise, word: nil)]
        wishes += Food.all.map { Wish(world: pack.id, who: "", kind: .food, word: $0.word) }
        wishes += Wish.colors.map { Wish(world: pack.id, who: "", kind: .color, word: $0) }
        for wish in wishes {
            for line in [wish.asking(knows: true), wish.asking(knows: false), wish.thanks] {
                en.insert(line.en)
                for one in animals { zh.insert(line.told(by: one.chinese)) }
            }
        }
        let paints = [nil] + ColorBox.all.flatMap(\.colors).filter { $0.en != nil }.map { Optional($0.hex) }
        for food in Food.all {
            for hex in paints {
                en.insert(Voice.describe(word: food.word, color: hex))
                zh.insert(Voice.describeChinese(name: food.zh, color: hex))
            }
        }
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
        if !animals.isEmpty, let here = TalkContent.bundled?.here {
            en.insert(here.en)
            for one in animals { zh.insert(here.filled(["zh": one.chinese]).told ?? here.zh) }
        }
        if pack.lesson.rungs.contains(.give) {
            for food in Food.all {
                let thing = Voice.article(food.word), thanks = Wish(world: pack.id, who: "", kind: .food, word: food.word).thanks
                en.formUnion(["I want \(thing), please!", "Yes! \(thing.capitalizedFirst)!", mine(food.word), thanks.en])
                slow.insert(food.word)
                zh.insert("我想吃\(food.zh)！")
                for one in animals {
                    zh.insert("\(one.chinese)吃到了\(food.zh)！")
                    zh.insert(thanks.told(by: one.chinese))
                    guard let noun = one.word else { continue }
                    en.formUnion(["Give the \(noun) \(thing).", "Yes! \(thing.capitalizedFirst) for the \(noun)!"])
                    slow.formUnion(["the \(noun)", "\(thing) for the \(noun)"])
                    zh.insert("把\(food.zh)给\(Ladder.chinese(noun, in: pack))。")
                }
            }
        }
        for one in pack.elements {
            for rung in [Ladder.Rung.word, .size, .number] {
                let q = Quest.Question(word: "", prompt: "", targets: [], rung: rung)
                if let word = Ladder.tapped(one, for: q, painted: nil) { en.insert(Count.thats(word)) }
            }
            if pack.lesson.rungs.contains(.color), let word = one.word, !one.isMany { for c in colors { en.insert(Count.thats("\(c) \(word)")) } }
        }
        let gifts = Gifts.everyLine(pack), talks = Talking.everyLine(pack), wears = Wearing.everyLine(pack), farms = Farm.everyLine(pack)
        return (en.union(gifts.en).union(talks.en).union(wears.en).union(farms.en), slow, zh.union(gifts.zh).union(talks.zh).union(wears.zh).union(farms.zh))
    }
}
