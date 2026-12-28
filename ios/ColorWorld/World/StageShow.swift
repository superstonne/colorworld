import Foundation

/// 台上的一段：请一只小动物来演，等它走到、等话说完、镜头看过去再回来。
/// 一次只有一段；她去做别的了，或者演不下去了，都从 end 收场。喷泉、游行这些玩法共用。
@MainActor
final class StageShow {
    private(set) var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            model.objectWillChange.send()
        }
    }
    private(set) weak var world: World3D?
    /// 请上台的，可以不止一只。
    private(set) var roles: [Role] = []
    /// 收场时：放下手上的东西。
    var onEnd: () -> Void = {}

    private unowned let model: AppModel
    /// 台上的是哪一件，别的事上来了就让开。
    private let mine: Turns.Busy
    private var task: Task<Void, Never>?
    private var number = 0
    /// 什么时候开始的。
    private var began = Date.distantPast
    private var back: CameraPose?
    /// 正等小动物走过来的是第几段；正等哪只。
    private var waiting: Int?
    private weak var comer: Role?
    private var kind = Waiting.coming
    /// 还没请上台、正等它腾出身来的那只。
    private var caller: String?
    /// 不能挡着的几处；不用让的那只。
    private var precious: [SIMD3<Float>] = []
    private weak var speaker: Role?
    /// 催过了，从什么时候算。
    private var hurried: Date?
    /// 还没说过话。
    private var isOpening = false
    /// 招呼的那一声还没说完：不算开口。
    private var isCalling = false
    private var watcher: Task<Void, Never>?
    /// 谁来是个秘密（猜帐篷里是谁）：等的时候不让它自己出声。
    var isSecret = false

    /// 等的是什么：走过来的，太久了可以停在半路接着演；非走到不可的（吃东西、骑上去），只应声不催；正在演的，不打扰。
    enum Waiting { case coming, exact, acting }

    init(_ mine: Turns.Busy, model: AppModel) {
        self.mine = mine
        self.model = model
    }

    /// 能不能开始：台上没有别的事。
    var isFree: Bool { Turns.Busy.stage.isDisjoint(with: model.busy) }

    /// 开始演。演完自己收场。
    func begin(in world: World3D, _ act: @escaping @MainActor (Int) async -> Void) {
        if isOn { end(goesBack: false) }
        // 正问着「它会不会」：先收了，不然两边一起说话
        model.stopAskingCan()
        self.world = world
        number += 1
        let now = number
        began = Date()
        isOn = true
        isOpening = true
        isCalling = false
        // 一点就有反应：先响一声，正演着的小故事让出来
        model.sound.tone(880, 0.1, volume: 0.1)
        world.stories.breakUp()
        // 刚涂好时排着队的庆祝和镜头也停下，不然演到一半镜头被它转走
        world.relay.pause()
        watcher = Task { [weak self] in await self?.watch(now) }
        task = Task { [weak self] in
            await act(now)
            guard let self, self.number == now else { return }
            self.end()
        }
    }

    /// 没人说话太久了：先招呼一声，再催走着的。演的那边什么都不用管。
    private func watch(_ now: Int) async {
        // 一开始别人的话还没说完的，不算它开口
        var quiet = Quiet(), last = Date(), isOthers = model.voice.isBusy
        while await pause(0.1, now) {
            let time = Date(), dt = time.timeIntervalSince(last), isTalking = model.voice.isBusy
            last = time
            clearView()
            if !isTalking {
                isCalling = false
                isOthers = false
            } else if !isCalling, !isOthers {
                isOpening = false
            }
            switch quiet.step(dt, isTalking: isTalking, isWaiting: waiting == now ? kind != .acting : isOpening) {
            case .call: hail()
            case .hurry where waiting == now && kind == .exact: hail()
            case .hurry:
                hurried = Date()
                for role in roles where !role.isGone { role.memo.isHurried = true }
            case nil: break
            }
        }
    }

    /// 走过来的那只应一声。
    private func hail() {
        let role = [comer].compactMap { $0 }.first { !$0.isGone } ?? roles.first { !$0.isGone }
        let who = isSecret ? nil : role?.actor.element ?? caller.flatMap { world?.pack.element($0) }, line = who == nil ? Coming.secret : Coming.me
        isCalling = true
        model.say(line.en, word: line.key, chinese: line.zh, told: who.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0.id) } ?? .host)
    }

    /// 她去做别的了：马上让开，镜头听她的。
    func stop() {
        guard isOn else { return }
        end(goesBack: false)
    }

    /// 又点了一次开始的那样东西：是不玩了。刚开始就连着点的，是手快多点了一下，不算；
    /// 小动物还在走过来，她等急了又点，也不算。
    /// 返回 true 是这一下当没点；false 是收场了，照平常那样处理。
    func quit() -> Bool {
        guard isOn else { return false }
        if Self.isImpatient(after: Date().timeIntervalSince(began), isWaiting: waiting == number) { return true }
        stop()
        return false
    }

    nonisolated static func isImpatient(after seconds: Double, isWaiting: Bool) -> Bool { isWaiting || seconds < 2.5 }

    private func end(goesBack: Bool = true) {
        number += 1
        task?.cancel()
        task = nil
        watcher?.cancel()
        watcher = nil
        isSecret = false
        comer = nil
        hurried = nil
        precious = []
        speaker = nil
        roles.forEach { $0.dismiss() }
        roles = []
        isOn = false
        onEnd()
        world?.aisle.close()
        if goesBack { lookBack() }
        back = nil
    }

    // MARK: 请上台

    /// 哪些小动物现在能来：涂好的、会走路的、没在忙。自己在演小故事的也能请过来。
    func free(in world: World3D) -> [String] { world.wishes.walkers.filter { world.canCome($0) } }

    /// 这几只按好不好请排好：近的先来。过不去的在最后。
    func nearest(_ ids: [String], to spot: [Float], in world: World3D, last: String? = nil) -> [String] {
        let order = Nearby.order(world.walks(ids, to: SIMD2(spot[0], spot[1])), last: last)
        return order + ids.filter { !order.contains($0) }
    }

    /// 请它来。之后要做什么用 role.then 接着写。
    /// flying：正飞着、正游着的也请。to：要去的地方，离得远的走快一点，不让她干等。
    func call(_ who: String, in world: World3D, haste: Float = 2, flying: Bool = false, to spot: [Float]? = nil) -> Role? {
        guard let actor = world.actors[who], world.canCome(who, flying: flying) else { return nil }
        let quick = spot.flatMap { actor.seconds(to: SIMD2($0[0], $0[1])) }.map { Nearby.haste(for: $0) } ?? haste
        let role = Role(actor: actor, stories: world.stories, haste: max(haste, quick))
        actor.enterStage(role)
        roles.append(role)
        // 头一个来的先叫一声
        if roles.count == 1, !isSecret { world.relay.play?(who, 0.22, 0) }
        return role
    }

    /// 几只一起请，各去离自己近的位置，不从镜头前面穿来穿去。返回的次序和 spots 一样；steps 是走到以后做什么。
    func gather(_ ids: [String], at spots: [[Float]], in world: World3D, _ steps: (Int, TalkCue) -> [Step]) -> [(role: Role, cue: TalkCue, place: Int)] {
        var from: [String: SIMD2<Float>] = [:]
        for id in ids { from[id] = world.actors[id]?.spot }
        var all: [(role: Role, cue: TalkCue, place: Int)] = []
        for (k, id) in Nearby.seats(from, at: spots.map { SIMD2<Float>($0[0], $0[1]) }).enumerated() {
            guard let id, let role = call(id, in: world, to: spots[k]) else { continue }
            let cue = TalkCue()
            role.then(.go(SIMD2<Float>(spots[k][0], spots[k][1]), within: Self.walk))
            steps(k, cue).forEach { role.then($0) }
            all.append((role: role, cue: cue, place: k))
        }
        return all
    }

    // MARK: 镜头

    /// 看过去。她自己正转着就不抢。
    func look(at spots: [SIMD3<Float>]) {
        guard let world, !world.isHeld else { return }
        if back == nil { back = world.destination }
        world.relay.hands = false
        world.look(over: spots)
        world.aisle.open(Aisle.filled(spots))
    }

    /// 这几样都要看得清（Framing.swift）：在画面里、够大、没被挡。现在就好的不动。返回镜头停在哪。
    @discardableResult
    func frame(_ things: [Framing.Thing], with hero: Framing.Thing? = nil, going: [String: SIMD2<Float>] = [:], besides: [Framing.Thing] = [], isFront: Bool = false) -> CameraPose? {
        guard let world, !world.isHeld, !things.isEmpty else { return nil }
        if back == nil { back = world.destination }
        world.relay.hands = false
        let pose = world.frame(things, with: hero, in: world.framing(going: going, besides: besides, isFront: isFront))
        world.aisle.open(things.flatMap { $0.spots })
        return pose
    }

    /// 她正要猜、要找、要数的东西：请上台的看客也不能挡着。挡着的放它走，旁边那条道会请它让开。keeping：正和她说话的那只，不动。
    func keepClear(_ spots: [SIMD3<Float>], keeping: Role) {
        precious = spots
        speaker = keeping
    }

    private func clearView() {
        guard let world, !precious.isEmpty else { return }
        for role in roles where !role.isGone && role !== speaker && !role.isAway && !role.isLeaping && world.aisle.isBlocked(precious, by: role.actor) {
            role.dismiss()
        }
    }

    /// 回到开始之前的地方。她自己动过镜头、去做别的了，就不替她转。盖着休息提醒、家长页的照样转回去，掀开时就是好的。
    func lookBack() {
        guard let back, let world, !world.relay.hands, !world.isHeld, Turns.Busy.stage.subtracting(mine).subtracting(.covered).union(.hands).isDisjoint(with: model.busy) else { return }
        world.goBack(to: back)
        self.back = nil
    }

    // MARK: 等

    func isGoing(_ show: Int) -> Bool { !Task.isCancelled && number == show && world != nil && model.world === world && !model.mustStop(mine) }

    /// 等几秒。收场了返回 false。
    func pause(_ seconds: Double, _ show: Int) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return isGoing(show)
    }

    /// 等话说完，再停几秒。
    func calm(_ seconds: Double, _ show: Int) async -> Bool {
        var quiet = 0.0
        while quiet < seconds {
            guard await pause(0.1, show) else { return false }
            quiet = model.voice.isBusy ? 0 : quiet + 0.1
        }
        return true
    }

    /// 走过来最多几秒，到时候还没到就在原地停下接着演：`.go(spot, within: StageShow.walk)`。
    nonisolated static let walk: Float = 10

    /// 等它走到 spot。半路上停下来的、等太久还没到的也算到了，镜头把它收进来，不对着空地说话。收场了、它走了才返回 false。
    func arrived(_ cue: TalkCue, _ role: Role, _ show: Int, at spot: [Float], view: [SIMD3<Float>]) async -> Bool {
        // 走完还要转过身来
        _ = await wait(for: cue, role, show, most: Double(Self.walk) * 1.5 + 6)
        guard isGoing(show), !role.isGone else { return false }
        if Geo.distance(role.actor.spot, SIMD2(spot[0], spot[1])) > 0.8 {
            let at = role.actor.entity.position
            look(at: view + [at, at + SIMD3<Float>(0, role.actor.height, 0)])
        }
        return true
    }

    /// 要请的正走不开（在桥上、跳在半空）：先应一声，等它下来。等到了返回 true。
    func hold(for who: String, _ show: Int, most: Double = 20, until isReady: @MainActor () -> Bool) async -> Bool {
        let start = Date()
        caller = who
        kind = .exact
        waiting = show
        hurried = nil
        defer {
            caller = nil
            if waiting == show { waiting = nil }
        }
        hail()
        while !isReady() || model.voice.isBusy {
            guard await pause(0.1, show), Date().timeIntervalSince(start) < most else { return false }
        }
        return true
    }

    /// 等一个信号，最多几秒。没等到、它走了，返回 false。安静太久会先招呼、再催它，见 watch。
    func wait(for cue: TalkCue, _ role: Role, _ show: Int, most: Double = 6, _ kind: Waiting = .coming) async -> Bool {
        _ = await wait(for: [(role: role, cue: cue, place: 0)], show, most: most, kind)
        return cue.isGiven && isGoing(show)
    }

    /// 等大家都到。走了的不等。都到了返回 true。
    func wait(for all: [(role: Role, cue: TalkCue, place: Int)], _ show: Int, most: Double, _ kind: Waiting = .coming) async -> Bool {
        let start = Date()
        self.kind = kind
        waiting = show
        hurried = nil
        defer {
            if waiting == show {
                waiting = nil
                comer = nil
            }
        }
        while let next = all.first(where: { !$0.cue.isGiven && !$0.role.isGone }) {
            comer = next.role
            guard await pause(0.05, show), Date().timeIntervalSince(start) < most else { return false }
            if let hurried, Date().timeIntervalSince(hurried) > Quiet.turn { return false }
        }
        return isGoing(show) && all.allSatisfy { $0.cue.isGiven }
    }
}
