import Foundation
import RealityKit

/// 孩子开口说（对兔子说 "Jump!" 它就跳）、有理由开口（叫名字、二选一、猜包裹）、教小熊认颜色。
/// 规则是 iPad 那几份（TalkPlan、ChatPlan、BearLesson），怎么演照着 iPad 的 TalkDirector；时间跟着世界的画面走。
/// 不打分、不说错：听清了照做，听不清也照做，一直没开口、点一下它也照做。麦克风在 Kotlin 那边，听到什么从 hear 交进来。
@MainActor
final class Talking {
    struct Option: Encodable, Equatable {
        let word: String
        /// 教小熊的颜料。
        var hex: String?
        /// 她画的那张：吃的是愿望编号（没画过是空的），包裹里的是这个世界里的元素。
        var picture: String?
    }

    /// 台上现在的样子，变了就整份交给 Kotlin 画。
    struct Scene: Encodable, Equatable {
        enum Kind: String, Encodable { case turn, choose, guess, teach }
        /// waiting：没开麦克风，留时间给她说。
        enum Phase: String, Encodable { case coming, asking, listening, waiting, answering }
        enum Mood: String, Encodable { case thinking, puzzled, happy, proud }
        let kind: Kind
        /// 说话的那只；小熊是空的。
        var who = ""
        var phase = Phase.coming
        /// 听到她出声了。
        var isHeard = false
        /// 可以点了；正听她说。
        var isOpen = false, isListening = false
        var options: [Option] = []
        /// 说的、点的是哪个；吃掉了。
        var got: String?
        var isEaten = false
        var mood = Mood.thinking
        /// 小熊以为的颜色，后来学会的颜色；要发亮的那滴；已经记住的颜色。
        var wrong: String?, scarf: String?
        var hint: String?
        var learned: [String] = []
    }

    /// 隔多久主动邀请一次；刚进世界先等多久（秒）。她自己点按钮的不限。
    private static let every: Float = 360, first: Float = 150
    private static let patience: Float = 7, turnTime: Float = 5, hintAfter: Float = 14, solveAfter: Float = 26

    private let pack: WorldPack
    private let teacher: Teacher
    private unowned let life: Life
    private let show: (Play.Show) -> Void
    private let content = TalkContent.bundled
    private var store: TalkStore { teacher.talk }
    private var book: LanguageBook { teacher.book }
    private var world: World3D { life.acting.world }
    /// 每样东西涂了什么，由 Play 给：用得最多的颜色，和可能叫成的颜色。
    var paint: (String) -> (hex: String, en: String, used: Set<String>)? = { _ in nil }

    /// 自动试玩、截图时不主动来，按钮也不出来。
    var isOn = true { didSet { if !isOn { cancel(); offer([]) } } }
    /// Kotlin 正在出声；麦克风能不能用。
    var isVoiceBusy = false
    var canListen = false

    private(set) var scene: Scene? { didSet { if scene != oldValue { show(Play.Show(kind: .talk, scene: scene)) } } }
    var isActive: Bool { scene != nil }
    private var offers: [String] = []
    private var sinceStart: Float = 0, next = Talking.first, look: Float = 0
    private var visits = 0, talks = 0
    private var lastChat: Chat.Kind?, lastWho: String?, lastCommand: String?, lastItem: String?
    private var isHers = false

    /// 一步步做的：每帧叫第一步，返回 true 就换下一步。
    private var steps: [(Float) -> Bool] = []
    private var partner: Partner?
    private var isSkipped = false, isAgain = false
    private var picked: String?
    private var gate = VoiceGate()
    private var lines: [String] = []
    private var isMicOpen = false

    init(_ pack: WorldPack, teacher: Teacher, life: Life, show: @escaping (Play.Show) -> Void) {
        (self.pack, self.teacher, self.life, self.show) = (pack, teacher, life, show)
    }

    // MARK: 每帧

