import RealityKit
import UIKit

/// 涂色接力：涂好一个，它的颜色在世界里散开，再把孩子的目光带到下一个。
/// 会动的跑过去带路，不会动的把下一个请过来（蝴蝶飞来停在涂好的花上）。谁带到谁写在内容包的 leads 里，没写的就近找。
/// 先在浏览器里调好再搬过来的，数字和 playground/src/rules.js 的 relay 一致。
@MainActor
final class Relay {
    /// 颜色散开几米；光点每秒飞几米；下一个原地等多久；多近的动物会自己走过来；请来的动物最多等几秒、从几米外进画面。
    private static let reach: Float = 2.4, orbSpeed: Float = 3, patience: Float = 14, visit: Float = 4, late: Float = 2.1, enter: Float = 3
    /// 隔几秒招呼一次；孩子几秒没动就伸出小手。
    private static let nudgeEvery: Float = 8, hintAfter: Float = 9
    /// 涂好几个就歇一口气看看整个世界，歇几秒才请下一个；有故事的两个（兔子和花）近看几秒再退远。
    private static let chapter = 4, breath: Float = 11, linger: Float = 3.4

    private unowned let world: World3D
    private var pack: WorldPack { world.pack }
    private var wash = WashInk()
    /// 图变了还没传；再过几秒才能传。晕得很慢，一秒传 30 次就看不出一格一格的。
    private var isWet = false, washWait: Float = 0
    private static let washBeat: Float = 0.03
    /// 每样涂好的东西用了哪些颜色。
    private var colors: [String: [SIMD3<Float>]] = [:]
    private var waits: [(time: Float, act: @MainActor () -> Void)] = []
    /// 波还没到的小东西，到了就弹一下。
    private var ripples: [(id: String, time: Float)] = []
    private var orb: Entity?
    private var flight: Flight?
    /// 正在带路的那只，走过的地方留下它的颜色。
    private var leader: (actor: Actor, color: SIMD3<Float>, last: SIMD3<Float>)?
    private var meeting: (at: SIMD3<Float>, runner: Actor?, room: Float)?
    /// 刚涂好的那个，还没庆祝、还没交棒。
    private var fresh: (id: String, isFirst: Bool, celebrated: Bool)?
    private var last: String?
    private var partied = false
    /// 这次打开以后新涂好了几个。
    private(set) var count = 0
    /// 这一棒是内容包里写好的小故事。
    private var isStory = false
    private var idle: Float = 0
    private var nudge: Float = 0
    private var time: Float = 0
    /// 孩子自己动了镜头，这一棒就不再替她转镜头。
    var hands = false
    /// 请出了下一个（刚打开世界时那次不算）。
    var onInvite: ((String) -> Void)?
    /// 台上有别的事：先不催她涂下一个。
    var isStageTaken: (() -> Bool)?
    /// 放一个声音：名字、音量、几秒后。
    var play: ((String, Float, Double) -> Void)?

    /// 从涂好的飞向下一个的光点。
    private struct Flight {
        let from: SIMD3<Float>
        let id: String
        let seconds: Float
        /// 自己会过来的：光点升到花上面等它。
        let guest: Actor?
        let over: SIMD3<Float>
        var time: Float = 0
        var wait: Float
    }

    init(world: World3D) { self.world = world }

    // MARK: 开始

    /// 打开世界：涂过的东西周围已经染着颜色，再请第一个。
    func begin(painted: [String: CGImage]) {
        for (id, image) in painted where world.awakeIDs.contains(id) {
            let found = WashInk.colors(of: image)
            colors[id] = found
            let p = world.middle(of: id)
            wash.spread(at: SIMD2(p.x, p.z), reach: reach(of: id), colors: found)
        }
        while wash.step(1.0 / 30) {}
        Wash.upload(wash)
        partied = pack.heroIDs.allSatisfy(world.awakeIDs.contains)
        let first = pack.first ?? pack.heroIDs.first ?? ""
        call(world.entities[first] != nil && !world.awakeIDs.contains(first) ? first : choose(after: first))
    }

    private func reach(of id: String) -> Float { Self.reach * min(max(0.55 + world.length(of: id) * 0.45, 0.6), 1) }

    private func later(_ seconds: Float, _ act: @escaping @MainActor () -> Void) { waits.append((seconds, act)) }

    /// 没有事在忙，孩子也歇了几秒：小动物可以开口许愿了。
    var isQuiet: Bool { waits.isEmpty && flight == nil && fresh == nil && leader == nil && idle > 4 }

    /// 正在庆祝、交棒：小故事先不开始。
    var isBusy: Bool { !waits.isEmpty || flight != nil || fresh != nil || leader != nil }

