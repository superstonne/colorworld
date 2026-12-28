import SwiftUI
import UIKit

/// 两个玩法的导演：孩子开口说（对兔子喊 "Jump!" 它就跳）、孩子当老师（教小熊认颜色）。
/// 不打分、不说错：听清了照做，听不清也照做，一直没开口、点一下它也照做。
/// 家长没打开麦克风，或者这台 iPad 不能在本机识别时照样能玩：主播说一遍，留几秒给她说，点一下或者等一会儿它就做。这时不听，也不记「说过」。
@MainActor
final class TalkDirector: ObservableObject {
    // MARK: 状态

    struct Turn: Equatable {
        /// waiting：没开麦克风，留时间给她说。
        enum Phase { case coming, asking, listening, waiting, answering }
        let who: String
        let command: Command
        let line: String
        var phase = Phase.coming
        /// 气泡里的图：开口，说给它听。
        static let symbols = ["mouth.fill", "arrow.right", "ear.fill"]
        /// 听到她出声了，泡泡高兴一下。
        var isHeard = false
    }

    struct Class: Equatable {
        enum Mood { case thinking, puzzled, happy, proud }
        let lesson: BearLesson
        var mood = Mood.thinking
        /// 可以选颜料了；正听她说；正确的那块在发光。
        var isOpen = false
        var isListening = false
        var isHinted = false
        /// 小熊刚学会的（或者记得的）颜色。
        var got: BearLesson.Choice?
    }

    /// 二选一和猜包裹。
    struct Talk: Equatable {
        let chat: Chat
        /// 问话的那只；猜包裹时是小熊。
        let who: String
        /// 可以说、可以点了；正听她说；听到她出声了。
        var isOpen = false
        var isListening = false
        var isHeard = false
        /// 说的、点的是哪个。
        var got: String?
        /// 二选一：吃掉了。
        var isEaten = false
    }

    enum Stage: Equatable { case none, turn(Turn), teach(Class), chat(Talk) }

    @Published private(set) var stage = Stage.none { didSet { if isActive != model?.talking { model?.talking = isActive } } }
    /// 现在说话多大声，0–1，泡泡跟着动。
    @Published private(set) var loudness: Float = 0
    /// 右下角摆不摆「对它说话」「教小熊」两个按钮。每几秒看一次，不跟着界面每次刷新去翻作品。
    @Published private(set) var offersTalk = false
    @Published private(set) var offersTeach = false
    /// 家长的开关，默认关。
    @Published private(set) var isMicOn = UserDefaults.standard.bool(forKey: "talkMic") {
        didSet { UserDefaults.standard.set(isMicOn, forKey: "talkMic") }
    }
    /// 开关打不开、听不了时给家长看的话。
    @Published private(set) var trouble: String?

    let store: TalkStore
    let content: TalkContent?
    private weak var model: AppModel?
    private var ears: Ears
    /// 正借给别的玩法用。
    private var isLent = false
    private var run: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var role: Role?
    private var partner: TalkPartner?
    private var gate = VoiceGate()
    private var lines: [String] = []
    /// 孩子点了泡泡（不想说）、点了喇叭（再听一遍）、点了颜料。
    private var isSkipped = false, isAgain = false
    private var picked: String?
    private var isHers = false      // 她自己点按钮来的，不是我们请的
    private var lastChat: Chat.Kind?, talks = 0
    /// 二选一、猜包裹的图。
    @Published private(set) var pictures: [String: UIImage] = [:]
    private var lastWho: String?, lastCommand: String?, lastItem: String?
    private var visits = 0

    /// 隔多久主动邀请一次；刚进世界先等多久（秒）。孩子自己点按钮的不限。
    static let every: TimeInterval = 360, first: TimeInterval = 150
    /// 等她开口最多几秒；教小熊时先听几秒，再等几秒，然后给提示、小熊自己想出来。
    static let patience = 7.0, turnTime = 5.0, hintAfter = 14.0, solveAfter = 26.0

    init(model: AppModel, store: TalkStore, content: TalkContent? = .bundled, ears: Ears? = nil) {
        self.model = model
        self.store = store
        self.content = content
        self.ears = ears ?? Listener()
    }

