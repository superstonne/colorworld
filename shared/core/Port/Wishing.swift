import Foundation
import simd

/// 小动物许愿在世界里的那一半：它看着孩子开口 → 她画好 → 乌云飘来把画的东西投下来 → 它跑过去吃掉。
/// 步子和数字照着 iPad 的 World/WishScene.swift，画在 Kotlin 那边。
@MainActor
final class WishStage {
    enum Phase { case none, coming, waiting, painting, cloud, fall, landed, run, eat }
    enum Event { case ready, asks, ignored, bounce, landed, bite, thanks, over }

    static let first: Float = 12, gap: Float = 25, ignoredGap: Float = 75, patience: Float = 40, high: Float = 2.15
    private static let raising: Float = 0.6, bites = 4, bite: Float = 0.55
    static func scale(for actor: Actor) -> Float { actor.size < 1.2 ? 0.8 : 1 }
    /// 每帧交回去几个数：乌云的位置、大小，吃的位置、大小，两样朝哪边。大小是 0 就是还没有。
    static let width = 13

    private unowned let life: Life
    private(set) var phase = Phase.none
    private(set) var who: String?
    var onEvent: (Event) -> Void = { _ in }
    private var clock: Float = 0
    private(set) var left = WishStage.first
    private var spot = SIMD3<Float>.zero, from = SIMD3<Float>.zero, over = SIMD3<Float>.zero, away = SIMD3<Float>.zero
    private var size: Float = 1, yaw: Float = 0
    private var drop: (y: Float, speed: Float, hits: Int) = (0, 0, 0)
    private var bitten = 0, thanked = false, danced = false, faced = false
    private var leftover: Float = 1, lift: Float = 0, raised: Float = 0
    private var cloud: (at: SIMD3<Float>, scale: SIMD3<Float>)?
    /// 乌云、吃的正在缩小收走：还剩几成。
    private var cloudFade: Float?, toyFade: Float?
    private var toy: (at: SIMD3<Float>, scale: SIMD3<Float>)?

    init(_ life: Life) { self.life = life }

    var isActive: Bool { phase != .none }
    /// 歇够了，该许下一个愿了：小故事先不开始。
    var isDue: Bool { !isActive && left <= 0 }
    /// 走得动、能过来的。
    var walkers: [String] { life.walkers }
    var isDelivering: Bool { [.cloud, .fall, .landed, .run, .eat].contains(phase) }
    private var actor: Actor? { who.flatMap { life.actor($0) } }

    private func go(_ next: Phase) { (phase, clock) = (next, 0) }

    func begin(_ id: String) {
        guard let actor = life.actor(id) else { return }
        who = id
        actor.halt()
        life.lookAtWisher(actor)
        actor.cheer(lookingAt: life.driver.destination.eye)
        go(.coming)
    }

    func startPainting() { go(.painting) }
    func keepWaiting() { go(.waiting) }
    /// 自动试玩用：不等了，马上许。
    func hurry() { left = 0 }

    func end(rest: Float = WishStage.gap) {
        guard isActive else { return }
        if toy != nil { toyFade = 1 }
        actor?.letGo()
        who = nil
        left = rest
        go(.none)
        life.overview()
    }

    func deliver() {
        guard let actor else { return }
        faced = false
        actor.halt()
        (spot, yaw) = life.watchDelivery(to: actor)
        away = SIMD3(cos(yaw), 0, -sin(yaw))
        size = Self.scale(for: actor)
        over = SIMD3(spot.x, spot.y + Self.high * size, spot.z)
        from = over - away * 6 + SIMD3<Float>(0, 0.35, 0) // 从画面左边飘进来
        cloud = (from, SIMD3(repeating: size * 0.02))
        (cloudFade, toyFade, toy) = (nil, nil, nil)
        go(.cloud)
    }