    /// 许愿的东西吃完了，颜色在那块地上散开。
    func splash(at p: SIMD3<Float>, colors: [SIMD3<Float>]) {
        wash.spread(at: SIMD2(p.x, p.z), reach: Self.reach * 0.75, colors: colors)
        play?("spread", 0.4, 0)
    }

    /// 她给这个用了哪些颜色。
    func inks(of id: String) -> [SIMD3<Float>] { colors[id] ?? [] }

    /// 孩子碰了屏幕。
    func touch() { idle = 0 }
    /// 孩子自己在转世界、放大，或者点了回家。
    func steer() {
        idle = 0
        hands = true
    }
    /// 孩子去涂别的了：这一棒停下，不催。
    func pause() {
        waits = []
        stopOrb()
        idle = 0
    }

    // MARK: 请下一个

    /// 一次只请一个：它发光，别的先暗一点。
    private func call(_ id: String?) {
        world.invite(id)
        idle = 0
        nudge = Self.nudgeEvery
    }

    /// 接下来请谁：内容包里写好的 → 最近的没涂的主角 → 最近的小东西 → 树和房子 → 草地、水这些大块的 → 没有了。
    private func choose(after id: String) -> String? {
        func open(_ e: WorldPack.Element) -> Bool { e.id != id && !world.awakeIDs.contains(e.id) && world.entities[e.id] != nil }
        if let lead = pack.leads[id].flatMap(pack.element), open(lead) { return lead.id }
        let from = world.entities[id] == nil ? SIMD3<Float>.zero : world.middle(of: id)
        func nearest(_ keep: (WorldPack.Element) -> Bool) -> String? {
            pack.elements.filter { open($0) && keep($0) }
                .min { simd_distance(world.middle(of: $0.id), from) < simd_distance(world.middle(of: $1.id), from) }?.id
        }
        return nearest { pack.isHero($0.id) } ?? nearest { world.isSmall($0) }
            ?? nearest { !$0.isBackdrop && !$0.isInTheSky } ?? nearest { !$0.isInTheSky }
    }

    // MARK: 涂好了

    /// 唤醒仪式开始。isFirst：第一次涂好，不是重新涂。
    /// waits：正从画纸里跳出来，落地时世界自己叫 celebrate。
    func wakeUp(_ id: String, image: CGImage, isFirst: Bool, waits: Bool = false) {
        pause()
        hands = false
        last = id
        colors[id] = WashInk.colors(of: image)
        fresh = (id, isFirst, false)
        if isFirst {
            world.invite(nil)
            count += 1
        }
        if !waits { later(0.6) { [weak self] in self?.celebrate() } }
    }

    /// 颜色散开，波到哪，哪里的小东西弹一下。
    func celebrate() {
        guard let now = fresh, !now.celebrated else { return }
        fresh?.celebrated = true
        play?("awaken", 0.7, 0)
        play?("spread", 0.5, 0.25)
        play?(now.id, 0.6, 0.9)      // 会叫的动物叫一声
        ripple(from: now.id, reach: reach(of: now.id))
    }

    private func ripple(from id: String, reach: Float) {
        let p = world.middle(of: id)
        wash.spread(at: SIMD2(p.x, p.z), reach: reach, colors: colors[id] ?? [])
        for e in pack.elements where e.id != id && world.isSmall(e) {
            let q = world.middle(of: e.id), d = simd_distance(SIMD2(q.x, q.z), SIMD2(p.x, p.z))
            if d < reach { ripples.append((e.id, d / WashInk.speed)) }
        }
    }

    /// 仪式完了：交棒。返回 false 时镜头由世界自己安排（重新涂的，只庆祝）。
    func finish(_ id: String) -> Bool {
        celebrate()
        guard let now = fresh, now.id == id else { return false }
        fresh = nil
        guard now.isFirst else { return false }
        if !partied, pack.heroIDs.allSatisfy(world.awakeIDs.contains) { party() } else { pass(id) }
        return true
    }