    var isActive: Bool { stage != .none }
    /// 孩子说话能不能用。
    var canListen: Bool { ears is PretendEars || isMicOn && Listener.isSupported && Listener.isAllowed }
    /// 按钮上画什么：没开麦克风就不画麦克风。
    var symbol: String { canListen ? "mic.fill" : "mouth.fill" }

    // MARK: 家长的开关

    func setMic(_ on: Bool) {
        trouble = nil
        guard on else {
            isMicOn = false
            cancel()
            return
        }
        guard Listener.isSupported else {
            trouble = "这台 iPad 现在不能在本机识别英语，所以打不开。可以到系统「设置 → 通用 → 键盘」里打开「启用听写」，加上英语键盘，等它下载好再试。"
            return
        }
        Task {
            if await Listener.ask() {
                isMicOn = true
            } else {
                trouble = "没有麦克风或语音识别的权限。可以到系统「设置 → App → ColorWorld」里打开。"
            }
        }
    }

    /// 演示和测试用：换上假耳朵。
    func use(_ ears: Ears) { self.ears = ears }

    // MARK: 什么时候玩

    /// 有没有涂好的、现在有空的动物可以说话。
    private var canTalk: Bool { isFree && model?.voiceOn == true }

    private func refreshOffers() {
        guard isFree else { return }      // 忙着的时候按钮本来就不在
        let talks = content != nil && model?.voiceOn == true && model?.world.map { world in world.actors.keys.contains(where: world.awakeIDs.contains) } == true
        let teaches = content != nil && lesson(visit: store.record.visits) != nil
        if talks != offersTalk { offersTalk = talks }
        if teaches != offersTeach { offersTeach = teaches }
    }
    /// 这里最后说的一句。
    private var lastLine: String?
    private var isFree: Bool { !isActive && model?.isFreeToTalk == true }

    private var speakers: [Actor] {
        guard let world = model?.world else { return [] }
        return world.actors.values.filter { $0.canPlay() }.sorted { $0.element.id < $1.element.id }
    }

    /// 她自己点了按钮：正飞着的、正招手的也请过来，不能点了没反应。
    private var comers: [Actor] {
        guard let world = model?.world else { return [] }
        return world.actors.values.filter { world.canCome($0.element.id, flying: true) }.sorted { $0.element.id < $1.element.id }
    }