    /// isFree：手上没事，可以来邀请她。mustStop：别的事上台了，马上让开。
    func update(_ dt: Float, isFree: Bool, mustStop: Bool) {
        sinceStart += dt
        if isActive {
            if mustStop { return cancel() }
            while let step = steps.first {
                guard step(dt) else { return }
                guard isActive else { return }
                steps.removeFirst()
            }
            return finish()
        }
        look -= dt
        guard look <= 0, isOn else { return }
        look = 1
        guard isFree, !teacher.isSilent else { return offer([]) }
        offer((content != nil && !life.awakeActors.isEmpty ? ["talk"] : []) + (content != nil && lesson() != nil ? ["teach"] : []))
        guard sinceStart > next, !isVoiceBusy else { return }
        visits += 1
        let isStarted = visits % 2 == 1 ? talk() || teach() : teach() || talk()
        next = sinceStart + (isStarted ? Self.every : 20)
    }

    private func offer(_ what: [String]) {
        guard what != offers else { return }
        offers = what
        show(Play.Show(kind: .offer, ids: what))
    }

    private func then(_ step: @escaping (Float) -> Bool) { steps.append(step) }
    private func run(_ work: @escaping () -> Void) {
        then { _ in
            work()
            return true
        }
    }
    private func pause(_ seconds: Float) {
        var left = seconds
        then { dt in
            left -= dt
            return left <= 0
        }
    }
    /// 等这句话说完，麦克风不能和朗读同时开。orPicked：她已经点了就不等了。
    private func untilSaid(orPicked: Bool = false) {
        pause(0.6)
        var left: Float = 14
        then { [weak self] dt in
            guard let self else { return true }
            left -= dt
            return left <= 0 || !self.isVoiceBusy || orPicked && self.picked != nil
        }
    }

    private func begin(_ new: Scene) {
        (steps, isSkipped, isAgain, picked) = ([], false, false, nil)
        life.handsOn = false
        offer([])
        scene = new
    }

    private func finish() {
        closeEars()
        partner?.dismiss()
        partner = nil
        steps = []
        scene = nil
        show(Play.Show(kind: .over))
        if !life.handsOn { life.overview() }
        look = 1
    }

    /// 马上停：麦克风关掉，动物接着过日子。
    func cancel() {
        guard isActive else { return }
        life.handsOn = true // 她去做别的了，镜头听她的
        finish()
    }

    /// 左上角的返回：不玩了，镜头回到全景。
    func leave() {
        guard isActive else { return }
        life.handsOn = false
        show(Play.Show(kind: .hush))
        finish()
    }

    // MARK: 说

    /// symbols 空着就只说，不出气泡。
    private func speak(_ line: (en: String, zh: String, told: String?), key: String, symbols: [String], who: String? = nil) {
        let said = teacher.say(line.en, line.told ?? line.zh, word: key, again: false, waits: false)
        show(Play.Show(kind: .say, en: said.en, zh: said.zh, symbols: symbols, ids: who.map { [$0] } ?? []))
    }

    // MARK: 听

    /// Kotlin 听到的：几种听写结果；这一小段多大声（0–1）、多长。
    func hear(_ text: [String], loud: Float, seconds: Double) {
        guard isMicOpen else { return }
        if !text.isEmpty { lines = text }
        if seconds > 0 { gate.hear(loud, seconds: seconds) }
    }

    /// 开麦克风；听不了就返回 false，只留时间给她说。
    private func openEars(_ words: [String]) -> Bool {
        gate = VoiceGate()
        lines = []
        isMicOpen = canListen
        if isMicOpen { show(Play.Show(kind: .listen, ids: words)) }
        return isMicOpen
    }

    private func closeEars() {
        guard isMicOpen else { return }
        isMicOpen = false
        show(Play.Show(kind: .unlisten))
    }

    private struct Reply {
        var key: String?
        /// 听到的是这个词本身，不只是差不多。只有这样才记「说过」。
        var isClear = false, spoke = false, isAgain = false
    }

