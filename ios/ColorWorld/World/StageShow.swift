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
    /// 正等小动物走过来的是第几段。
    private var waiting: Int?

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
        task = Task { [weak self] in
            await act(now)
            guard let self, self.number == now else { return }
            self.end()
        }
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
        roles.forEach { $0.dismiss() }
        roles = []
        isOn = false
        onEnd()
        world?.aisle.close()
        if goesBack { lookBack() }
        back = nil
    }

    // MARK: 请上台

    /// 哪些小动物现在能来：涂好的、会走路的、没在忙。
    func free(in world: World3D) -> [String] { world.wishes.walkers.filter { world.actors[$0]?.canPlay() == true } }

    /// 这几只按好不好请排好：近的先来。过不去的在最后。
    func nearest(_ ids: [String], to spot: [Float], in world: World3D, last: String? = nil) -> [String] {
        let order = Nearby.order(world.walks(ids, to: SIMD2(spot[0], spot[1])), last: last)
        return order + ids.filter { !order.contains($0) }
    }

    /// 请它来。之后要做什么用 role.then 接着写。
    /// flying：正飞着、正游着的也请。to：要去的地方，离得远的走快一点，不让她干等。
    func call(_ who: String, in world: World3D, haste: Float = 2, flying: Bool = false, to spot: [Float]? = nil) -> Role? {
        guard let actor = world.actors[who], actor.canPlay(flying: flying) else { return nil }
        let quick = spot.flatMap { actor.seconds(to: SIMD2($0[0], $0[1])) }.map { Nearby.haste(for: $0) } ?? haste
        let role = Role(actor: actor, stories: world.stories, haste: max(haste, quick))
        actor.enterStage(role)
        roles.append(role)
        return role
    }

    // MARK: 镜头

    /// 看过去。她自己正转着就不抢。
    func look(at spots: [SIMD3<Float>]) {
        guard let world, !world.isHeld else { return }
        if back == nil { back = world.destination }
        world.relay.hands = false
        world.look(over: spots)
        world.aisle.open(spots)
    }

    /// 回到开始之前的地方。她自己动过镜头、去做别的了，就不替她转。
    func lookBack() {
        guard let back, let world, !world.relay.hands, !world.isHeld, Turns.Busy.stage.subtracting(mine).union(.hands).isDisjoint(with: model.busy) else { return }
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

    /// 等它走到 spot。半路上停下来的也算到了，镜头把它收进来，不对着空地说话。收场了、它走了才返回 false。
    func arrived(_ cue: TalkCue, _ role: Role, _ show: Int, at spot: [Float], view: [SIMD3<Float>]) async -> Bool {
        // 走完还要转过身来
        guard await wait(for: cue, role, show, most: Double(Self.walk) * 1.5 + 6) else { return false }
        if Geo.distance(role.actor.spot, SIMD2(spot[0], spot[1])) > 0.8 {
            let at = role.actor.entity.position
            look(at: view + [at, at + SIMD3<Float>(0, role.actor.height, 0)])
        }
        return true
    }

    /// 等一个信号，最多几秒。没等到、它走了，返回 false。
    func wait(for cue: TalkCue, _ role: Role, _ show: Int, most: Double = 6) async -> Bool {
        var waited = 0.0
        waiting = show
        defer { if waiting == show { waiting = nil } }
        while !cue.isGiven {
            guard await pause(0.05, show), !role.isGone, waited < most else { return false }
            waited += 0.05
        }
        return true
    }
}