    /// 隔一阵邀请一次，两个玩法轮着来。她不理就自己收场，不记录、不催。
    func live(in world: World3D) {
        watch?.cancel()
        offersTalk = false
        offersTeach = false
        guard !Demo.isOn else { return }
        watch = Task { [weak self, weak world] in
            var next = Date().addingTimeInterval(Self.first)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let self, let world, self.model?.world === world else { return }
                self.refreshOffers()
                // 有人正在说话就等说完，不抢话
                guard Date() > next, self.isFree, self.model?.may(.invitation) == true, world.relay.isQuiet else { continue }
                self.visits += 1
                let isStarted = self.visits % 2 == 1 ? self.talk() || self.teach() : self.teach() || self.talk()
                next = Date().addingTimeInterval(isStarted ? Self.every : 20)
            }
        }
    }

    // MARK: 收场

    /// 马上停：麦克风关掉，动物接着过日子，声音还回来。
    func cancel() {
        guard isActive else { return }
        run?.cancel()
        model?.world?.relay.hands = true      // 她去做别的了，镜头听她的
        hushTalk()
        finish()
    }

    private func finish() {
        hush(false)
        role?.dismiss()
        role = nil
        partner?.dismiss()
        partner = nil
        loudness = 0
        if let world = model?.world, !world.relay.hands, model?.board == nil { world.overview(around: nil, duration: 1.2) }
        withAnimation(Ease.fade) { stage = .none }
    }

    /// 开始一段。被别的事打断（进画板、出任务、回宇宙、家长中心、切出 App）就马上收场。
    private func begin(_ stage: Stage, _ body: @escaping @MainActor () async throws -> Void) {
        guard let world = model?.world else { return }
        model?.makeWay()
        world.relay.hands = false
        withAnimation(Ease.pop) { self.stage = stage }
        let guardTask = Task { [weak self, weak world] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let world, self.model?.world === world, self.model?.mustStop(.talk) == false,
                      UIApplication.shared.applicationState == .active || Demo.isOn else { return self.cancel() }
            }
        }
        run = Task { [weak self] in
            do {
                try await body()
                guard !Task.isCancelled else { return guardTask.cancel() }
                self?.finish()
            } catch {}      // 只有被取消才会到这里，cancel() 已经收过场
            guardTask.cancel()
        }
    }

    private func pause(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// 等这句话说完。麦克风不能和朗读同时开，不然会听到我们自己的声音。
    /// orPicked：她已经点了就不等了。
    private func untilSaid(orPicked: Bool = false) async throws {
        try await pause(0.5)
        var left = 14.0      // 小熊说完，主播还要转述一遍
        while left > 0, !(orPicked && picked != nil), model?.voice.isBusy == true {
            try await pause(0.1)
            left -= 0.1
        }
    }

    /// 这两个玩法里所有的话都从这里说。英文总是先说，中文按家长选的中文帮助补；头像、嘴、气泡跟着说话的人换。
    private func speak(_ en: String, as who: Speaker, key: String, chinese: String? = nil, told: String? = nil, symbols: [String]) {
        lastLine = en
        model?.say(en, symbols: symbols, word: key, chinese: chinese, told: told, waits: false, as: who)
    }

    // MARK: 听

    /// 听的时候别的声音都停下。
    private func hush(_ on: Bool) {
        guard let model else { return }
        if !on { ears.stop() }
        model.isListening = on
    }

    /// 开始听；麦克风打不开就返回 false，当作不能说话接着玩。等音乐淡完时被取消就抛出去，后面的都不做了（cancel 已经收过场）。
    private func listen(for words: [String]) async throws -> Bool {
        gate = VoiceGate()
        lines = []
        guard canListen else { return false }
        hush(true)
        // 一开麦克风，系统会马上掐掉正在放的声音，所以先等音乐淡完
        try await pause(Sound.fade)
        do {
            try ears.start(words: words, heard: { [weak self] in self?.lines = $0 }, level: { [weak self] loud, seconds in
                guard let self else { return }
                self.gate.hear(loud, seconds: seconds)
                self.loudness = min(1, loud * 8)
            })
            return true
        } catch {
            hush(false)
            noteTrouble()
            return false
        }
    }

    /// 听到了哪一个；有没有出声；她要再听一遍。
    private struct Reply {
        var key: String?
        /// 听到的是这个词本身，不只是差不多。只有这样才记「说过」。
        var isClear = false
        var spoke = false
        var isAgain = false
    }

    /// 留时间给她说。开着麦克风就听，没开就只等一会儿；点了（isSkipped、picked）马上结束。
    /// opened：开始听了，或者开始等了。heard：听到她出声了。
    private func reply(among sayings: [(key: String, hears: [String])], wanted: String?, words: [String],
                       opened: (Bool) -> Void, heard: () -> Void) async throws -> Reply {
        var now = Reply(), time = 0.0
        let isListening = try await listen(for: words)
        opened(isListening)
        while !isSkipped, picked == nil {
            try await pause(0.08)
            time += 0.08
            if isAgain {
                now.isAgain = true
                break
            }
            guard isListening else {
                if time > Self.turnTime { break }
                continue
            }
            if gate.spoke { heard() }
            now.key = TalkPlan.match(lines, among: sayings, wanted: wanted)
            // 说完了，或者等够了；正说着就再等一会儿
            if now.key != nil || gate.isDone || time > Self.patience && (gate.quiet > 0.3 || time > Self.patience + 3) { break }
        }
        if let key = now.key, let hears = sayings.first(where: { $0.key == key })?.hears { now.isClear = TalkPlan.isClear(lines, hears: hears) }
        now.spoke = isListening && (gate.spoke || now.key != nil)
        if isListening { stopListening() }
        return now
    }

    /// 别的玩法借耳朵听一句（星空里答是不是）。听不了就返回 false，照样能点。用完要还（giveBack）。
    func lend(_ words: [String], heard: @escaping @MainActor ([String]) -> Void) async -> Bool {
        guard canListen, !isActive, !isLent else { return false }
        isLent = true
        hush(true)
        try? await Task.sleep(nanoseconds: UInt64(Sound.fade * 1_000_000_000))
        // 等音乐淡完的时候她已经点了：还回去了，不开麦克风
        guard isLent else { return false }
        do {
            try ears.start(words: words, heard: heard, level: { _, _ in })
            return true
        } catch {
            isLent = false
            hush(false)
            noteTrouble()
            return false
        }
    }

    func giveBack() {
        guard isLent else { return }
        isLent = false
        stopListening()
    }

    private func stopListening() {
        hush(false)
        loudness = 0
        noteTrouble()
    }

    /// 连着几次都识别不了：关掉这个玩法，告诉家长。
    private func noteTrouble() {
        guard let listener = ears as? Listener, listener.failures >= 3 else { return }
        isMicOn = false
        trouble = "语音识别连着几次没有工作，已经先关掉。请看看系统「设置 → 通用 → 键盘 → 启用听写」有没有打开，再重新打开这里。"
    }
}