    /// 留时间给她说。开着麦克风就听，没开就只等一会儿；点了马上结束。
    private func listen(among sayings: [(key: String, hears: [String])], wanted: String?, words: [String], done: @escaping (Reply) -> Void) {
        var time: Float = 0, isListening = false, isStarted = false
        then { [weak self] dt in
            guard let self else { return true }
            var now = Reply()
            if !isStarted {
                isStarted = true
                guard self.picked == nil, !self.isSkipped else { // 话没说完她就点好了
                    done(now)
                    return true
                }
                isListening = self.openEars(words)
                self.scene?.isListening = isListening
                self.scene?.isOpen = true
                self.scene?.phase = isListening ? .listening : .waiting
            }
            time += dt
            if self.isAgain { now.isAgain = true }
            if isListening {
                if self.gate.spoke { self.scene?.isHeard = true }
                now.key = TalkPlan.match(self.lines, among: sayings, wanted: wanted)
            }
            let isDone = isListening ? now.key != nil || self.gate.isDone || time > Self.patience && (self.gate.quiet > 0.3 || time > Self.patience + 3) : time > Self.turnTime
            guard isDone || now.isAgain || self.isSkipped || self.picked != nil else { return false }
            if let key = now.key, let hears = sayings.first(where: { $0.key == key })?.hears { now.isClear = TalkPlan.isClear(self.lines, hears: hears) }
            now.spoke = isListening && (self.gate.spoke || now.key != nil)
            self.closeEars()
            self.scene?.isListening = false
            self.scene?.isOpen = false
            done(now)
            return true
        }
    }

    /// 听清了她说的是哪个词，记下来，过几天换个场合再给她一次机会。
    private func note(_ word: String, at place: String) { store.change { [book] in $0.note(word, at: place, on: book.today()) } }

    // MARK: - 孩子开口说

    private var speakers: [Actor] { life.awakeActors.filter { $0.canPlay() } }

    /// 请孩子对一只涂好的动物说一句。only、command、chat 是自动试玩用的。isHers：她自己点按钮来的。
    @discardableResult
    func talk(only one: String? = nil, command wanted: String? = nil, chat kind: Chat.Kind? = nil, isHers: Bool = false) -> Bool {
        guard !isActive, !teacher.isSilent, let content else { return false }
        self.isHers = isHers
        let ready = speakers
        // 她自己点的：正飞着的、正演小故事的也请过来，不能点了没反应
        let here = ready.isEmpty && isHers ? life.awakeActors.filter { $0.canDrop(flying: true) && $0.script.map { !$0.isAway && !$0.isLeaping } ?? true } : ready
        guard !here.isEmpty else { return false }
        if one == nil, wanted == nil {
            talks += 1
            if kind != nil || talks % 2 == 0, !ready.isEmpty, chat(kind, content) { return true }
        }
        let turns = store.record.turns
        let ways = Set(pack.elements.filter { $0.kind == .actor }.map { $0.behavior ?? "walk" })
        let all = content.commands + (Friends.bundled?.goals(in: pack.id) ?? [])
        let open = TalkPlan.open(all.filter { c in ways.contains { c.fits($0) } }, turns: turns)
        let able = here.filter { one == nil || $0.element.id == one }
        let others = able.filter { $0.element.id != lastWho }
        guard let actor = (others.isEmpty ? able : others).randomElement() else { return false }
        let near = open.filter { $0.to == nil || Command.Move.way(to: $0.to ?? "", for: actor, in: world) != nil }
        guard let command = all.first(where: { $0.id == wanted }) ?? TalkPlan.next(for: actor.element.behavior, open: near, turns: turns, last: lastCommand) else { return false }
        let e = actor.element
        let line = TalkPlan.line(command, noun: e.word, size: e.also == nil ? e.size : nil, turns: turns[command.id, default: 0]) { [book] in book.level($0) >= .m3 }
        let known = near.filter { $0.fits(e.behavior) } + (near.contains(command) ? [] : [command])
        start(command, line: line, with: actor, known: known, noun: e.word, content)
        return true
    }