    private func stepCloud() {
        let k = min(1, clock / 2.2), push: Float = clock > 2.4 && clock < 3.1 ? sin((clock - 2.4) / 0.7 * .pi) : 0
        let grown = max(Ease.smooth(clock / 0.4), 0.02) * size
        cloud = (from + (over - from) * (k * k * (3 - 2 * k)) + SIMD3<Float>(0, sin(clock * 4) * 0.04, 0),
                 SIMD3<Float>(1 + push * 0.18, 1 - push * 0.22, 1 + push * 0.18) * grown)
        guard clock >= 2.75 else { return }
        drop = (over.y - 0.75 * size, 0, 0)
        toy = (SIMD3(spot.x, drop.y, spot.z), SIMD3(repeating: 0.02))
        go(.fall)
    }

    private func stepFall(_ dt: Float) {
        if drop.hits < 3 {
            drop.speed -= 7 * dt
            drop.y += drop.speed * dt
            if drop.y <= spot.y {
                drop = (spot.y, abs(drop.speed) * 0.42, drop.hits + 1)
                onEvent(.bounce)
            }
        }
        if drop.hits >= 3 { drop.y = spot.y }
        let press: Float = drop.hits > 0 && drop.hits < 3 && drop.speed > 0 ? min(drop.speed * 0.08, 0.18) : 0
        toy = (SIMD3(spot.x, drop.y, spot.z), SIMD3<Float>(1 + press, 1 - press, 1 + press) * max(Ease.smooth(clock / 0.3), 0.02))
        if drop.hits >= 3, clock > 1.2 {
            go(.landed)
            actor?.cheer()
            onEvent(.landed)
        }
    }

    private func stepEat(_ dt: Float) {
        if clock < 0 { raised = min(1, 1 + clock / Self.raising) }
        if bitten < Self.bites, let actor {
            let dip: Float = clock < 0 ? 0 : max(0, cos(clock / Self.bite * 2 * .pi))
            actor.munch(dip, bite: clock < 0 ? nil : Self.bite, dt: dt)
            leftover += (1 - Float(bitten) / Float(Self.bites) - leftover) * min(1, dt * 12)
            let way = actor.entity.position - spot, long = max(simd_length(SIMD2<Float>(way.x, way.z)), 0.01)
            let up = raised * raised * (3 - 2 * raised), near = max(1 - leftover, lift > 0 ? up : 0) * 0.22 / long
            var at = spot + SIMD3<Float>(way.x, 0, way.z) * near
            at.y += up * lift * (1 + (1 - leftover) * 0.35)
            toy = (at, SIMD3(repeating: max(leftover, 0.02)))
        }
        guard clock >= 0 else { return }
        let n = min(Self.bites, Int(clock / Self.bite) + 1)
        if n != bitten, bitten < Self.bites {
            bitten = n
            onEvent(.bite)
            if n == Self.bites {
                actor?.munch(0, dt: .infinity)
                toyFade = 1
                actor?.cheer(lookingAt: life.driver.pose.eye)
            }
        }
        if clock > 2.9, !thanked {
            thanked = true
            onEvent(.thanks)
        }
        if clock > 4.2, !danced {
            danced = true
            if actor?.isAnswering == false { actor?.cheer() }
        }
        if clock > 6.5 {
            end()
            onEvent(.over)
        }
    }

    /// 送完慢慢飘走；收走的缩小不见。
    private func tidy(_ dt: Float) {
        if let k = toyFade.map({ $0 - dt / 0.3 }) {
            toyFade = k > 0 ? k : nil
            if k <= 0 { toy = nil }
        }
        if let k = cloudFade.map({ $0 - dt / 0.3 }) {
            cloudFade = k > 0 ? k : nil
            if k <= 0 { cloud = nil }
        } else if var now = cloud, phase != .cloud, phase != .fall {
            now.at += (away * 1.6 + SIMD3<Float>(0, 0.25, 0)) * dt
            now.scale = SIMD3(repeating: size)
            cloud = now
            if simd_distance(now.at, over) > 8 { cloudFade = 1 }
        }
    }