// MARK: - 孩子开口说

extension TalkDirector {
    /// 请孩子对一只涂好的动物说一句。only：指定哪一只、哪个口令、哪种理由（演示用）。isHers：她自己点按钮来的。
    @discardableResult
    func talk(only one: String? = nil, command wanted: String? = nil, chat kind: Chat.Kind? = nil, isHers: Bool = false) -> Bool {
        guard canTalk, let model, let world = model.world, let content else { return false }
        self.isHers = isHers
        let ready = speakers, here = ready.isEmpty && isHers ? comers : ready
        guard !here.isEmpty else { return false }
        // 口令和「有理由开口」的三种轮着来
        if one == nil, wanted == nil {
            talks += 1
            if kind != nil || talks % 2 == 0, !ready.isEmpty, startChat(kind, in: world) { return true }
        }
        let turns = store.record.turns
        // 只算这个世界里有动物会做的口令，别的世界的不挡路
        let behaviors = Set(world.actors.values.map { $0.element.behavior ?? "walk" })
        // 「走到树那儿」排在最后，别的都玩过了才来
        let all = content.commands + (Friends.bundled?.goals(in: world.pack.id) ?? [])
        let open = TalkPlan.open(all.filter { c in behaviors.contains { c.fits($0) } }, turns: turns)
        let able = here.filter { one == nil || $0.element.id == one }
        let others = able.filter { $0.element.id != lastWho }
        guard let actor = (others.isEmpty ? able : others).randomElement(),
              case let near = open.filter({ $0.to == nil || Command.Move.way(to: $0.to ?? "", for: actor, in: world) != nil }),
              let command = all.first(where: { $0.id == wanted })
                ?? TalkPlan.next(for: actor.element.behavior, open: near,  turns: turns, last: lastCommand) else { return false }
        let e = actor.element
        let line = TalkPlan.line(command, noun: e.word, size: e.also == nil ? e.size : nil, turns: turns[command.id, default: 0]) {
            model.book.level($0) >= .m3
        }
        let known = near.filter { $0.fits(e.behavior) } + (near.contains(command) ? [] : [command])
        start(command, line: line, with: TalkAnimal(actor, in: world), known: known, noun: e.word, in: world)
        return true
    }

    private func start(_ command: Command, line: String, with one: TalkPartner, known: [Command], noun: String?, in world: World3D) {
        lastWho = one.id
        lastCommand = command.id
        begin(.turn(Turn(who: one.id, command: command, line: line))) { [weak self] in
            try await self?.play(command, line: line, with: one, known: known, noun: noun, in: world)
        }
    }

    private var turn: Turn? {
        get { if case .turn(let t) = stage { return t } else { return nil } }
        set { if let newValue, turn != nil { withAnimation(Ease.pop) { stage = .turn(newValue) } } }
    }