    private func start(_ command: Command, line: String, with actor: Actor, known: [Command], noun: String?, _ content: TalkContent) {
        lastWho = actor.element.id
        lastCommand = command.id
        begin(Scene(kind: .turn, who: actor.element.id))
        invite(actor)
        pause(1.3)
        ask(command, line: line, known: known, noun: noun, content)
    }

    private func invite(_ actor: Actor) {
        let one = Partner(actor, world)
        partner = one
        one.listen()
        life.lookAtWisher(actor)
    }

    private func ask(_ command: Command, line: String, known: [Command], noun: String?, _ content: TalkContent) {
        run { [weak self] in
            guard let self else { return }
            self.isAgain = false
            self.scene?.phase = .asking
            let ask = (command.word == nil ? content.ask : content.call).filled(["say": line, "word": noun ?? "", "zh": command.zh])
            let key = command.word == nil ? command.key : "talk:call"       // 名字早就会了，要帮的是这句话
            self.speak((ask.en, ask.zh, nil), key: key, symbols: ["mouth.fill", "arrow.right", "ear.fill"])
            for key in Set([key, command.key]) { self.book.heard(key, in: "talk") }
        }
        pause(0.6)
        var left: Float = 14
        then { [weak self] dt in
            guard let self else { return true }
            left -= dt
            return left <= 0 || !self.isVoiceBusy || self.isSkipped
        }
        let words = known.map(\.say) + known.flatMap(\.hears) + [noun].compactMap { $0 }
        listen(among: known.map { ($0.id, $0.hears) }, wanted: command.id, words: words) { [weak self] now in
            guard let self else { return }
            // 她要再听一遍
            if now.isAgain { return self.ask(command, line: line, known: known, noun: noun, content) }
            self.answer(command, now, known: known, content)
        }
    }

    /// 听清了哪个就做哪个；听不清、没开口、点了一下，都做请她说的那个。
    private func answer(_ command: Command, _ now: Reply, known: [Command], _ content: TalkContent) {
        guard let partner else { return }
        let done = now.key.flatMap { id in known.first { $0.id == id } }, act = done ?? command
        scene?.phase = .answering
        if act.move == .come || partner.travels(act) { life.overview() } // 跑过来、跑一段要看得见，镜头先退开
        partner.act(act)
        if now.spoke {
            show(Play.Show(kind: .right))
            show(Play.Show(kind: .sparkle, ids: [partner.id]))
        }
        // 它自己把这个词说出来，孩子又听到一遍对的
        show(Play.Show(kind: .call, ids: [partner.id]))
        if act.word != nil {
            speak(content.here.filled(["zh": act.zh]), key: "talk:here", symbols: ["heart.fill"], who: partner.id)
            book.heard("talk:here", in: "talk")
        } else {
            show(Play.Show(kind: .say, en: act.to == nil ? "\(act.say)! \(act.say)!" : "\(act.say)!", symbols: ["heart.fill"], ids: [partner.id]))
            book.heard(act.key, in: "act")
        }
        if let done, now.isClear { note(done.key, at: done.word == nil ? "say" : Chat.Kind.call.rawValue) }
        // 没出声也没点，多半是走开了，不算玩过
        if act.word == nil, now.spoke || isSkipped || isHers {
            store.change {
                $0.turns[act.id, default: 0] += 1
                if now.spoke { $0.spoken[act.id, default: 0] += 1 }
            }
        }
        var left: Float = 10
        then { [weak self] dt in
            left -= dt
            return left <= 0 || self?.partner?.isOver != false
        }
        pause(1.2)
    }

    // MARK: 她点了什么

    /// 泡泡或者小动物：不想说也行，它照样做。
    func skip() { if scene?.phase != .answering { isSkipped = true } }
    func again() { if scene?.kind == .turn, scene?.phase == .listening || scene?.phase == .waiting { isAgain = true } }
    /// 二选一点了哪样、点了包裹、点了哪滴颜料。
    func choose(_ word: String) {
        guard let scene, scene.got == nil, scene.kind != .teach || scene.isOpen, scene.options.contains(where: { $0.word == word }) else { return }
        picked = word
    }