    /// 光点飞过去；会动的跟着跑过去，不会动的就把下一个请过来。
    private func pass(_ id: String) {
        guard let next = choose(after: id) else {
            look()
            return
        }
        if count % Self.chapter == 0 {
            breathe(after: id, then: next)
            return
        }
        let from = world.middle(of: id), to = world.resting(of: next), gap = simd_distance(from, to)
        let runner = world.actors[id], guest = world.actors[next], size = world.box(id).extents, wide = max(size.x, size.z)
        var meet = to, comes = false
        leader = nil
        if let runner {
            guest?.stay(for: Self.patience)
            let s = world.box(next).extents
            if runner.lead(to: to, size: guest?.reach ?? max(s.x, s.z) / 2, top: guest.map { $0.entity.position.y + $0.height } ?? to.y + s.y / 2) {
                leader = (runner, colors[id]?.first ?? .one, from)
            }
        } else if let guest {
            if guest.medium == .air, wide < 1.5 {
                let perch = from + SIMD3<Float>(0, size.y / 2 + 0.02, 0)
                guest.moveIn(perch, from: entrance(of: guest, to: perch))
                comes = true
            } else if guest.medium != .air, gap < Self.visit, guest.lead(to: from, size: wide / 2, top: from.y) {
                comes = true
            }
        }
        if comes {
            meet = from
            if pack.element(next)?.visitSound == true { play?(next, 0.5, 0) }
        }
        flight = Flight(from: from, id: next, seconds: comes ? 0.7 : min(max(gap / Self.orbSpeed, 0.7), 1.4),
                        guest: comes ? guest : nil, over: from + SIMD3<Float>(0, size.y / 2 + 0.35, 0), wait: Self.late)
        startOrb(at: from, color: colors[id]?.first ?? .one)
        // 涂完一个就退远，看看世界变成什么样了，下一个在远处发光，由她自己走过去。
        // 内容包里写好的（兔子带你找花）是个小故事，先近看，看完再退远
        isStory = pack.leads[id] == next
        let room = runner.map { $0.size * 1.3 } ?? 0.4
        meeting = (meet, runner, room)
        if !isStory { look() } else if !hands { world.frame(from, meet, duration: 0.9, room: room) }
    }

    /// 退到能看见整个世界的地方。孩子自己在动镜头时不抢。
    private func look() {
        if !hands { world.overview(around: nil, duration: 1.3) }
    }

    /// 涂好几个就歇一口气：退远看看自己的世界，大家朝她高兴一下，过一会儿才请下一个。
    private func breathe(after id: String, then next: String) {
        look()
        for (k, one) in pack.elements.map(\.id).filter({ world.actors[$0] != nil && world.awakeIDs.contains($0) }).enumerated() {
            later(1.5 + Float(k) * 0.35) { [weak self] in self?.world.greet(one) }
        }
        later(Self.breath) { [weak self] in
            guard let self else { return }
            self.call(self.world.awakeIDs.contains(next) ? self.choose(after: id) : next)
        }
    }

    /// 请来的动物在画面外很远时，从画面边上飞进来，孩子不用干等。
    private func entrance(of guest: Actor, to perch: SIMD3<Float>) -> SIMD3<Float>? {
        let now = guest.entity.position, far = simd_distance(now, perch)
        guard far > Self.enter, !world.isOnScreen(guest.center) else { return nil }
        for d in stride(from: Self.enter, to: far, by: 0.5) {
            var p = perch + (now - perch) * (d / far)
            p.y = perch.y + 0.6
            if !world.isOnScreen(p) { return p }
        }
        return nil
    }

    /// 光点到了：请下一个。
    private func arrive(_ next: String) {
        let actor = world.actors[next]
        world.sparkle(at: world.middle(of: next), size: 0.4, colors: colors[last ?? ""] ?? [])
        call(next)
        if let actor { actor.wave() } else { world.pop(next) }
        play?("spread", 0.25, 0)
        onInvite?(next)
        guard isStory else { return }
        later(Self.linger) { [weak self] in
            if self?.world.invited == next { self?.look() }
        }
        later(0.7) { [weak self] in
            guard let self, !self.hands, self.world.invited == next, let m = self.meeting else { return }
            var at = m.at
            if let runner = m.runner {
                // 带路的在旁边就两个都拍，过不去、离得远的就只看下一个
                let to = self.world.resting(of: next), away = runner.center - to
                at = to + away * min(0.4, 0.9 / max(simd_length(away), 0.1))
            }
            self.world.frame(at, at, duration: 1, room: m.room)
        }
    }

    /// 主角全都活过来了：回到完整的世界，大家一起高兴。
    private func party() {
        partied = true
        if !hands { world.overview(around: nil, duration: 1.2) }
        let all = pack.elements.map(\.id).filter { world.actors[$0] != nil && world.awakeIDs.contains($0) }
        for (k, id) in all.enumerated() {
            later(0.9 + Float(k) * 0.22) { [weak self] in
                guard let self else { return }
                self.world.greet(id)
                self.world.sparkle(at: self.world.middle(of: id), size: 1, colors: self.colors[id] ?? [])
                self.ripple(from: id, reach: Self.reach * 1.5)
                if k == 0 || k == all.count - 1 { self.play?("awaken", 0.7, 0) }
            }
        }
        later(Float(all.count) * 0.22 + 4) { [weak self] in
            guard let self, let last = self.last else { return }
            self.call(self.choose(after: last))
        }
    }