    private func play(_ command: Command, line: String, with one: TalkPartner, known: [Command], noun: String?, in world: World3D) async throws {
        guard let model, let content else { return }
        isSkipped = false
        isAgain = false
        partner = one
        one.listen(in: world)
        try await pause(1.3)

        picked = nil
        let words = known.map(\.say) + known.flatMap(\.hears) + [noun].compactMap { $0 }
        var done: Command?, spoke = false, isClear = false
        while !isSkipped {
            isAgain = false
            turn?.phase = .asking
            let ask = (command.word == nil ? content.ask : content.call).filled(["say": line, "word": noun ?? "", "zh": command.zh])
            let key = command.word == nil ? command.key : "talk:call"       // 名字早就会了，要帮的是这句话
            speak(ask.en, as: .host, key: key, chinese: ask.zh, symbols: Turn.symbols)
            for key in Set([key, command.key]) { model.book.heard(key, in: "talk") }
            try await untilSaid()
            guard !isSkipped else { break }
            let now = try await reply(among: known.map { ($0.id, $0.hears) }, wanted: command.id, words: words,
                                      opened: { turn?.phase = $0 ? .listening : .waiting }, heard: { if turn?.isHeard == false { turn?.isHeard = true } })
            if now.isAgain { continue }
            done = now.key.flatMap { id in known.first { $0.id == id } }
            spoke = now.spoke
            isClear = now.isClear
            break
        }

        // 听清了哪个就做哪个；听不清、没开口、点了一下，都做请她说的那个
        let act = done ?? command
        turn?.phase = .answering
        one.act(act, in: world)
        if spoke {
            model.sound.right()
            world.sparkle(at: one.center, size: one.size, colors: [])
        }
        // 它自己把这个词说出来，孩子又听到一遍对的
        if act.word != nil {
            let here = content.here.filled(["zh": act.zh])
            speak(here.en, as: .role(one.id), key: "talk:here", chinese: here.zh, told: here.told, symbols: ["heart.fill"])
            model.book.heard("talk:here", in: "talk")
        } else {
            speak(act.to == nil ? "\(act.say)! \(act.say)!" : "\(act.say)!", as: .role(one.id), key: act.key, symbols: ["heart.fill"])
            model.book.heard(act.key, in: "act")
        }
        if let done, isClear { note(done.key, at: done.word == nil ? "say" : Chat.Kind.call.rawValue) }
        // 没出声也没点，多半是走开了，不算玩过
        if act.word == nil, spoke || isSkipped || isHers {
            store.change {
                $0.turns[act.id, default: 0] += 1
                if spoke { $0.spoken[act.id, default: 0] += 1 }
            }
        }
        var left = 10.0
        while !one.isOver, left > 0 {
            try await pause(0.1)
            left -= 0.1
        }
        try await pause(0.6)
    }

    // MARK: 孩子点了什么

    /// 泡泡或者小动物：不想说也行，它照样做。
    func skip() { isSkipped = true }
    /// 左上角的返回：不玩了，镜头回到全景。
    func leave() {
        guard isActive else { return }
        run?.cancel()
        hushTalk()
        finish()
    }
    /// 主播正念着这里的题，也跟着停；别的玩法刚开口说的不动它。
    private func hushTalk() {
        if let lastLine { model?.hushHost(saying: lastLine) }
        lastLine = nil
        model?.hushRole()
    }
    /// 再听一遍。
    func again() { if turn?.phase == .listening || turn?.phase == .waiting { isAgain = true } }
    /// 二选一点了哪样、点了包裹。
    func choose(_ word: String) { if talkNow?.got == nil { picked = word } }

    /// 听清了她说的是哪个词，记下来，过几天换个场合再给她一次机会。
    private func note(_ word: String, at place: String) {
        let day = model?.book.today() ?? 0
        store.change { $0.note(word, at: place, on: day) }
    }

    /// 玩的时候点了世界里的东西。点主角算「不想说」；点别的就收场，照平常那样处理。返回 true 是这里管了。
    func tapped(_ id: String?) -> Bool {
        switch stage {
        case .none: return false
        case .turn(let turn) where turn.who == id:
            if turn.phase == .answering { return true }
            skip()
            return true
        case .chat(let now) where now.chat.kind == .guess && now.chat.id == id:
            // 点世界里那一只，和点包裹一样
            choose(now.chat.word)
            return true
        case .chat(let now) where now.who == id:
            model?.world?.pop(now.who)
            return true
        case .teach(let now) where now.lesson.item.id == id:
            model?.world?.pop(now.lesson.item.id)
            return true
        default:
            cancel()
            return false
        }
    }
}

// MARK: - 有理由开口：叫名字、二选一、猜包裹

extension TalkDirector {
    private var talkNow: Talk? {
        get { if case .chat(let t) = stage { return t } else { return nil } }
        set { if let newValue, talkNow != nil { withAnimation(Ease.pop) { stage = .chat(newValue) } } }
    }