    /// 玩的时候点了世界里的东西。点主角算「不想说」；点别的就收场，照平常那样处理。返回 true 是这里管了。
    func tapped(_ id: String) -> Bool {
        guard let scene else { return false }
        switch scene.kind {
        case .turn where scene.who == id: skip()
        case .guess where scene.options.first?.picture == id: choose(scene.options[0].word)
        case .choose where scene.who == id, .teach where scene.who == id: life.praise(id)
        default:
            cancel()
            return false
        }
        return true
    }

    // MARK: - 有理由开口：叫名字、二选一、猜包裹

    private func drawn(_ food: String) -> String { teacher.wishes.all(in: pack.id).first { $0.granted != nil && $0.word == food }?.id ?? "" }

    private func chat(_ kind: Chat.Kind?, _ content: TalkContent) -> Bool {
        func knows(_ word: String) -> Bool { book.level(word) >= .m2 }
        var here = ChatPlan.Here()
        let free = speakers
        here.animals = free.compactMap { a in a.element.word.flatMap { knows($0) ? (a.element.id, $0) : nil } }
        if !free.isEmpty { here.foods = Food.all.map(\.word).filter(knows) }
        here.things = pack.elements.compactMap { e in
            guard let word = e.word, knows(word), !e.isBackdrop, !e.isMany, life.awake.contains(e.id) else { return nil }
            return (e.id, word)
        }
        var rng = SystemRandomNumberGenerator()
        guard let chat = ChatPlan.next(here, said: store.record.said ?? [:], today: book.today(), last: lastChat, only: kind, using: &rng) else { return false }
        switch chat.kind {
        case .call:
            guard let actor = free.first(where: { $0.element.id == chat.id }) else { return false }
            let command = ChatPlan.call(chat.word, zh: actor.element.chinese)
            start(command, line: command.say + "!", with: actor, known: [command], noun: chat.word, content)
        case .choose:
            guard chat.options.count == 2, let actor = free.filter({ $0.element.id != lastWho }).randomElement() ?? free.first else { return false }
            lastWho = actor.element.id
            begin(Scene(kind: .choose, who: actor.element.id, options: chat.options.map { Option(word: $0, picture: drawn($0)) }))
            choose(chat, with: actor, content)
        case .guess:
            guard let id = chat.id, let element = pack.element(id) else { return false }
            begin(Scene(kind: .guess, options: [Option(word: chat.word, picture: id)]))
            guess(chat, element, content)
        }
        lastChat = chat.kind
        return true
    }

    /// "Apple or banana?" 说哪个、点哪个，它就吃哪个；都没有就自己挑一个。
    private func choose(_ chat: Chat, with actor: Actor, _ content: TalkContent) {
        invite(actor)
        pause(1.3)
        let id = actor.element.id, name = actor.element.chinese
        func zh(_ word: String) -> String { Food.find(word)?.zh ?? word }
        let a = chat.options[0], b = chat.options[1]
        run { [weak self] in
            guard let self else { return }
            self.show(Play.Show(kind: .call, ids: [id]))
            self.speak(content.choose.filled(["a": a.capitalizedFirst, "b": b, "az": zh(a), "bz": zh(b), "who": name]), key: "talk:choose", symbols: ["fork.knife", "questionmark"], who: id)
            for word in ["talk:choose"] + chat.options { self.book.heard(word, in: "talk") }
        }
        untilSaid(orPicked: true)
        listen(among: chat.options.map { ($0, ChatPlan.hears($0)) }, wanted: nil, words: chat.options) { [weak self] now in
            guard let self else { return }
            let got = now.key ?? self.picked ?? chat.word
            self.scene?.got = got
            self.finishChat(now, at: .choose)
            self.show(Play.Show(kind: .sparkle, ids: [id]))
            self.partner?.act(Command(id: "eat", say: "", zh: "", move: .hop, behaviors: nil, hears: []))
            self.speak(content.chosen.filled(["a": got.capitalizedFirst, "az": zh(got), "who": name]), key: "talk:chosen", symbols: ["heart.fill"], who: id)
            for word in ["talk:chosen", got] { self.book.heard(word, in: "talk") }
        }
        pause(0.6)
        run { [weak self] in
            self?.scene?.isEaten = true
            self?.show(Play.Show(kind: .chew, ids: [id]))
        }
        untilSaid()
        pause(1)
    }