    // MARK: 每帧

    func update(dt: Float) {
        time += dt
        for i in waits.indices { waits[i].time -= dt }
        let due = waits.filter { $0.time <= 0 }
        if !due.isEmpty {
            waits.removeAll { $0.time <= 0 }
            for item in due { item.act() }
        }
        for i in ripples.indices { ripples[i].time -= dt }
        for item in ripples where item.time <= 0 { world.pop(item.id) }
        ripples.removeAll { $0.time <= 0 }
        stepOrb(dt)
        if let now = leader {
            let p = now.actor.entity.position
            if !now.actor.isGuiding {
                leader = nil
            } else if simd_distance(SIMD2(p.x, p.z), SIMD2(now.last.x, now.last.z)) > 0.2 {
                wash.drop(at: SIMD2(p.x, p.z), radius: now.actor.medium == .air ? 0.75 : 0.4, color: now.color)
                leader?.last = p
            }
        }
        if wash.step(min(dt, 0.05)) { isWet = true }
        washWait -= dt
        if isWet, washWait <= 0 {
            isWet = false
            washWait = Self.washBeat
            Wash.upload(wash)
        }

        if world.isAwakening || fresh != nil {
            idle = 0
            world.showHint(nil)
            return
        }
        // 有小动物在许愿，或者正答题、说话、看惊喜：先做完那件，不催着涂下一个
        if world.wishes.isActive || isStageTaken?() == true {
            idle = 0
            nudge = Self.nudgeEvery
            world.showHint(nil)
            return
        }
        let busy = !waits.isEmpty || flight != nil
        // 交棒时被打断了（孩子去点了别的）：重新请一个，不能断
        if world.invited == nil, !busy, let id = last {
            let next = choose(after: id)
            if next == nil { last = nil } else { call(next) }
        }
        // 请的那个已经涂好了：换下一个，不再替它招手
        if let done = world.invited, !busy, world.awakeIDs.contains(done) { call(choose(after: done)) }
        idle += dt
        nudge -= dt
        if nudge <= 0, let next = world.invited {
            nudge = Self.nudgeEvery
            if let actor = world.actors[next] { actor.wave() } else { world.pop(next) }
        }
        world.showHint(!busy && idle > Self.hintAfter ? world.invited : nil)
    }

    // MARK: 光点

    private func startOrb(at p: SIMD3<Float>, color: SIMD3<Float>) {
        stopOrb(keepFlight: true)
        let tint = UIColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1)
        guard let material = Mood.light(tint) else { return }
        let ball = ModelEntity(mesh: .generatePlane(width: 0.42, height: 0.42), materials: [material])
        ball.name = "shadow_orb"      // 点不到它
        world.keepFacing(ball)
        let holder = Entity()
        holder.addChild(ball)
        var trail = ParticleEmitterComponent()
        trail.emitterShape = .point
        trail.speed = 0.05
        trail.mainEmitter.birthRate = 70
        trail.mainEmitter.lifeSpan = 0.7
        trail.mainEmitter.size = 0.035
        trail.mainEmitter.color = .constant(.single(tint))
        trail.mainEmitter.blendMode = .alpha
        holder.components.set(trail)
        holder.position = p
        world.root.addChild(holder)
        orb = holder
    }

    private func stopOrb(keepFlight: Bool = false) {
        if !keepFlight { flight = nil }
        guard let old = orb else { return }
        orb = nil
        for child in old.children { child.isEnabled = false }
        if var trail = old.components[ParticleEmitterComponent.self] {
            trail.isEmitting = false
            old.components.set(trail)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            old.removeFromParent()
        }
    }

    private func stepOrb(_ dt: Float) {
        guard var f = flight else { return }
        f.time = min(1, f.time + dt / f.seconds)
        let k = f.time * f.time * (3 - 2 * f.time), to = f.guest == nil ? world.middle(of: f.id) : f.over
        var p = f.from + (to - f.from) * k
        if f.guest == nil {
            p.y += sin(k * .pi) * min(max(simd_distance(f.from, to) * 0.3, 0.3), 1.4)
        } else if f.time >= 1 {
            f.wait -= dt
            p.y += sin(f.wait * 5) * 0.05
        }
        orb?.position = p
        flight = f
        guard f.time >= 1 else { return }
        if let guest = f.guest, guest.isGuiding, simd_distance(guest.center, f.over) >= 0.6, f.wait > 0 { return }
        stopOrb()
        arrive(f.id)
    }
}