    private func startChat(_ kind: Chat.Kind?, in world: World3D) -> Bool {
        guard let model, let content else { return false }
        func knows(_ word: String) -> Bool { model.book.level(word) >= .m2 }
        var here = ChatPlan.Here()
        let free = speakers
        here.animals = free.compactMap { a in a.element.word.flatMap { knows($0) ? (a.element.id, $0) : nil } }
        if !free.isEmpty { here.foods = Food.all.map(\.word).filter(knows) }
        here.things = world.pack.elements.compactMap { e in
            guard let word = e.word, knows(word), !e.isBackdrop, !e.isMany, world.awakeIDs.contains(e.id) else { return nil }
            return (e.id, word)
        }
        var rng = SystemRandomNumberGenerator()
        guard let chat = ChatPlan.next(here, said: store.record.said ?? [:], today: model.book.today(), last: lastChat, only: kind, using: &rng) else { return false }
        switch chat.kind {
        case .call:
            guard let actor = free.first(where: { $0.element.id == chat.id }) else { return false }
            let command = ChatPlan.call(chat.word, zh: actor.element.chinese)
            start(command, line: command.say + "!", with: TalkAnimal(actor, in: world), known: [command], noun: chat.word, in: world)
        case .choose:
            guard let actor = free.filter({ $0.element.id != lastWho }).randomElement() ?? free.first else { return false }
            lastWho = actor.element.id
            pictures = Dictionary(uniqueKeysWithValues: chat.options.compactMap { w in model.foodPicture(w).map { (w, $0) } })
            begin(.chat(Talk(chat: chat, who: actor.element.id))) { [weak self] in
                try await self?.play(chat, with: TalkAnimal(actor, in: world), name: actor.element.chinese, content: content, in: world)
            }
        case .guess:
            guard let id = chat.id, let element = world.pack.element(id), let picture = model.picture(of: id) else { return false }
            pictures = [chat.word: picture]
            welcomeBear()
            begin(.chat(Talk(chat: chat, who: Bear.id))) { [weak self] in
                try await self?.guess(chat, element: element, content: content, in: world)
            }
        }
        lastChat = chat.kind
        return true
    }

    /// "Apple or banana?" 说哪个、点哪个，它就吃哪个；都没有就自己挑一个。
    private func play(_ chat: Chat, with one: TalkPartner, name: String, content: TalkContent, in world: World3D) async throws {
        guard let model, chat.options.count == 2 else { return }
        clear()
        partner = one
        one.listen(in: world)
        try await pause(1.3)
        func zh(_ word: String) -> String { Food.find(word)?.zh ?? word }
        let a = chat.options[0], b = chat.options[1]
        let ask = content.choose.filled(["a": a.capitalizedFirst, "b": b, "az": zh(a), "bz": zh(b), "who": name])
        speak(ask.en, as: .role(one.id), key: "talk:choose", chinese: ask.zh, told: ask.told, symbols: ["fork.knife", "questionmark"])
        for word in ["talk:choose"] + chat.options { model.book.heard(word, in: "talk") }
        try await untilSaid(orPicked: true)
        let now = try await answer(among: chat.options)
        let got = now.key ?? picked ?? chat.word
        talkNow?.got = got
        finishTalk(now, at: .choose)
        world.sparkle(at: one.center, size: one.size, colors: [])
        one.act(Command(id: "eat", say: "", zh: "", move: .hop, behaviors: nil, hears: []), in: world)
        let yes = content.chosen.filled(["a": got.capitalizedFirst, "az": zh(got), "who": name])
        speak(yes.en, as: .role(one.id), key: "talk:chosen", chinese: yes.zh, told: yes.told, symbols: ["heart.fill"])
        for word in ["talk:chosen", got] { model.book.heard(word, in: "talk") }
        try await pause(0.6)
        talkNow?.isEaten = true
        try await untilSaid()
        try await pause(1)
    }