    /// isFree：这会儿没有别的事，可以许下一个。
    func update(_ dt: Float, isFree: Bool) {
        tidy(dt)
        guard phase != .none else {
            left -= dt
            if left <= 0, isFree {
                left = 3
                onEvent(.ready)
            }
            return
        }
        clock += dt
        guard let actor else { return end() }
        life.clearWay(for: actor)
        if phase != .run { actor.hold() }
        switch phase {
        case .none, .painting: break
        case .coming:
            if clock > 1.5 {
                go(.waiting)
                onEvent(.asks)
            }
        case .waiting:
            if clock > Self.patience {
                end(rest: Self.ignoredGap)
                onEvent(.ignored)
            }
        case .cloud:
            if clock > 0.7, !faced { faced = actor.faceSlowly(SIMD2(spot.x, spot.z), dt: dt) }
            stepCloud()
        case .fall: stepFall(dt)
        case .landed:
            if clock > 1.7 {
                life.watchEating(actor, at: spot)
                actor.fetch(at: spot)
                go(.run)
            }
        case .run:
            if actor.isFetching, clock < 8 { break }
            if clock < 100 {
                actor.halt()
                clock = 100
            }
            if actor.look(at: spot, dt: dt) || clock > 102 {
                (bitten, thanked, danced, leftover, raised) = (0, false, false, 1, 0)
                go(.eat)
                lift = actor.size > 1.2 ? actor.height * 0.32 : 0
                if lift > 0 { clock = -Self.raising }
            }
        case .eat: stepEat(dt)
        }
    }

    var numbers: [Float] {
        let c = cloud ?? (.zero, .zero), t = toy ?? (.zero, .zero), cs = c.scale * (cloudFade ?? 1), ts = t.scale * (toyFade ?? 1)
        return [c.at.x, c.at.y, c.at.z, cs.x, cs.y, cs.z, t.at.x, t.at.y, t.at.z, ts.x, ts.y, ts.z, yaw]
    }
}

/// 愿望存在哪：worlds/_wishes/<世界>/<愿望编号>/wish.json，画也存在同一个文件夹里（Kotlin 的 ArtStore 写），格式和 iPad 的 WishStore 一样。
@MainActor
final class WishBook {
    private let works: URL?
    private var known: [String: [Wish]] = [:]

    init(works: URL?) { self.works = works }

    /// 家长清空了：记着的都忘掉。
    func forget() { known = [:] }

    private func folder(_ world: String) -> URL? { works?.appendingPathComponent("_wishes/\(world)", isDirectory: true) }

    func all(in world: String) -> [Wish] {
        if let list = known[world] { return list }
        let names = folder(world).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        let list = names.compactMap { name -> Wish? in
            guard let file = folder(world)?.appendingPathComponent("\(name)/wish.json"), let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(Wish.self, from: data)
        }.sorted { $0.made > $1.made }
        known[world] = list
        return list
    }

    func pending(in world: String) -> Wish? { all(in: world).first { $0.kind != .keepsake && $0.granted == nil } }

    func add(_ wish: Wish) {
        known[wish.world] = [wish] + all(in: wish.world).filter { $0.id != wish.id }
        write(wish)
    }

    func grant(_ wish: Wish) {
        var done = wish
        done.granted = Date()
        known[wish.world] = all(in: wish.world).map { $0.id == wish.id ? done : $0 }
        write(done)
    }

    /// 换颜色之前，把它现在的样子整份收起来。一个愿只收一次。
    func keep(for wish: Wish) {
        guard let works, let to = folder(wish.world), !all(in: wish.world).contains(where: { $0.keptFor == wish.id }) else { return }
        let from = works.appendingPathComponent("\(wish.world)/\(wish.who)")
        guard FileManager.default.fileExists(atPath: from.path) else { return }
        let old = Wish(world: wish.world, who: wish.who, kind: .keepsake, word: nil, granted: Date(), keptFor: wish.id)
        try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        guard (try? FileManager.default.copyItem(at: from, to: to.appendingPathComponent(old.id))) != nil else { return }
        add(old)
    }

    private func write(_ wish: Wish) {
        guard let at = folder(wish.world)?.appendingPathComponent(wish.id, isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        try? JSONEncoder().encode(wish).write(to: at.appendingPathComponent("wish.json"), options: .atomic)
    }
}