    /// 小熊拿着包裹，打开是她画过的东西。说了、点了，小熊就知道了；没人说，小熊自己想起来。
    private func guess(_ chat: Chat, _ element: WorldPack.Element, _ content: TalkContent) {
        pause(0.9)
        run { [weak self] in
            self?.speak(content.guess.filled([:]), key: "talk:guess", symbols: ["shippingbox.fill", "questionmark"])
            self?.book.heard("talk:guess", in: "talk")
        }
        untilSaid(orPicked: true)
        listen(among: [(chat.word, ChatPlan.hears(chat.word))], wanted: nil, words: [chat.word]) { [weak self] now in
            guard let self else { return }
            self.scene?.got = chat.word
            self.scene?.mood = .happy
            self.finishChat(now, at: .guess)
            self.speak(content.guessed.filled(["a": chat.word.capitalizedFirst, "az": element.chinese]), key: "talk:guessed", symbols: ["heart.fill"])
            for word in ["talk:guessed", chat.word] { self.book.heard(word, in: "talk") }
        }
        untilSaid()
        pause(1.2)
    }

    private func finishChat(_ now: Reply, at kind: Chat.Kind) {
        if now.spoke || picked != nil { show(Play.Show(kind: .right)) }
        if let word = now.key, now.isClear { note(word, at: kind.rawValue) }
    }

    // MARK: - 孩子当老师

    private func lesson() -> BearLesson? {
        let items = pack.elements.compactMap { e -> BearLesson.Item? in
            guard let noun = e.word, !e.isInTheSky, !e.isMany, life.awake.contains(e.id), let paint = paint(e.id) else { return nil }
            return BearLesson.Item(id: e.id, noun: noun, color: paint.en, hex: paint.hex, used: paint.used)
        }
        var rng = SystemRandomNumberGenerator()
        return BearLesson.next(items, palette: Self.palette, heard: { [book] in book.level(Ladder.color($0)) >= .m2 }, lessons: store.record.lessons,
                               visit: store.record.visits, last: lastItem, using: &rng)
    }

    private static let palette: [BearLesson.Choice] = {
        var seen = Set<String>()
        return PaintColor.all.compactMap { c in c.en.map { BearLesson.Choice(en: $0, hex: c.hex) } }.filter { seen.insert($0.en).inserted }
    }()

    /// 小熊来请教一次。
    @discardableResult
    func teach() -> Bool {
        guard !isActive, !teacher.isSilent, let bear = content?.bear, let lesson = lesson(), let element = pack.element(lesson.item.id) else { return false }
        store.change { $0.visits += 1 }
        let item = lesson.item
        lastItem = item.id
        begin(Scene(kind: .teach, who: item.id, options: lesson.choices.map { Option(word: $0.en, hex: $0.hex) }, mood: lesson.remembers ? .proud : .thinking,
                    wrong: lesson.choices.first { $0.en == lesson.mistake }?.hex, learned: learned))
        if let actor = life.actor(item.id), actor.canPlay() { // 站着让孩子看清楚，收场时放它走
            invite(actor)
        } else if let at = life.place(item.id) { life.watch(at) }
        pause(1.2)

        guard let mistake = lesson.mistake else {
            // 报喜：小熊记得孩子教过的
            run { [weak self] in
                guard let self else { return }
                self.scene?.got = item.color
                self.scene?.scarf = item.hex
                self.life.praise(item.id)
                self.say(bear.remember, color: item.color, about: item, element, key: "teach:remember")
                self.book.heard(Ladder.color(item.color), in: "teach")
                self.show(Play.Show(kind: .right))
            }
            untilSaid()
            pause(1.5)
            return true
        }
        run { [weak self] in self?.say(bear.help, key: "teach:help") }
        untilSaid()
        run { [weak self] in
            self?.life.praise(item.id)
            self?.say(bear.ask, color: mistake, about: item, element, key: "teach:ask")
        }
        untilSaid()
        solve(lesson, bear, element)
        return true
    }