    /// 小熊拿着包裹，打开是她画过的东西："What is it?" 说了、点了，小熊就知道了；没人说，小熊自己想起来。
    private func guess(_ chat: Chat, element: WorldPack.Element, content: TalkContent, in world: World3D) async throws {
        guard let model else { return }
        clear()
        try await pause(0.9)
        speak(content.guess.en, as: Bear.speaker, key: "talk:guess", chinese: content.guess.zh, told: content.guess.told, symbols: ["shippingbox.fill", "questionmark"])
        model.book.heard("talk:guess", in: "talk")
        try await untilSaid(orPicked: true)
        let now = try await answer(among: [chat.word])
        talkNow?.got = chat.word
        finishTalk(now, at: .guess)
        let yes = content.guessed.filled(["a": chat.word.capitalizedFirst, "az": element.chinese])
        speak(yes.en, as: Bear.speaker, key: "talk:guessed", chinese: yes.zh, told: yes.told, symbols: ["heart.fill"])
        for word in ["talk:guessed", chat.word] { model.book.heard(word, in: "talk") }
        try await untilSaid()
        try await pause(1.2)
    }

    private func clear() {
        isSkipped = false
        isAgain = false
        picked = nil
    }

    private func answer(among words: [String]) async throws -> Reply {
        // 话没说完她就点好了
        guard picked == nil else { return Reply() }
        talkNow?.isOpen = true
        let now = try await reply(among: words.map { ($0, ChatPlan.hears($0)) }, wanted: nil, words: words,
                                  opened: { talkNow?.isListening = $0 }, heard: { if talkNow?.isHeard == false { talkNow?.isHeard = true } })
        talkNow?.isOpen = false
        talkNow?.isListening = false
        return now
    }

    private func finishTalk(_ now: Reply, at kind: Chat.Kind) {
        if now.spoke || picked != nil { model?.sound.right() }
        if let word = now.key, now.isClear { note(word, at: kind.rawValue) }
    }

    private func welcomeBear() {
        if let picture = Bear.picture { model?.join(Bear.id, picture: picture, look: Cast.bundled.look(of: Bear.speaker) ?? Cast.Role()) }
    }
}

// MARK: - 孩子当老师

extension TalkDirector {
    private func lesson(visit: Int) -> BearLesson? {
        guard let model, let pack = model.pack else { return nil }
        let items = pack.elements.compactMap { e -> BearLesson.Item? in
            guard let noun = e.word, !e.isInTheSky, !e.isMany, model.awakeIDs.contains(e.id), let art = model.store.art(world: pack.id, element: e.id),
                  let hex = art.mainColor, let color = PaintColor.find(hex)?.en else { return nil }
            let used = Array(art.fills.values) + art.log.filter { $0.tool != Tool.eraser.rawValue }.map(\.color)
            return BearLesson.Item(id: e.id, noun: noun, color: color, hex: hex, used: Set(used.compactMap(PaintColor.find).flatMap(\.looksLike)))
        }
        var seen = Set<String>()
        let palette = PaintColor.all.compactMap { c in c.en.map { BearLesson.Choice(en: $0, hex: c.hex) } }.filter { seen.insert($0.en).inserted }
        var rng = SystemRandomNumberGenerator()
        return BearLesson.next(items, palette: palette, heard: { model.book.level(Ladder.color($0)) >= .m2 }, lessons: store.record.lessons,
                           visit: visit, last: lastItem, using: &rng)
    }

    /// 小熊来请教一次。
    @discardableResult
    func teach() -> Bool {
        guard isFree, content != nil, let model, let world = model.world, let lesson = lesson(visit: store.record.visits),
              let element = world.pack.element(lesson.item.id) else { return false }
        store.change { $0.visits += 1 }
        welcomeBear()
        lastItem = lesson.item.id
        var now = Class(lesson: lesson)
        if lesson.remembers { now.mood = .proud }
        begin(.teach(now)) { [weak self] in try await self?.play(lesson, about: element, in: world) }
        return true
    }

    private var lessonNow: Class? {
        get { if case .teach(let c) = stage { return c } else { return nil } }
        set { if let newValue, lessonNow != nil { withAnimation(Ease.pop) { stage = .teach(newValue) } } }
    }

    /// 孩子点了一块颜料。
    func pick(_ choice: BearLesson.Choice) { if lessonNow?.isOpen == true { picked = choice.en } }

