import AVFoundation
import RealityKit
import SwiftUI
import UIKit
import simd

/// 会聊天的小伙伴：点一只涂好的、会动的，就和它聊；按住说话，点返回或者点别的地方结束，点另一只就换它来说。
/// 大家共用一份记忆、难度和小笔记，换的只是「我是谁」（Friends.swift）。
/// 听写在这台 iPad 上做；说的话变成文字，和世界里有什么一起发给中转，回来的是它的话、声音和要做的动作。
/// 家长没打开、没配对、麦克风不能用时，它们和平常一样，什么都不多出来。
@MainActor
final class Buddy: ObservableObject {
    enum Stage: Equatable {
        case none
        /// 等她按；正听她说；在想；在说；连不上，它睡着了。
        case ready, hearing, thinking, speaking, asleep
    }

    @Published private(set) var stage = Stage.none
    /// 她说话、它说话有多响，0–1。
    @Published private(set) var loudness: Float = 0
    /// 家长的开关，默认关。
    @Published private(set) var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "buddyOn") } }
    @Published var style = UserDefaults.standard.string(forKey: "buddyStyle") ?? "lively" { didSet { UserDefaults.standard.set(style, forKey: "buddyStyle") } }
    /// 它说完就自动听她说，不用按着；关掉就只有按住说话。
    @Published var isAuto: Bool { didSet { UserDefaults.standard.set(isAuto, forKey: "buddyAuto") } }
    /// 轮到她说了：麦克风开着，等她开口。
    @Published private(set) var isOpen = false
    @Published private(set) var isPaired: Bool
    /// 正在用包里带的配对码自动配对；刚自动配上了。
    @Published private(set) var isJoining = false
    @Published private(set) var hasJoined = false
    /// 家长看过说明、同意了没有。没同意就不能聊、不能配对。
    @Published private(set) var hasAgreed: Bool
    /// 正请家长看说明。
    @Published var isAsking = false
    /// 今天聊够了，今天不再聊。
    @Published private(set) var rest: BuddyRest?
    /// 给家长看的话：为什么打不开、为什么连不上。
    @Published private(set) var trouble: String?

    /// 给家长看的话：为什么听不到她说话。真的听到一句才消掉，聊天那边连得上也不算。
    @Published private(set) var deaf: String?
    /// 给家长看：上一次听出了什么。
    @Published private(set) var lately: String?

    /// 聊天的那只是谁。
    private(set) var who: String?
    let store: BuddyStore
    private let link: BuddyLink
    private var ears: BuddyHearing
    /// 安卓上每进一个世界换一个，苹果上一直是同一个。
    weak var model: AppModel?
    private var role: Role?
    private var cue = TalkCue()
    private var watch: Task<Void, Never>?, work: Task<Void, Never>?
    /// 这次聊天什么时候叫醒过中转。一次聊天只叫一回，等它过来时多点几下也不重发。
    private var woken: Date?
    /// 她点过了，等它忙完。
    private var coming: Task<Void, Never>?
    private var player: AVAudioPlayer?
    /// 不经过中转、自己说的那一句「没听清」：录过就放录音，没录就用系统朗读。
    private lazy var mouths: [LineSource] = [RecordedSpeech(), SystemSpeech()]
    private var said: LineSource?
    /// 连着几次没听出字。
    private var unclear = 0
    /// 自动收音时判断她开口没有、说完没有；太吵了，这次聊天改成按住说话。
    private var gate = BuddyGate()
    private var isNoisy = false
    /// 这一句是按着说的。
    private var isByHand = false
    /// 第几次听。上一次迟到的响度不算数。
    private var turn = 0
    /// 她哪一刻说完的、哪一刻出的字。记进听写记录，好看慢在哪里。
    private var clock: (over: Date, text: Date)?
    /// 大家共用的。换一只、换个世界都接着聊；隔了很久才从头来，只留小笔记和难度。
    private var memory = BuddyWire.Memory()
    /// 上次聊完是什么时候；还有几轮没拿去记笔记。
    private var ended = Date.distantPast
    private var fresh = 0
    /// 它走得到的地方：英文词 → 元素 id。
    private var places: [String: String] = [:]
    private var pressed = Date()
    /// 等她多久、说完要不要收场。
    private var pace = BuddyPace()
    /// 正在问中转的是哪种；她一开口就不等了的，先记着，没说成再问。
    private var asking: BuddyWire.Event?, cut: BuddyWire.Event?
    /// 睡着了，等这个信号叫醒。
    private var nap: TalkCue?
    /// 被叫出来做动作的那只。
    private var guest: Role?
    /// 清空、关掉过几次：之前发出去还没回来的笔记就不要了。
    private var eras = 0
    /// 刚发生的事，说给它听一次；过几分钟就不算刚发生了。
    private var just: (text: String, at: Date)?

    /// 隔了这么久再来，就不接着上次的话头了（秒）；最多带几轮话过去。
    static let stale: TimeInterval = 30 * 60
    static let most = 8
    /// 按得太短，当成点了一下，不听。
    static let tap: TimeInterval = 0.35
    /// 猜中的那个离它多远以内，镜头一起看。再远两个都小得看不清。
    static let reach: Float = 3.5

    init(model: AppModel?, store: BuddyStore, link: BuddyLink? = nil, ears: BuddyHearing? = nil) {
        self.model = model
        self.store = store
        let link = link ?? BuddyLink()
        self.link = link
        self.ears = ears ?? BuddyEars()
        isPaired = link.pass != nil
        isAuto = UserDefaults.standard.object(forKey: "buddyAuto") as? Bool ?? true
        let wasOn = UserDefaults.standard.bool(forKey: "buddyOn")
        isOn = wasOn
        // 有说明以前就打开、配好的，不拦；以后换新版说明时一样要看
        if wasOn, link.pass != nil, UserDefaults.standard.object(forKey: BuddyNotice.key) == nil { UserDefaults.standard.set(1, forKey: BuddyNotice.key) }
        hasAgreed = BuddyNotice.isAgreed()
        rest = BuddyRest.read()
        link.onStopped = { [weak self] in
            self?.isPaired = false
            self?.hasJoined = false
            self?.trouble = Self.explain(.stopped)
        }
    }

    var isResting: Bool { rest?.isOver(on: BuddyWire.day(Date())) == false }

    /// 家长点了「我同意」：记下是哪一版，接着打开。
    func agree() {
        guard let notice = BuddyNotice.bundled else { return }
        UserDefaults.standard.set(notice.version, forKey: BuddyNotice.key)
        hasAgreed = true
        isAsking = false
        setOn(true)
    }

    var isActive: Bool { stage != .none }
    /// 睡着了，等她叫醒。
    var isNapping: Bool { nap != nil }
    /// 它的嘴张多大，身体跟着动。
    var mouth: Float { stage == .speaking ? loudness : 0 }
    /// 她点过了，它还没腾出空来：小故事马上散场。
    var isComing: Bool { coming != nil }
    private var canHear: Bool { !(ears is BuddyEars) || BuddyEars.missing.isEmpty && Listener.isAllowed }

    // MARK: 开始和结束

    /// 她点了涂好的东西。是会动的、现在又能聊，就开始，返回 true。
    func start(_ element: WorldPack.Element, in world: World3D) -> Bool {
        guard isOn, hasAgreed || Demo.isOn, isPaired, !isResting, canHear, let model, model.voiceOn, model.may(.talk),
              element.kind == .actor, element.word != nil, let actor = world.actors[element.id] else { return false }
        if woken.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
            woken = Date()
            link.wake()
        }
        coming?.cancel()
        guard actor.canPlay(flying: true) else {
            // 正演着小故事，或者正在开心：请它早点忙完，几秒内一有空就过来
            world.pop(element.id)
            coming = Task { [weak self, weak world, weak actor] in
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled, let self, let world, let actor, let model = self.model,
                          model.world === world, model.may(.talk), !actor.canPlay(flying: true) else { break }
                }
                guard !Task.isCancelled, let self else { return }
                self.coming = nil
                guard let world, self.model?.world === world, world.actors[element.id]?.canPlay(flying: true) == true else { return }
                _ = self.start(element, in: world)
            }
            return true
        }
        model.makeWay()
        world.relay.hands = false
        who = element.id
        // 正在飞、正在海里游的，先回到落脚的地方停好，镜头到那里等它
        let isFlying = actor.medium == .air && !actor.isPerched
        let role = Role(actor: actor, stories: world.stories, haste: 1.6), cue = TalkCue()
        actor.enterStage(role)
        actor.surface()
        if isFlying { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        role.then(.hop(aloud: true), .face(nil), .cue(cue))
        self.role = role
        self.cue = cue
        world.lookAtWisher(element.id, at: isFlying ? actor.home : nil)
        places = Self.places(for: actor, in: world)
        if Date().timeIntervalSince(ended) > Self.stale {
            memory = BuddyWire.Memory()
            fresh = 0
        }
        if memory.step == nil { memory.step = store.record.step }
        pace = BuddyPace()
        unclear = 0
        isNoisy = false
        gate = BuddyGate()
        model.isListening = true      // 音乐、音效和别人的话都停下，一按就能听
        setStage(.ready)
        watch = Task { [weak self, weak world] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let world, let model = self.model, model.world === world, !model.mustStop(.talk), self.role?.isGone == false,
                      UIApplication.shared.applicationState == .active || Demo.isOn else { return self.cancel() }
                if self.stage == .hearing, Date().timeIntervalSince(self.pressed) > BuddyEars.longest { self.release() }
                guard self.stage == .ready else { continue }
                if self.pace.isTired() { return self.leave() }
                if self.pace.isDue() { self.send(.silence) }
            }
        }
        // 它先开口，不等她按
        send(.open)
        return true
    }

    /// 聊天时点了世界里的东西。点正在聊的那只，它动一下，也告诉它她点了；点别的就收场，照平常那样处理（点到另一只就换它来聊）。返回 true 是这里管了。
    func tapped(_ id: String?) -> Bool {
        guard isActive else {
            // 等它的时候点了别的：不等了
            coming?.cancel()
            coming = nil
            return false
        }
        if id == who, let id {
            model?.world?.pop(id)
            // 正说着、正想着的时候点，只动一下
            if stage == .ready {
                pace.touch()
                send(.tap)
            }
            return true
        }
        cancel()
        return false
    }

    /// 她点了返回，或者很久没说话：镜头回到全景。
    func leave() { finish(looksAround: true) }

    /// 她去做别的了：马上让开，镜头听她的。
    func cancel() { finish(looksAround: false) }

    private func finish(looksAround: Bool) {
        coming?.cancel()
        coming = nil
        guard isActive else { return }
        watch?.cancel()
        work?.cancel()
        shut("收场")
        ears.stop()
        hush()
        role?.dismiss()
        role = nil
        nap = nil
        guest?.dismiss()
        guest = nil
        asking = nil
        cut = nil
        who = nil
        ended = Date()
        woken = nil
        model?.world?.talk.turn(to: nil)
        loudness = 0
        model?.isListening = false
        setStage(.none)
        if let world = model?.world, model?.board == nil {
            if looksAround { world.overview(around: nil, duration: 1.2) } else { world.relay.hands = true }
        }
        remember()
    }

    /// 聊完了从新聊的里挑几条记下来，聊过的不再送一遍。做不成就算了，不打扰她。
    private func remember() {
        var old = memory
        old.notes = store.record.notes
        old.tab = store.record.tab
        old.game = nil
        old.turns = Array(old.turns.suffix(fresh))
        // 她没怎么开口就没什么可记的
        guard old.turns.filter({ !$0.she.isEmpty }).count >= 2 else { return }
        fresh = 0
        let era = eras
        Task { [weak self, link, old] in
            guard let new = try? await link.notes(old), let self, self.eras == era else { return }
            self.store.change {
                $0.add(notes: new.notes)
                $0.tab = new.tab ?? $0.tab
            }
        }
    }

    private func setStage(_ new: Stage) {
        withAnimation(Ease.pop) { stage = new }
        if let model, model.talking != isActive || new == .none { model.talking = isActive || model.talk.isActive }
    }

    // MARK: 自动收音

    /// 它说完了，轮到她：开着麦克风等她开口。hops：跳一下，告诉她「该你说啦」。
    private func open(hops: Bool = true) {
        guard isAuto, !isNoisy, stage == .ready, !isOpen else { return }
        turn += 1
        let mine = turn
        gate = BuddyGate(floor: gate.floor)
        do {
            try ears.start(words: hints, isWaiting: true) { [weak self] loud, seconds in self?.follow(loud, seconds, mine) }
        } catch { return deafen("麦克风或者离线听写没能打开。") }
        isOpen = true
        isByHand = false
        if hops, nap == nil, let actor = role?.actor { queue([.face(nil), .bounce(1, high: max(0.1, actor.height * 0.15))]) }
    }

    /// 不等了：关掉麦克风。
    private func shut(_ why: String) {
        guard isOpen else { return }
        isOpen = false
        turn += 1
        ears.stop()
        loudness = 0
        HearingLog.add("自动收音关了：\(why)；\(gate.brief)")
    }

    private func follow(_ loud: Float, _ seconds: Double, _ mine: Int) {
        guard mine == turn, isOpen || stage == .hearing else { return }
        loudness = BuddyEars.swell(loud)
        // 按住了就等她松手，不管停顿
        guard !isByHand else { return }
        switch gate.hear(loud, seconds) {
        case .none: break
        case .began:
            guard isOpen else { return }
            pace.hold()
            cut = nil
            isOpen = false
            pressed = Date()
            ears.begin()
            setStage(.hearing)
        case .paused: ears.hurry()
        case .resumed: ears.goOn()
        case .ended: release(because: gate.isTooLong ? "太长了" : "停下来了")
        }
    }

    // MARK: 按住说话

    /// 她还没说话，是它自己要开口：这时按下去也听她的。
    private var isPrompting: Bool { stage == .thinking && asking != nil && asking != .say }

    /// 按下去。它正说着也可以插话。
    func press() {
        if isOpen || stage == .hearing && !isByHand { return takeOver() }
        guard stage == .ready || stage == .speaking || isPrompting else { return }
        turn += 1
        isByHand = true
        cut = isPrompting ? asking : nil
        asking = nil
        pace.hold()
        work?.cancel()
        hush()
        pressed = Date()
        do {
            try ears.start(words: hints, isWaiting: false) { [weak self, mine = turn] loud, _ in
                guard let self, self.stage == .hearing, self.turn == mine else { return }
                self.loudness = BuddyEars.swell(loud)
            }
            setStage(.hearing)
        } catch {
            deafen("麦克风或者离线听写没能打开。")
        }
    }

    /// 自动收音开着的时候按住了：麦克风不关，接着用，同一句不听两遍。从这时起松手才算说完。
    private func takeOver() {
        isByHand = true
        cut = nil
        pace.hold()
        if isOpen {
            isOpen = false
            pressed = Date()
            ears.begin()
            setStage(.hearing)
        } else {
            ears.goOn()
            // 她已经在说了，点一下也算说完，不能当成没说
            pressed = min(pressed, Date().addingTimeInterval(-Self.tap - 0.05))
        }
    }

    func release() { release(because: "松手了") }

    private func release(because why: String) {
        guard stage == .hearing else { return }
        turn += 1
        let byHand = isByHand, spoken = gate.spoken
        // 自动听到的可能是别的声音，听出字才算她理它了
        if byHand { pace.touch() }
        loudness = 0
        HearingLog.add("说完了：\(why)" + (byHand ? "" : "；\(gate.brief)"))
        guard !byHand || Date().timeIntervalSince(pressed) > Self.tap else {
            ears.stop()
            if let cut { return send(cut) }
            return settle()
        }
        setStage(.thinking)
        let over = Date()
        clock = nil
        work = Task { [weak self] in
            // 最后一个字常常压着松手的那一下
            if byHand { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard let self, !Task.isCancelled else { return }
            let text: String
            do { text = try await self.ears.finish().trimmingCharacters(in: .whitespacesAndNewlines) } catch {
                guard !Task.isCancelled else { return }
                return self.deafen((error as? HearingFault)?.advice ?? "离线听写没能工作。")
            }
            guard !Task.isCancelled else { return }
            self.heard(text)
            self.clock = (over, Date())
            if !byHand {
                if text.isEmpty { return await self.missed(spoken) }
                self.pace.touch()
            }
            // 头一次没听清，请她再说一次；接连听不清就告诉中转，让它换个办法逗她说
            if text.isEmpty, self.cut == nil, self.unclear == 1 { return await self.sayAgain() }
            await self.ask(text.isEmpty ? self.cut ?? .silence : .say, text)
        }
    }

    /// 自动收音听到了声音，却没有字：可能是没听清，也可能是电视、别人在说话。头一次请她再说；再有就不出声，接着等；连着三次，这次聊天改成按住说话。
    private func missed(_ spoken: Double) async {
        if unclear >= 3 {
            isNoisy = true
            HearingLog.add("太吵了，这次聊天改成按住说话")
        }
        if unclear == 1, spoken >= 0.5 { return await sayAgain() }
        settle(hops: false)
    }

    /// 听完一次记一下，给家长看。家长中心「试一试」听完也算。
    func heard(_ text: String) {
        unclear = text.isEmpty ? unclear + 1 : 0
        lately = text.isEmpty ? "没听出字" : text
        guard !text.isEmpty else { return }
        if trouble == deaf { trouble = nil }
        deaf = nil
    }

    /// 听写用不了：不当成她没说话，去睡觉，把该开哪里告诉家长。
    private func deafen(_ why: String) {
        deaf = why
        lately = nil
        sleep(because: why)
    }

    static let again = "没听清，再说一次！"

    private func sayAgain() async {
        guard let model, let who else { return settle() }
        let speaker = Speaker.role(who)
        let line = SpokenLine(cue: UUID(), text: Self.again, language: .chinese, speaker: speaker, sound: model.voice.cast.sound(of: speaker))
        let end = TalkCue()
        said = mouths.first { $0.play(line, onStart: {}, onEnd: { end.isGiven = true }) }
        setStage(.speaking)
        model.world?.talk.turn(to: who)
        // 声音那边一直没报说完，也不卡住
        let start = Date()
        while !end.isGiven, said != nil, Date().timeIntervalSince(start) < 5 {
            loudness = said?.mouth ?? 0
            do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
        }
        guard !Task.isCancelled else { return }
        hush()
        loudness = 0
        settle()
    }

    /// 正在说的马上停。
    private func hush() {
        player?.stop()
        player = nil
        said?.stop()
        said = nil
    }

    /// 「没听懂」按钮。
    func puzzled() {
        guard stage == .ready || stage == .speaking else { return }
        work?.cancel()
        hush()
        pace.touch()
        send(.say, "我听不懂")
    }

    private func send(_ event: BuddyWire.Event, _ text: String = "") {
        shut("轮到它说")
        work?.cancel()
        asking = event
        pace.hold()
        setStage(.thinking)
        work = Task { [weak self] in await self?.ask(event, text) }
    }

    /// 这句说完了：该收场就收场，不然等她。
    private func settle(hops: Bool = true) {
        if pace.isOver { return leave() }
        pace.settle()
        setStage(.ready)
        open(hops: hops)
    }

    private func ask(_ event: BuddyWire.Event, _ text: String) async {
        guard !Task.isCancelled else { return }
        guard let me = card() else { return setStage(.ready) }
        asking = event
        pace.ask()
        var full = memory
        full.game = full.game ?? .object([:])
        full.turns = Array(full.turns.suffix(Self.most))
        full.notes = store.record.notes
        full.tab = store.record.tab
        do {
            let answer = try await link.talk(BuddyWire.Ask(heard: text, style: style, scene: scene(), memory: full, who: me, unit: model?.unit,
                                                               event: event, day: BuddyWire.day(Date()), record: store.record.learned ?? .object([:])))
            guard !Task.isCancelled else { return }
            let back = Date(), times = clock
            asking = nil
            cut = nil
            just = nil
            memory = answer.memory
            memory.game = answer.memory.game ?? full.game
            // 今天聊够了：说完这句就收场，今天不再聊
            if let why = answer.rest {
                let new = BuddyRest(day: BuddyWire.day(Date()), why: why)
                rest = new
                if !Demo.isOn { BuddyRest.write(new) }
            }
            pace.answered(wait: answer.wait, over: answer.over || answer.rest != nil)
            fresh += 1
            trouble = nil
            store.change {
                // 要紧的事不留原话，只记哪一类
                if let round = answer.memory.turns.last, round.rabbit == answer.say { $0.add(round) }
                $0.add(cares: answer.care, on: LanguageBook.dayNumber(Date()))
                $0.step = answer.memory.step ?? $0.step
                $0.tab = answer.memory.tab ?? $0.tab
                $0.learned = answer.record ?? $0.learned
            }
            try await speak(answer, able: me.can) {
                guard let times, event == .say, !text.isEmpty else { return }
                HearingLog.add(String(format: "说完到出字 %.2f 秒，出字到回答回来 %.2f 秒，回答回来到开口 %.2f 秒", times.text.timeIntervalSince(times.over),
                                      back.timeIntervalSince(times.text), Date().timeIntervalSince(back)))
            }
            // 等不到她、自己接着说的不算有人理，一直没人就按时收场
            if event != .silence { pace.touch() }
            settle()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            sleep(because: Self.explain(error as? BuddyLink.Trouble ?? .server))
        }
    }

    private func speak(_ answer: BuddyWire.Answer, able: [String], began: () -> Void = {}) async throws {
        guard let data = answer.audio.flatMap({ Data(base64Encoded: $0) }), let player = try? AVAudioPlayer(data: data) else { throw BuddyLink.Trouble.server }
        player.isMeteringEnabled = true
        guard player.play() else { throw BuddyLink.Trouble.server }
        self.player = player
        began()
        setStage(.speaking)
        model?.world?.talk.turn(to: who)
        perform(answer, able: able)
        while player.isPlaying {
            player.updateMeters()
            loudness = RecordedSpeech.open(decibels: player.averagePower(forChannel: 0))
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        // 她正好这时按下去插话，声音也停了：不能当成自己说完了，不然她这句就白说了
        try Task.checkCancellation()
        loudness = 0
    }

    /// 边说边做：先做动作，再亮出猜中的那个，最后摆好准备的样子。
    private func perform(_ answer: BuddyWire.Answer, able: [String]) {
        let action = BuddyWire.move(answer.action, gentle: answer.gentle, able: able, places: places)
        // 睡着的等到她下一句才醒；还叫它睡就接着睡
        if action?.move != .sleep { wake() }
        if let action { act(action.move, to: action.to) }
        guard !answer.gentle, nap == nil else { return }
        if let word = answer.reveal { reveal(word, doing: answer.show) }
        if let ready = answer.ready, able.contains(ready), let actor = role?.actor {
            queue([.face(nil), .bounce(1, high: max(0.1, actor.height * 0.15))])
        }
    }

    /// 接在后面做，做完站好看着她。
    private func queue(_ steps: [Step]) {
        guard let role else { return }
        let next = TalkCue()
        role.then(steps)
        role.then(.face(nil), .cue(next))
        cue.isGiven = true
        cue = next
    }

    private func wake() {
        nap?.isGiven = true
        nap = nil
    }

    /// 猜中了：转过去看着它，镜头把两个都收进来，它跳一下或者闪一下，再回来。
    /// show：叫它做的动作。它会、又有空才做，不然照旧跳一下。
    private func reveal(_ word: String, doing show: String?) {
        guard let model, let world = model.world, let who, let actor = world.actors[who] else { return }
        let all = world.pack.elements.filter { $0.word?.lowercased() == word.lowercased() && !$0.isBackdrop && world.entities[$0.id] != nil }
        guard let one = all.first(where: { model.awakeIDs.contains($0.id) && $0.id != who }) ?? all.first(where: { model.awakeIDs.contains($0.id) }) ?? all.first else { return }
        let id = one.id
        if let show, let move = Command.Move(rawValue: show), let other = world.actors[id], isAble(one, show) {
            if id == who { return act(move) }
            if model.awakeIDs.contains(id), world.canCome(id, flying: true) { return call(other, id, to: move, in: world) }
        }
        if id == who { return queue([.hop(aloud: true)]) }
        let isPainted = model.awakeIDs.contains(id), box = world.box(id), here = actor.entity.position
        let there = world.actors[id]?.entity.position ?? SIMD3<Float>(box.center.x, here.y, box.center.z)
        // 太远了收不进一个画面，就只转过去
        let isNear = simd_distance(SIMD2<Float>(here.x, here.z), SIMD2<Float>(there.x, there.z)) < Self.reach
        queue([.face(SIMD2<Float>(there.x, there.z)),
               .run { [weak world] _ in
                   guard let world, isNear else { return }
                   world.watch(who, over: [here, there])
               },
               .wait(0.9, always: true),
               .run { [weak world] _ in
                   guard let world else { return }
                   if isPainted { world.beckon(id) } else { world.pop(id) }
               },
               .wait(1.8, always: true),
               .run { [weak world] _ in
                   guard let world, isNear else { return }
                   world.lookAtWisher(who)
               }])
    }

    private func isAble(_ element: WorldPack.Element, _ act: String) -> Bool {
        Friends.able(element, card: element.word.flatMap { Friends.bundled?.cards[$0] }, commands: Command.all).contains(act)
    }

    /// 叫另一只做动作：它先站好，镜头转过来了再做；做完它接着过日子，镜头回来。
    private func call(_ other: Actor, _ id: String, to move: Command.Move, in world: World3D) {
        guard let who, let actor = world.actors[who] else { return }
        guest?.dismiss()
        // 正在飞的先回到落脚的地方，再从那里做
        let isFlying = other.medium == .air && !other.isPerched, here = actor.entity.position
        let there: SIMD3<Float> = isFlying ? other.home : other.entity.position
        let isNear = simd_distance(SIMD2<Float>(here.x, here.z), SIMD2<Float>(there.x, there.z)) < Self.reach
        let ways: [SIMD3<Float>] = isFlying ? [there + SIMD3<Float>(0, 0.8, 0)] : move.places(for: other, in: world)
        let helper = Role(actor: other, stories: world.stories, haste: 1.6), ready = TalkCue()
        guest = helper
        other.enterStage(helper)
        other.surface()
        if isFlying { helper.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        helper.then(.face(nil), .cue(ready), .run { [weak world] role in
            guard let world else { return }
            role.then(move.steps(for: role.actor, in: world))
        })
        queue([.face(SIMD2<Float>(there.x, there.z)),
               .run { [weak world] _ in
                   guard let world else { return }
                   // 离得远就只看做动作的那只，不然两只都小得看不清
                   if isNear { world.watch(who, over: [here, there] + ways) } else { world.watch(id, over: [there] + ways) }
               },
               .wait(0.9, always: true),
               .run { _ in ready.isGiven = true },
               // 最多看这么久，不让她干等
               .until(always: true) { [weak helper] role in helper?.isGone != false || role.memo.time > 8 },
               .run { [weak world] _ in
                   guard let world else { return }
                   world.lookAtWisher(who)
               }])
    }

    /// 做一个动作，做完站回来继续看着她。
    private func act(_ move: Command.Move, to goal: String? = nil) {
        guard let world = model?.world, let role, let who, let actor = world.actors[who] else { return }
        if move == .sleep {
            guard nap == nil else { return }
            let up = TalkCue()
            nap = up
            // 一直睡到她叫醒；睡太久自己醒了的，下次还能再睡
            return queue([.sleep { _ in up.isGiven }, .run { [weak self] _ in
                guard let self, self.nap === up else { return }
                self.nap = nil
            }, .hop(aloud: true)])
        }
        let next = TalkCue(), way = move.places(for: actor, in: world, to: goal)
        role.then(move.steps(for: actor, in: world, to: goal))
        // 要跑一段、飞一圈：镜头退到整段路都看得见，做完再凑近
        if !way.isEmpty {
            world.watch(who, over: way)
            role.then(.run { [weak world] _ in world?.lookAtWisher(who) })
        }
        role.then(.face(nil), .cue(next))
        cue.isGiven = true
        cue = next
    }

    /// 连不上：它睡着了，过一会儿收场，别的照样能玩。
    private func sleep(because why: String) {
        trouble = why
        shut("睡着了")
        ears.stop()
        loudness = 0
        setStage(.asleep)
        act(.sleep)
        work = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    // MARK: 告诉它世界里有什么、它是谁

    /// 走得到的地方。同一个词有几处时用第一处。
    private static func places(for actor: Actor, in world: World3D) -> [String: String] {
        guard actor.element.behavior == "walk" else { return [:] }
        return (Friends.bundled?.goals(in: world.pack.id) ?? []).reduce(into: [:]) { all, goal in
            guard let to = goal.to, let word = goal.hears.dropFirst().first, all[word] == nil, Command.Move.way(to: to, for: actor, in: world) != nil else { return }
            all[word] = to
        }
    }

    private func card() -> BuddyWire.Who? {
        guard let model, let world = model.world, let element = who.flatMap({ world.pack.element($0) }) else { return nil }
        return Self.card(element, color: BuddyWire.colorName(model.store.art(world: world.pack.id, element: element.id)?.mainColor), places: places.keys.sorted(), wears: model.wardrobe.wears(element.id))
    }

    /// 「我是谁」这一张。
    static func card(_ element: WorldPack.Element, color: String, places: [String], wears: [Wear.Worn], friends: Friends? = Friends.bundled, commands: [Command] = Command.all) -> BuddyWire.Who? {
        guard let word = element.word else { return nil }
        let card = friends?.cards[word], able = Friends.able(element, card: card, commands: commands)
        return BuddyWire.Who(en: word, zh: element.chinese, name: card?.name, color: color, note: card?.note, can: able + (places.isEmpty ? [] : ["go"]),
                             cannot: friends?.unable(element, able: able) ?? [], likes: card?.likes, places: places, wears: wears)
    }

    /// 世界里刚发生的事，例如「她刚把小猫涂成绿色」。
    func happened(_ text: String) { just = (text, Date()) }

    private func scene() -> BuddyWire.Scene {
        guard let model, let world = model.world else { return BuddyWire.Scene(place: "", time: "白天", things: [], just: "") }
        let things = BuddyWire.things(world.pack.elements) { id in
            let art = model.store.art(world: world.pack.id, element: id)
            return art?.isAwake == true ? BuddyWire.colorName(art?.mainColor) : nil
        }
        let fresh = just.flatMap { Date().timeIntervalSince($0.at) < 300 ? $0.text : nil }
        return BuddyWire.Scene(place: world.pack.name, time: model.days.light.night > 0.5 ? "晚上" : "白天", things: things, just: fresh ?? "")
    }

    /// 可能会说到的词，听写时给系统参考。
    private var hints: [String] {
        guard let pack = model?.world?.pack else { return [] }
        let moves = Friends.acts + ["can", "can't", "It can", "I can", "Can you", "yes", "no", "wake up"]
        var all = Set(moves)
        for one in pack.elements { all.formUnion([one.word, one.chinese].compactMap { $0 }) }
        all.formUnion(PaintColor.all.compactMap(\.en))
        return all.sorted()
    }

    /// 演示用：当成家长打开了、配过对，她说什么都「听到」同一句，但连不上中转。
    func pretendOffline(hearing text: String = "我们来玩吧") {
        guard Demo.isOn else { return }
        ears = PretendBuddyEars(text: text)
        link.pretendPaired()
        isPaired = link.pass != nil
        isOn = true
        UserDefaults.standard.removeObject(forKey: "buddyOn")      // 不留给下一次演示
    }

    /// 测试用：换一双耳朵，听到这句、什么也没听清，或者系统的听写坏了。
    /// levels 是自动收音时听到的响度，每个 0.1 秒，只放一遍。
    func pretendEars(hearing text: String = "", fault: HearingFault? = nil, levels: [Float] = []) {
        guard Demo.isOn else { return }
        shut("换耳朵")
        ears = PretendBuddyEars(text: text, fault: fault, levels: levels)
        open()
    }

    // MARK: 家长中心

    func setOn(_ on: Bool) {
        trouble = nil
        deaf = nil
        guard on else {
            isOn = false
            return drop()
        }
        guard hasAgreed else {
            isAsking = true
            return
        }
        let missing = BuddyEars.missing
        guard missing.isEmpty else {
            trouble = "这台设备 现在不能离线识别\(missing.joined(separator: "和"))，所以打不开。我们不会改用联网识别。可以到系统「设置 → 通用 → 键盘」里打开「启用听写」，加上中文和英语键盘，连着 Wi-Fi 等它下载好再试。"
            return
        }
        Task {
            if await Listener.ask() {
                isOn = true
                Task { await BuddyDictation.prepare() }
                await join()
            } else { trouble = "没有麦克风或语音识别的权限。可以到系统「设置 → App → ColorWorld」里打开。" }
        }
    }

    /// 演示、测试用：不联网，回答由这边现编。
    func pretend(hearing text: String = "我们来玩吧", _ answer: @escaping @MainActor (BuddyWire.Ask) -> BuddyWire.Answer) {
        guard Demo.isOn else { return }
        pretendOffline(hearing: text)
        link.pretend = answer
    }

    /// 演示用：它先开口、摆好准备的样子；她说一句就换一个它会的动作；等久了叫另一只跑一圈，或者指一样东西给她看；说完第二句收场。
    func pretendChat() {
        var round = 0, said = 0
        pretend { ask in
            guard ask.event == .say else {
                if ask.event == .open { said = 0 }
                let painted = ask.scene.things.filter { !$0.color.isEmpty && $0.en != ask.who.en }
                // 头一只叫小狗、小猫去跑，后面的指东西
                let runner = round == 0 ? painted.first { ["dog", "cat"].contains($0.en) }?.en : nil
                let thing = painted.isEmpty ? nil : painted[round % painted.count].en
                let ready = ask.event == .open ? ask.who.can.first : nil, reveal = ask.event == .silence ? runner ?? thing : nil
                let show = reveal != nil && runner != nil ? "run" : nil
                DemoLog.step("\(ask.who.zh) \(ask.event.rawValue)：准备 \(ready ?? "")，指 \(reveal ?? "")，叫它 \(show ?? "")")
                return BuddyWire.Answer(say: [BuddyWire.Line(en: "I'm a \(ask.who.en)!")], audio: Demo.silence(seconds: 3).base64EncodedString(), gentle: false, care: [],
                                        memory: ask.memory, record: ask.record, ready: ready, reveal: reveal, show: show, wait: ask.event == .open ? 2 : nil)
            }
            said += 1
            let able = ask.who.can, move = able.isEmpty ? "" : able[round % able.count], to = move == "go" ? ask.who.places.first : nil
            round += 1
            let say = [BuddyWire.Line(en: "I'm a \(ask.who.en)! \(move)!")], action = BuddyWire.Action(move: move, to: to)
            var memory = ask.memory
            memory.turns.append(BuddyWire.Round(she: ask.heard, rabbit: say, who: ask.who.zh, act: [move, to].compactMap { $0 }.joined(separator: " ")))
            DemoLog.step("\(ask.who.zh)（\(ask.who.color)）记得 \(ask.memory.turns.count) 轮，做：\(move) \(to ?? "")；会 \(able.joined(separator: "、"))；不会 \(ask.who.cannot.joined(separator: "、"))")
            return BuddyWire.Answer(say: say, action: action, audio: Demo.silence(seconds: 5).base64EncodedString(), gentle: false, care: [], memory: memory, record: ask.record, over: said >= 2)
        }
    }

    /// 收场，这次聊的也不再发出去记笔记。
    private func drop() {
        eras += 1
        memory = BuddyWire.Memory()
        fresh = 0
        just = nil
        cancel()
    }

    /// 包里带的配对码用过没有：配上了，或者中转说它不对、过期，就不再用它。换了新码的包可以再试。
    private static let usedKey = "buddyUsedCode"

    func canJoin(_ packed: BuddyLink.Packed? = BuddyLink.builtIn) -> Bool {
        guard isOn, hasAgreed, !isPaired, !isJoining, let code = packed?.code else { return false }
        return UserDefaults.standard.string(forKey: Self.usedKey) != code
    }

    /// 家长打开了开关、还没配对、包里带着配对码：自己配上，不用输字。没连上网不算用掉，下次再试。
    func join(_ packed: BuddyLink.Packed? = BuddyLink.builtIn) async {
        guard canJoin(packed), let packed, let code = packed.code else { return }
        isJoining = true
        defer { isJoining = false }
        trouble = nil
        do {
            try await link.pair(address: packed.address.absoluteString, code: code, agreed: agreedVersion)
            hasJoined = true
            clearRest()
        } catch {
            let why = error as? BuddyLink.Trouble ?? .server
            trouble = why == .revoked ? Self.explain(.code) : Self.explain(why)
            guard why == .code || why == .revoked else { return }
        }
        UserDefaults.standard.set(code, forKey: Self.usedKey)
        isPaired = link.pass != nil
    }

    private var agreedVersion: Int? { hasAgreed ? BuddyNotice.bundled?.version : nil }

    /// 配上了返回 true。
    @discardableResult
    func pair(address: String, code: String) async -> Bool {
        trouble = nil
        var isDone = false
        do {
            try await link.pair(address: address, code: code, agreed: agreedVersion)
            isDone = true
            clearRest()
        } catch {
            let why = error as? BuddyLink.Trouble ?? .server
            trouble = why == .revoked ? Self.explain(.code) : Self.explain(why)
        }
        isPaired = link.pass != nil
        return isDone
    }

    /// 换了一家的配对码，之前那家聊够了不算。
    private func clearRest() {
        rest = nil
        BuddyRest.write(nil)
    }

    func unpair() {
        drop()
        link.forget()
        isPaired = false
        hasJoined = false
    }

    /// 试一下连不连得上。返回给家长看的话。
    func check() async -> String {
        let began = Date()
        do {
            try await link.hello()
            trouble = nil
            return String(format: "连上了，用了 %.1f 秒", Date().timeIntervalSince(began))
        } catch { return Self.explain(error as? BuddyLink.Trouble ?? .server) }
    }

    /// 清空作品和记录时，聊过的也一起清。
    func forget() {
        drop()
        store.change { $0 = BuddyRecord(tab: $0.tab) }
    }

    nonisolated static func explain(_ trouble: BuddyLink.Trouble) -> String {
        switch trouble {
        case .notPaired: return "还没有配对。"
        case .revoked: return "这台设备 的配对已经作废，请重新配对。"
        case .stopped: return "这台设备的聊天已经停用。想接着用，请找给您配对码的人。"
        case .agree: return "配对前，请先看完说明并同意：把上面的开关关掉再打开，就会出来。"
        case .code: return "配对码不对，或者已经过期。请重新要一个。"
        case .busy: return "用得太频繁，先停一会儿。平常聊天不会碰到；要是经常出现，请检查是不是别人拿到了配对。"
        case .money: return "阿里云的余额快用完了，小伙伴先不聊，免得欠费。"
        case .offline: return "没连上网络，或者中转的地址打不开。"
        case .server: return "中转或 DeepSeek 没有正常回答，过一会儿再试。"
        }
    }
}

/// 演示用的耳朵：不碰麦克风。
@MainActor
private final class PretendBuddyEars: BuddyHearing {
    private let text: String, fault: HearingFault?
    private var levels: [Float], play: Task<Void, Never>?
    init(text: String, fault: HearingFault? = nil, levels: [Float] = []) {
        self.text = text
        self.fault = fault
        self.levels = levels
    }
    func start(words: [String], isWaiting: Bool, level: @escaping @MainActor (Float, Double) -> Void) throws {
        play?.cancel()
        guard isWaiting else { return level(0.08, 0.1) }
        let all = levels
        levels = []
        play = Task {
            for loud in all {
                try? await Task.sleep(nanoseconds: 10_000_000)
                guard !Task.isCancelled else { return }
                level(loud, 0.1)
            }
        }
    }
    func begin() {}
    func hurry() {}
    func goOn() {}
    func finish() async throws -> String {
        if let fault { throw fault }
        return text
    }
    func stop() { play?.cancel() }
}
