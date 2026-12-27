import AVFoundation
import SwiftUI
import UIKit

/// 会聊天的兔子：点一下开始，按住说话，点返回或者点别的地方结束。
/// 听写在这台 iPad 上做；说的话变成文字，和世界里有什么一起发给中转，回来的是兔子的话和声音。
/// 家长没打开、没配对、麦克风不能用时，它就是平常那只兔子，什么都不多出来。
@MainActor
final class Buddy: ObservableObject {
    enum Stage: Equatable {
        case none
        /// 等她按；正听她说；在想；在说；连不上，兔子睡着了。
        case ready, hearing, thinking, speaking, asleep
    }

    @Published private(set) var stage = Stage.none
    /// 她说话、兔子说话有多响，0–1。
    @Published private(set) var loudness: Float = 0
    /// 家长的开关，默认关。
    @Published private(set) var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "buddyOn") } }
    @Published var style = UserDefaults.standard.string(forKey: "buddyStyle") ?? "lively" { didSet { UserDefaults.standard.set(style, forKey: "buddyStyle") } }
    @Published private(set) var isPaired: Bool
    /// 给家长看的话：为什么打不开、为什么连不上。
    @Published private(set) var trouble: String?

    /// 聊天的那只是谁。
    private(set) var who: String?
    let store: BuddyStore
    private let link: BuddyLink
    private var ears: BuddyHearing
    private weak var model: AppModel?
    private var role: Role?
    private var cue = TalkCue()
    private var watch: Task<Void, Never>?, work: Task<Void, Never>?
    /// 她点过了，等兔子忙完。
    private var coming: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var memory = BuddyWire.Memory()
    private var pressed = Date(), touched = Date()
    /// 清空、关掉过几次：之前发出去还没回来的笔记就不要了。
    private var eras = 0
    /// 刚发生的事，说给兔子听一次；过几分钟就不算刚发生了。
    private var just: (text: String, at: Date)?

    /// 多久没人理就收场（秒）。
    static let quiet: TimeInterval = 60
    /// 按得太短，当成点了一下，不听。
    static let tap: TimeInterval = 0.35

    init(model: AppModel, store: BuddyStore, link: BuddyLink? = nil, ears: BuddyHearing? = nil) {
        self.model = model
        self.store = store
        let link = link ?? BuddyLink()
        self.link = link
        self.ears = ears ?? BuddyEars()
        isPaired = link.pass != nil
        isOn = UserDefaults.standard.bool(forKey: "buddyOn")
    }

    var isActive: Bool { stage != .none }
    /// 她点过了，兔子还没腾出空来：小故事马上散场。
    var isComing: Bool { coming != nil }
    private var canHear: Bool { !(ears is BuddyEars) || BuddyEars.missing.isEmpty && Listener.isAllowed }

    // MARK: 开始和结束

    /// 她点了涂好的小动物。是会聊天的那只、现在又能聊，就开始，返回 true。
    func start(_ element: WorldPack.Element, in world: World3D) -> Bool {
        guard isOn, isPaired, canHear, let model, model.voiceOn, model.may(.talk),
              let place = BuddyPlace.bundled, place.world == world.pack.id, place.element == element.id,
              let actor = world.actors[element.id] else { return false }
        coming?.cancel()
        guard actor.canPlay() else {
            // 正演着小故事，或者正在开心：请它早点忙完，几秒内一有空就过来
            world.pop(element.id)
            coming = Task { [weak self, weak world, weak actor] in
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled, let self, let world, let actor, let model = self.model,
                          model.world === world, model.may(.talk), !actor.canPlay() else { break }
                }
                guard !Task.isCancelled, let self else { return }
                self.coming = nil
                guard let world, self.model?.world === world, world.actors[element.id]?.canPlay() == true else { return }
                _ = self.start(element, in: world)
            }
            return true
        }
        model.makeWay()
        world.relay.hands = false
        who = element.id
        let role = Role(actor: actor, stories: world.stories, haste: 1.6), cue = TalkCue()
        actor.enterStage(role)
        role.then(.hop(aloud: true), .face(nil), .cue(cue))
        self.role = role
        self.cue = cue
        world.lookAtWisher(element.id)
        memory = BuddyWire.Memory()
        touched = Date()
        model.isListening = true      // 音乐、音效和别人的话都停下，一按就能听
        setStage(.ready)
        watch = Task { [weak self, weak world] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let world, let model = self.model, model.world === world, !model.mustStop(.talk), self.role?.isGone == false,
                      UIApplication.shared.applicationState == .active || Demo.isOn else { return self.cancel() }
                if self.stage == .hearing, Date().timeIntervalSince(self.pressed) > BuddyEars.longest { self.release() }
                if self.stage == .ready, Date().timeIntervalSince(self.touched) > Self.quiet { return self.leave() }
            }
        }
        return true
    }

    /// 聊天时点了世界里的东西。点兔子，它开心一下；点别的就收场，照平常那样处理。返回 true 是这里管了。
    func tapped(_ id: String?) -> Bool {
        guard isActive else {
            // 等兔子的时候点了别的：不等了
            coming?.cancel()
            coming = nil
            return false
        }
        if id == who, let id {
            model?.world?.pop(id)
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
        ears.stop()
        player?.stop()
        player = nil
        role?.dismiss()
        role = nil
        who = nil
        loudness = 0
        model?.isListening = false
        setStage(.none)
        if let world = model?.world, model?.board == nil {
            if looksAround { world.overview(around: nil, duration: 1.2) } else { world.relay.hands = true }
        }
        remember()
    }

    /// 聊完了挑几条记下来。做不成就算了，不打扰她。
    private func remember() {
        var old = memory
        old.notes = store.record.notes
        memory = BuddyWire.Memory()
        guard old.turns.count >= 2 else { return }
        let era = eras
        Task { [weak self, link, old] in
            guard let new = try? await link.notes(old), let self, self.eras == era else { return }
            self.store.change { $0.add(notes: new) }
        }
    }

    private func setStage(_ new: Stage) {
        withAnimation(Ease.pop) { stage = new }
        if let model, model.talking != isActive || new == .none { model.talking = isActive || model.talk.isActive }
    }

    // MARK: 按住说话

    /// 按下去。兔子正说着也可以插话。
    func press() {
        guard stage == .ready || stage == .speaking else { return }
        work?.cancel()
        player?.stop()
        player = nil
        pressed = Date()
        do {
            try ears.start(words: hints) { [weak self] loud in
                guard let self, self.stage == .hearing else { return }
                self.loudness = min(1, loud * 8)
            }
            setStage(.hearing)
        } catch {
            sleep(because: "麦克风或者离线听写没能打开。")
        }
    }

    func release() {
        guard stage == .hearing else { return }
        touched = Date()
        loudness = 0
        guard Date().timeIntervalSince(pressed) > Self.tap else {
            ears.stop()
            return setStage(.ready)
        }
        setStage(.thinking)
        work = Task { [weak self] in
            // 最后一个字常常压着松手的那一下
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, !Task.isCancelled else { return }
            let text = await self.ears.finish().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Task.isCancelled else { return }
            guard !text.isEmpty else { return self.setStage(.ready) }
            await self.ask(text)
        }
    }

    /// 「没听懂」按钮。
    func puzzled() {
        guard stage == .ready || stage == .speaking else { return }
        work?.cancel()
        player?.stop()
        player = nil
        touched = Date()
        setStage(.thinking)
        work = Task { [weak self] in await self?.ask("我听不懂") }
    }

    private func ask(_ text: String) async {
        var full = memory
        full.notes = store.record.notes
        do {
            let answer = try await link.talk(BuddyWire.Ask(heard: text, style: style, scene: scene(), memory: full))
            guard !Task.isCancelled else { return }
            just = nil
            memory = answer.memory
            trouble = nil
            store.change {
                // 要紧的事不留原话，只记哪一类
                if let round = answer.memory.turns.last, round.rabbit == answer.say { $0.add(round) }
                $0.add(cares: answer.care, on: LanguageBook.dayNumber(Date()))
            }
            try await speak(answer)
            touched = Date()
            setStage(.ready)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            sleep(because: Self.explain(error as? BuddyLink.Trouble ?? .server))
        }
    }

    private func speak(_ answer: BuddyWire.Answer) async throws {
        guard let data = answer.audio.flatMap({ Data(base64Encoded: $0) }), let player = try? AVAudioPlayer(data: data) else { throw BuddyLink.Trouble.server }
        player.isMeteringEnabled = true
        guard player.play() else { throw BuddyLink.Trouble.server }
        self.player = player
        setStage(.speaking)
        if let move = BuddyWire.move(for: answer.say, gentle: answer.gentle) { act(move) }
        while player.isPlaying {
            player.updateMeters()
            loudness = RecordedSpeech.open(decibels: player.averagePower(forChannel: 0))
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        loudness = 0
    }

    /// 做一个动作，做完站回来继续看着她。
    private func act(_ move: Command.Move) {
        guard let world = model?.world, let role, let actor = who.flatMap({ world.actors[$0] }) else { return }
        let next = TalkCue()
        role.then(move.steps(for: actor, in: world))
        role.then(.face(nil), .cue(next))
        cue.isGiven = true
        cue = next
    }

    /// 连不上：兔子睡着了，过一会儿收场，别的照样能玩。
    private func sleep(because why: String) {
        trouble = why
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

    // MARK: 告诉兔子世界里有什么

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
        return Array(Set(pack.elements.flatMap { [$0.word, $0.chinese].compactMap { $0 } } + PaintColor.all.compactMap(\.en))).sorted()
    }

    /// 演示用：当成家长打开了、配过对，她说什么都「听到」同一句，但连不上中转。
    func pretendOffline() {
        guard Demo.isOn else { return }
        ears = PretendBuddyEars()
        link.pretendPaired()
        isPaired = link.pass != nil
        isOn = true
        UserDefaults.standard.removeObject(forKey: "buddyOn")      // 不留给下一次演示
    }

    // MARK: 家长中心

    func setOn(_ on: Bool) {
        trouble = nil
        guard on else {
            isOn = false
            return drop()
        }
        let missing = BuddyEars.missing
        guard missing.isEmpty else {
            trouble = "这台 iPad 现在不能离线识别\(missing.joined(separator: "和"))，所以打不开。我们不会改用联网识别。可以到系统「设置 → 通用 → 键盘」里打开「启用听写」，加上中文和英语键盘，连着 Wi-Fi 等它下载好再试。"
            return
        }
        Task {
            if await Listener.ask() { isOn = true } else { trouble = "没有麦克风或语音识别的权限。可以到系统「设置 → App → ColorWorld」里打开。" }
        }
    }

    /// 收场，这次聊的也不再发出去记笔记。
    private func drop() {
        eras += 1
        memory = BuddyWire.Memory()
        just = nil
        cancel()
    }

    func pair(address: String, code: String) async {
        trouble = nil
        do {
            try await link.pair(address: address, code: code)
        } catch {
            let why = error as? BuddyLink.Trouble ?? .server
            trouble = why == .revoked ? Self.explain(.code) : Self.explain(why)
        }
        isPaired = link.pass != nil
    }

    func unpair() {
        drop()
        link.forget()
        isPaired = false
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
        store.change { $0 = BuddyRecord() }
    }

    nonisolated static func explain(_ trouble: BuddyLink.Trouble) -> String {
        switch trouble {
        case .notPaired: return "还没有配对。"
        case .revoked: return "这台 iPad 的配对已经作废，请重新配对。"
        case .code: return "配对码不对，或者已经过期。请重新要一个。"
        case .busy: return "用得太频繁，先停一会儿。平常聊天不会碰到；要是经常出现，请检查是不是别人拿到了配对。"
        case .money: return "阿里云的余额快用完了，兔子先不聊，免得欠费。"
        case .offline: return "没连上网络，或者中转的地址打不开。"
        case .server: return "中转或 DeepSeek 没有正常回答，过一会儿再试。"
        }
    }
}

/// 演示用的耳朵：不碰麦克风。
@MainActor
private final class PretendBuddyEars: BuddyHearing {
    func start(words: [String], level: @escaping @MainActor (Float) -> Void) throws { level(0.08) }
    func finish() async -> String { "我们来玩吧" }
    func stop() {}
}
