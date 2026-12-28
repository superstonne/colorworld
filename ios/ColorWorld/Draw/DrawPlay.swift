import RealityKit
import SwiftUI

/// 画什么就能玩什么：一张白纸随便画，画好了变成立体的，她选吃，还是坐。
/// 吃：两只小动物你一口我一口，真的越吃越少。坐：小动物跳上去绕一圈，别的站在旁边看。
/// 选哪个都行，没有对错；没人理就停在旁边，下次点它再玩。
@MainActor
final class DrawPlay: ObservableObject {
    typealias Use = DrawnShape.Use

    private static let walk = 14.0, nudge = 7.0
    private static let patience = 4
    /// 剩这么多就一口吃掉；最多咬几口。
    private static let crumbs: Float = 0.2
    private static let bites = 16
    private static let tune: [Double] = [0, 2, 4, 2, 5, 4, 2, 1].map { 523 * pow(2, $0 * 2 / 12) }

    /// 现在能选哪几样；空的就是没在问。
    @Published private(set) var choices: [Use] = []
    /// 等久了，哪一个跳一下。
    @Published private(set) var hinted: Use?

    let store: DrawStore
    private unowned let model: AppModel
    private lazy var show = StageShow(.draw, model: model)
    private weak var world: World3D?
    private var scene: DrawScene?
    /// 正在玩的；咬过没有；演完了，不用再停到一边去。
    private var toy: DrawnToy?
    private var isBitten = false
    private var eaters: [String] = []
    private var picked: Use?
    private var loading: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        store = DrawStore(works: model.store)
    }

    var isBusy: Bool { show.isOn }
    /// 白纸的按钮要不要亮着。
    var canDraw: Bool { world.map { DrawScene.canDraw(in: $0, awake: model.awakeIDs) } ?? false }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        self.world = world
        let scene = DrawScene(world: world)
        self.scene = scene
        world.draws = scene
        show.onEnd = { [weak self] in self?.cleanUp() }
        loading = Task { [weak self] in await self?.bringBack(to: world, scene) }
    }

    func leave() {
        loading?.cancel()
        loading = nil
        show.stop()
        scene?.leave()
        world?.draws = nil
        scene = nil
        world = nil
    }

    func stop() { show.stop() }

    func forget() {
        leave()
        store.forget()
    }

    /// 上次停在这儿的，进来以后一样一样摆回去。
    private func bringBack(to world: World3D, _ scene: DrawScene) async {
        while !world.hasRendered {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return }
        }
        for one in store.parked(in: world.pack.id).reversed() {
            try? await Task.sleep(nanoseconds: 400_000_000)
            // 她正画着、正玩着：等一等，不卡她
            while !Task.isCancelled, model.board != nil || show.isOn { try? await Task.sleep(nanoseconds: 500_000_000) }
            guard !Task.isCancelled, let at = one.parked, let engine = paper(for: one), let ink = DrawnInk(engine), let form = await Self.form(ink.ink, .ride), !Task.isCancelled,
                  let toy = DrawnToy(id: one.id, ink: ink, form: form, at: scene.floor(SIMD2(at[0], at[1])), yaw: 0, isLush: world.lush != nil) else { continue }
            guard let spot = scene.isFree(toy.spot) ? toy.spot : scene.lot(for: toy) else { continue }
            toy.place(at: scene.floor(spot))
            toy.isParked = true
            scene.add(toy)
            toy.grow(to: DrawScene.small)
        }
    }

    /// 鼓起来要算一会儿，放到后台。
    private static func form(_ ink: [Float], _ use: Use) async -> DrawnForm? {
        await Task.detached(priority: .userInitiated) { DrawnForm.make(ink, use) }.value
    }

    // MARK: 画

    func paper(for one: Drawn) -> PaperEngine? { Food.sheet(nil).map { store.open(one, sheet: $0) } }

    /// 画好了：先存好再演，中间去做别的也不会丢。
    func painted(_ one: Drawn, engine: PaperEngine) {
        guard let world, let scene, let ink = DrawnInk(engine) else { return }
        var new = one
        new.done = Date()
        store.save(new, engine: engine, done: true)
        store.keep(new)
        model.buddy.happened("她在白纸上随便画了一样东西，它变成立体的了")
        // 小故事还占着小动物也能开始：StageShow 会请它们过来
        show.begin(in: world) { [weak self] now in await self?.bring(new, ink, now, in: scene, isLush: world.lush != nil) }
    }

    /// 点中了停着的：再问一遍玩什么。
    func tapped(at point: CGPoint?, over entity: Entity? = nil) -> Bool {
        guard let point, let world, model.world === world, let scene, model.board == nil, model.quest == nil, model.passage == nil, !model.awakening, !model.isDelivering else { return false }
        let element = entity.flatMap { world.element(for: $0) }
        guard let hit = scene.touched(at: point, over: element.flatMap { world.actors[$0.id] }) else { return false }
        model.sound.tone(659, 0.12, volume: 0.1)
        // 台上是别人的事：只蹦一下，不插进去
        guard show.isFree else {
            hit.bump()
            return true
        }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in
            guard let self else { return }
            hit.isParked = false
            self.toy = hit
            hit.grow(to: 1)
            hit.bump()
            self.show.look(at: [hit.holder.position, hit.holder.position + SIMD3<Float>(0, 1, 0)])
            await self.play(hit, now, in: scene)
        }
        return true
    }

    /// 选吃，还是坐。
    func pick(_ use: Use) {
        guard show.isOn, choices.contains(use), picked == nil else { return }
        model.sound.tone(784, 0.15, volume: 0.12)
        picked = use
    }

    // MARK: 台上

    /// 收场，或者被打断：没吃的停到一边去，吃过的收走。
    private func cleanUp() {
        choices = []
        hinted = nil
        picked = nil
        for id in eaters { world?.actors[id]?.letGo() }
        eaters = []
        guard let toy, let scene, let world else { return self.toy = nil }
        self.toy = nil
        let home = world.pack.id
        if isBitten {
            toy.leave()
            store.park(toy.id, in: home, at: nil)
        } else {
            store.park(toy.id, in: home, at: scene.park(toy))
            // 多了先收走最早的；画还在「我的创作」里
            for old in scene.parked.dropLast(Drawn.most) {
                old.leave()
                store.park(old.id, in: home, at: nil)
            }
        }
        isBitten = false
    }

    /// 从纸上到世界里。
    private func bring(_ one: Drawn, _ ink: DrawnInk, _ now: Int, in scene: DrawScene, isLush: Bool) async {
        guard let form = await Self.form(ink.ink, .ride), show.isGoing(now) else { return }
        let ids = guests()
        guard let spot = scene.table(for: Array(ids.prefix(1)), wide: form.wide)?.middle ?? scene.center,
              let toy = DrawnToy(id: one.id, ink: ink, form: form, at: scene.floor(spot), yaw: scene.facing(from: spot), isLush: isLush) else { return }
        self.toy = toy
        isBitten = false
        scene.add(toy)
        show.look(at: [scene.floor(spot), scene.floor(spot) + SIMD3<Float>(0, 1, 0)])
        guard await show.pause(0.7, now) else { return }
        toy.grow(to: 1)
        model.sound.tone(880, 0.2, volume: 0.14, slide: 1318)
        guard await show.pause(0.35, now) else { return }
        scene.sparkle(toy, size: 1)
        say(Drawing.wow)
        guard await show.pause(0.6, now) else { return }
        await play(toy, now, in: scene)
    }

    /// 问玩什么，玩；坐完一圈再问，吃掉了、没人理就完了。
    private func play(_ toy: DrawnToy, _ now: Int, in scene: DrawScene) async {
        while show.isGoing(now) {
            guard await hasGuests(now) else { return }
            guard let use = await choose(now) else { return }
            switch use {
            case .eat: return await eat(toy, now, in: scene)
            case .ride: guard await ride(toy, now, in: scene) else { return }
            }
        }
    }

    /// 有没有能来的。刚演完、正高兴着的，等它们一会儿。
    private func hasGuests(_ now: Int) async -> Bool {
        for _ in 0..<40 {
            if !guests().isEmpty { return true }
            guard await show.pause(0.2, now) else { return false }
        }
        return false
    }

    private func choose(_ now: Int) async -> Use? {
        picked = nil
        choices = [.eat, .ride]
        defer {
            choices = []
            hinted = nil
        }
        var idle = 0.0, nudges = 0
        while picked == nil {
            guard await show.pause(0.1, now) else { return nil }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle > Self.nudge else { continue }
            idle = 0
            nudges += 1
            if nudges >= Self.patience { return nil }
            // 两个轮着跳一下，不偏着哪个
            hinted = nudges % 2 == 1 ? .eat : .ride
            guard await show.pause(0.5, now) else { return nil }
            hinted = nil
        }
        return picked
    }

    /// 谁来：现在有空的，小的在前，差不多大的每次换着来。
    private func guests() -> [String] {
        guard let world else { return [] }
        let free = show.free(in: world).shuffled()
        func size(_ id: String) -> Float { world.actors[id]?.size ?? 9 }
        let small = free.filter { size($0) < 1.3 }
        return small + free.filter { size($0) >= 1.3 }.sorted { size($0) < size($1) }
    }

    // MARK: 吃

    private func eat(_ toy: DrawnToy, _ now: Int, in scene: DrawScene) async {
        guard let world, let form = await Self.form(toy.ink, .eat), show.isGoing(now) else { return }
        // 先找两只能面对面站的，不行就一只自己吃
        let ids = guests()
        let pairs: [[String]] = ids.dropFirst().prefix(4).map { [ids[0], $0] }
        var table: DrawScene.Table?
        for some in pairs + ids.prefix(3).map({ [$0] }) where table == nil { table = scene.table(for: some, wide: form.wide) }
        guard let table else { return }
        toy.wear(form, in: world.lush)
        let lift = scene.height(of: toy, for: table.eaters), middle = scene.floor(table.middle)
        toy.hop(to: middle + SIMD3<Float>(0, lift, 0), yaw: table.turn)
        var here: [(eater: Eater, role: Role)] = []
        for eater in table.eaters {
            guard let role = show.call(eater.id, in: world, haste: 2) else { continue }
            role.then(.go(eater.spot), .face(table.middle), .run { _ in eater.isThere.isGiven = true }, eater.step)
            here.append((eater, role))
        }
        show.look(at: table.eaters.map { scene.floor($0.spot) } + [middle + SIMD3<Float>(0, lift + toy.height, 0)])
        for one in here { _ = await show.wait(for: one.eater.isThere, one.role, now, most: Self.walk, .exact) }
        guard show.isGoing(now) else { return }
        here.removeAll { !$0.eater.isThere.isGiven || $0.role.isGone }
        guard !here.isEmpty else { return }
        eaters = here.map { $0.eater.id }
        for turn in 0..<Self.bites {
            here.removeAll { $0.role.isGone }
            guard !here.isEmpty else { return }
            let eater = here[turn % here.count].eater, shape = toy.shape, side = eater.side, height = eater.mouth - lift
            let isLast = shape.left <= Self.crumbs || turn == Self.bites - 1
            // 下一口的样子边凑过去边算
            let next = Task.detached(priority: .userInitiated) { () -> (shape: DrawnShape, puff: Puff?) in
                let bitten = shape.bitten(from: side, near: height)
                return (shape: bitten, puff: isLast ? nil : bitten.puff())
            }
            scene.offer(toy, to: eater, at: table, lift: lift)
            guard await show.pause(0.35, now) else { return }
            eater.isBiting = true
            guard await show.pause(0.3, now) else { return }
            let after = await next.value
            guard show.isGoing(now) else { return }
            isBitten = true
            model.sound.tone(330 + 40 * Double(turn % 4), 0.07, volume: 0.14)
            scene.sparkle(at: scene.mouth(of: eater, at: table), size: 0.25, toy)
            eater.isBiting = false
            eater.chewing = 0.9
            guard let puff = after.puff else {
                toy.leave()
                break
            }
            toy.wear(bitten: after.shape, puff, in: world.lush)
            guard await show.pause(0.35, now) else { return }
        }
        store.park(toy.id, in: world.pack.id, at: nil)
        guard await show.pause(0.9, now) else { return }
        for one in here where !one.role.isGone { one.role.actor.hopForJoy() }
        say(Drawing.yummy, as: here.last?.eater.id, symbols: ["heart.fill"])
        _ = await show.calm(1.2, now)
    }

    // MARK: 坐

    /// 绕完一圈返回 true；没人来得了是 false。
    private func ride(_ toy: DrawnToy, _ now: Int, in scene: DrawScene) async -> Bool {
        guard let world, let who = guests().first, let lap = scene.lap(for: who) else { return false }
        if !toy.form.isRide {
            guard let form = await Self.form(toy.ink, .ride), show.isGoing(now) else { return false }
            toy.wear(form, in: world.lush)
        }
        let start = lap.at(0), eye = scene.eye, away = eye - start.spot
        guard let role = show.call(who, in: world, haste: 2),
              let foot = role.actor.footing(near: start.spot + away / max(simd_length(away), 0.01) * (0.4 + role.actor.wide / 2), within: 1) else { return false }
        toy.hop(to: scene.floor(start.spot), yaw: start.heading)
        let there = TalkCue(), ready = TalkCue(), riding = Riding(toy, actor: role.actor, eye: eye)
        role.then(.go(foot), .face(start.spot), .run { _ in there.isGiven = true }, .until(always: true) { _ in ready.isGiven }, riding.step, .until(always: true) { _ in false })
        // 挡在路上的先请到旁边去看，再请别的，最多三只
        let others = show.free(in: world).filter { $0 != who }.shuffled(), blocking = scene.inTheWay(of: lap.points, among: others)
        var seats: [SIMD2<Float>] = []
        for id in blocking + others.filter({ !blocking.contains($0) }) where seats.count < 3 {
            guard let seat = scene.stand(for: id, watching: lap, taken: seats), let one = show.call(id, in: world, haste: 2) else { continue }
            seats.append(seat)
            one.then(.go(seat), Watcher(toy).step)
        }
        show.look(at: lap.points.enumerated().filter { $0.offset % 8 == 0 }.map { scene.floor($0.element) } + [scene.floor(lap.center) + SIMD3<Float>(0, 1, 0)])
        guard await show.wait(for: there, role, now, most: Self.walk, .exact) else { return false }
        while toy.isMoving { guard await show.pause(0.1, now) else { return false } }
        toy.line(up: lap)
        toy.onLand = { [weak self] k in self?.model.sound.tone(Self.tune[k % Self.tune.count], 0.1, volume: 0.09) }
        ready.isGiven = true
        guard await show.pause(0.5, now) else { return false }
        say(Drawing.go, as: who)
        guard await show.wait(for: riding.isBack, role, now, most: 60, .acting) else { return false }
        scene.sparkle(toy, size: 0.8)
        role.actor.hopForJoy()
        say(Drawing.thanks, as: who, symbols: ["heart.fill"])
        guard await show.calm(0.8, now) else { return false }
        // 下一次换谁来都行：先让它们各玩各的
        for one in show.roles { one.dismiss() }
        return await show.pause(0.6, now)
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = []) {
        model.say(line.en, symbols: symbols, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "draw")
    }

    // MARK: 录像用

    /// 点一下停着的第一样。
    func demoTap() -> Bool {
        guard let world, let one = scene?.parked.last, let p = world.screenPoint(one.center, in: world.viewSize) else { return false }
        return tapped(at: p)
    }
}