    private func play(_ lesson: BearLesson, about element: WorldPack.Element, in world: World3D) async throws {
        guard let model, let bear = content?.bear else { return }
        picked = nil
        let item = lesson.item
        if let actor = world.actors[item.id], actor.canPlay() {
            let role = Role(actor: actor, stories: world.stories, haste: 1)
            self.role = role
            actor.enterStage(role)
            role.then(.face(nil), .cue(TalkCue()))      // 站着让孩子看清楚，收场时放它走
        }
        world.focus(on: element, close: false)
        try await pause(0.9)

        guard let mistake = lesson.mistake else {
            // 报喜：小熊记得孩子教过的
            lessonNow?.got = BearLesson.Choice(en: item.color, hex: item.hex)
            world.pop(item.id)
            say(bear.remember, color: item.color, about: item, element: element, key: "teach:remember")
            model.book.heard(Ladder.color(item.color), in: "teach")
            model.sound.right()
            try await untilSaid()
            return try await pause(1.5)
        }
        say(bear.help, key: "teach:help")
        try await untilSaid()
        world.pop(item.id)
        say(bear.ask, color: mistake, about: item, element: element, key: "teach:ask")
        try await untilSaid()

        lessonNow?.isOpen = true
        var tries = 0, isTaught = false, time = 0.0
        var isListening = try await listen(for: lesson.choices.flatMap { [$0.en] + (content?.colors[$0.en] ?? []) })
        lessonNow?.isListening = isListening
        while time < Self.solveAfter {
            try await pause(0.08)
            time += 0.08
            var answer = picked
            picked = nil
            if isListening {
                answer = answer ?? TalkPlan.match(lines, among: lesson.choices.map { ($0.en, content?.colors[$0.en] ?? [$0.en]) }, wanted: item.color)
                // 开口了但听不清：当她教对了，不请她再说一遍
                if answer == nil, gate.isDone { answer = item.color }
                if answer != nil || time > Self.patience + 1 {
                    isListening = false
                    stopListening()
                    lessonNow?.isListening = false
                }
            }
            if time > Self.hintAfter, lessonNow?.isHinted == false { lessonNow?.isHinted = true }
            guard let answer else { continue }
            tries += 1
            if answer == item.color {
                isTaught = true
                break
            }
            // 选了别的颜色：小熊念一遍，回头再看看，对的那块亮起来。第二次还不是，小熊自己看出来，不一直问
            if tries >= 2 { break }
            lessonNow?.mood = .puzzled
            say(bear.hmm, color: answer, about: item, element: element, key: "teach:hmm")
            try await untilSaid()
            world.pop(item.id)
            lessonNow?.mood = .thinking
            lessonNow?.isHinted = true
        }
        if isListening { stopListening() }

        lessonNow?.isOpen = false
        lessonNow?.isListening = false
        lessonNow?.mood = .happy
        lessonNow?.got = BearLesson.Choice(en: item.color, hex: item.hex)
        model.sound.right()
        world.pop(item.id)
        say(bear.oh, color: item.color, about: item, element: element, key: Ladder.color(item.color))
        model.book.heard(Ladder.color(item.color), in: "teach")
        try await untilSaid()
        guard isTaught else { return try await pause(1) }
        store.change { $0.lessons[item.color, default: 0] += 1 }
        say(bear.thanks, key: "teach:thanks")
        try await untilSaid()
        try await pause(1.2)
    }

    /// 小熊说一句。
    private func say(_ line: TalkContent.Line, color: String? = nil, about item: BearLesson.Item? = nil, element: WorldPack.Element? = nil, key: String) {
        guard let model else { return }
        var words: [String: String] = [:]
        if let color, let item, let element {
            let name = PaintColor.all.last { $0.en == color }?.spokenName ?? ""
            words = ["color": color.capitalizedFirst, "zh": "\(name)的\(element.chinese)"]
            // {phrase} 在句子中间是小写，在开头是大写
            let phrase = "\(color) \(item.noun)", isAsking = line.en.contains("Is it {phrase}")
            words["phrase"] = isAsking ? Voice.named(phrase) : Voice.article(phrase).capitalizedFirst
        }
        let said = line.filled(words)
        speak(said.en, as: Bear.speaker, key: key, chinese: said.zh, told: said.told, symbols: ["paintpalette.fill"])
        if key.hasPrefix("teach:") { model.book.heard(key, in: "teach") }
    }
}

extension Role {
    func then(_ more: [Step]) { for step in more { then(step) } }
}