    private var learned: [String] { Self.palette.filter { store.record.lessons[$0.en, default: 0] >= BearLesson.learned }.map(\.hex) }

    private func solve(_ lesson: BearLesson, _ bear: TalkContent.Bear, _ element: WorldPack.Element) {
        let item = lesson.item
        var tries = 0, time: Float = 0, isListening = false, isStarted = false, quiet: Float = 0
        then { [weak self] dt in
            guard let self else { return true }
            @MainActor func close() {
                isListening = false
                self.closeEars()
                self.scene?.isListening = false
            }
            if !isStarted {
                isStarted = true
                self.picked = nil
                self.scene?.isOpen = true
                isListening = self.openEars(lesson.choices.flatMap { [$0.en] + (self.content?.colors[$0.en] ?? []) })
                self.scene?.isListening = isListening
            }
            // 小熊正说「我再看看」
            if quiet > 0 {
                quiet -= dt
                if quiet < 14, !self.isVoiceBusy { quiet = 0 }
                if quiet <= 0 {
                    self.life.praise(item.id)
                    self.scene?.mood = .thinking
                    self.scene?.hint = item.color
                }
                return false
            }
            time += dt
            var answer = self.picked
            self.picked = nil
            if isListening {
                answer = answer ?? TalkPlan.match(self.lines, among: lesson.choices.map { ($0.en, self.content?.colors[$0.en] ?? [$0.en]) }, wanted: item.color)
                // 开口了但听不清：当她教对了，不请她再说一遍
                if answer == nil, self.gate.isDone { answer = item.color }
                if answer != nil || time > Self.patience + 1 { close() }
            }
            if time > Self.hintAfter { self.scene?.hint = item.color }
            var isTaught = false
            if let answer {
                tries += 1
                isTaught = answer == item.color
                // 选了别的颜色：小熊念一遍，回头再看看，对的那块亮起来。第二次还不是，小熊自己看出来，不一直问
                if !isTaught, tries < 2 {
                    self.scene?.mood = .puzzled
                    self.say(bear.hmm, color: answer, about: item, element, key: "teach:hmm")
                    quiet = 14.6
                    return false
                }
            } else if time < Self.solveAfter { return false }
            if isListening { close() }
            self.scene?.isOpen = false
            self.scene?.mood = .happy
            self.scene?.got = item.color
            self.scene?.scarf = item.hex
            self.show(Play.Show(kind: .right))
            self.life.praise(item.id)
            self.say(bear.oh, color: item.color, about: item, element, key: Ladder.color(item.color))
            self.book.heard(Ladder.color(item.color), in: "teach")
            self.untilSaid()
            guard isTaught else {
                self.pause(1)
                return true
            }
            self.run { [weak self] in
                guard let self else { return }
                self.store.change { $0.lessons[item.color, default: 0] += 1 }
                self.scene?.learned = self.learned
                self.say(bear.thanks, key: "teach:thanks")
            }
            self.untilSaid()
            self.pause(1.2)
            return true
        }
    }

    /// 小熊说一句。
    private func say(_ line: TalkContent.Line, color: String? = nil, about item: BearLesson.Item? = nil, _ element: WorldPack.Element? = nil, key: String) {
        speak(Self.filled(line, color: color, noun: item?.noun, zh: element?.chinese), key: key, symbols: ["paintpalette.fill"])
        if key.hasPrefix("teach:") { book.heard(key, in: "teach") }
    }

    private static func filled(_ line: TalkContent.Line, color: String?, noun: String?, zh: String?) -> (en: String, zh: String, told: String?) {
        guard let color, let noun, let zh else { return line.filled([:]) }
        let name = PaintColor.all.last { $0.en == color }?.spokenName ?? "", phrase = "\(color) \(noun)", isAsking = line.en.contains("Is it {phrase}")
        return line.filled(["color": color.capitalizedFirst, "zh": "\(name)的\(zh)", "phrase": isAsking ? Voice.named(phrase) : Voice.article(phrase).capitalizedFirst])
    }

    // MARK: 录音

    /// 可能说到的每一句，打包时带上录音。没录过的由系统读。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, zh: Set<String>) {
        guard let content = TalkContent.bundled else { return ([], []) }
        var en = Set<String>(), zh = Set<String>()
        func add(_ line: (en: String, zh: String, told: String?)) {
            en.insert(line.en)
            zh.insert(line.told ?? line.zh)
        }
        let actors = pack.elements.filter { $0.kind == .actor }
        for c in content.commands + (Friends.bundled?.goals(in: pack.id) ?? []) {
            en.insert(c.to == nil ? "\(c.say)! \(c.say)!" : "\(c.say)!")
            for actor in actors where c.fits(actor.behavior) {
                let names = [nil, actor.word, actor.word.flatMap { word in actor.also == nil ? actor.size.map { "\($0) \(word)" } : nil }]
                for name in names { add(content.ask.filled(["say": name.map { "\(c.say), \($0)!" } ?? c.say + "!", "zh": c.zh])) }
            }
        }
        for actor in actors {
            guard let word = actor.word else { continue }
            add(content.call.filled(["say": word.capitalizedFirst + "!", "word": word, "zh": actor.chinese]))
            add(content.here.filled(["zh": actor.chinese]))
            for a in Food.all {
                add(content.chosen.filled(["a": a.word.capitalizedFirst, "az": a.zh, "who": actor.chinese]))
                for b in Food.all where a.word != b.word { add(content.choose.filled(["a": a.word.capitalizedFirst, "b": b.word, "az": a.zh, "bz": b.zh, "who": actor.chinese])) }
            }
        }
        add(content.guess.filled([:]))
        let bear = content.bear
        for line in [bear.help, bear.thanks] { add(line.filled([:])) }
        for e in pack.elements {
            guard let word = e.word, !e.isBackdrop, !e.isMany else { continue }
            add(content.guessed.filled(["a": word.capitalizedFirst, "az": e.chinese]))
            for color in palette { for line in [bear.ask, bear.oh, bear.hmm, bear.remember] { add(filled(line, color: color.en, noun: word, zh: e.chinese)) } }
        }
        return (en, zh)
    }
}

/// 听她说话、照着做的那只，借小故事的办法一步步来（iPad 的 Talk/TalkPartner.swift）。
@MainActor
private final class Partner {
    private let actor: Actor, world: World3D, role: Role
    private let cue = TalkCue()

    init(_ actor: Actor, _ world: World3D) {
        (self.actor, self.world) = (actor, world)
        role = Role(actor: actor, stories: world.stories, haste: 1.6)
    }

    var id: String { actor.element.id }
    var isOver: Bool { role.isOver }

    /// 放下手里的事，站好看着她。
    func listen() {
        actor.enterStage(role)
        // 正飞着的先飞下来停好
        if actor.medium == .air, !actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        role.then(.face(nil), .cue(cue))
    }

    /// 要跑一段、飞一圈。
    func travels(_ command: Command) -> Bool { !command.move.places(for: actor, in: world, to: command.to).isEmpty }

    func act(_ command: Command) {
        for step in command.move.steps(for: actor, in: world, to: command.to) { role.then(step) }
        cue.isGiven = true
    }

    func dismiss() { role.dismiss() }
}
