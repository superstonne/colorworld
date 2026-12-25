import RealityKit
import UIKit

/// 小动物许愿在 3D 世界里的那一半：它站好、看着孩子 → 乌云飘来，把孩子画的东西投下来 → 它跑过去吃掉。
/// 许什么愿、说什么话、画板和存档在 AppModel。没有饿坏、生病这些：没人理它，它就自己去玩。
/// 数字和浏览器试玩版 src/wish.js 一致。
@MainActor
final class WishScene {
    enum Phase { case none, coming, waiting, painting, cloud, fall, landed, run, eat }
    enum Event {
        /// 歇够了，可以许下一个愿
        case ready
        /// 站好了，开口说
        case asks
        /// 很久没人理
        case ignored
        /// 东西落地弹了一下；停稳了；咬了一口
        case bounce, landed, bite
        /// 吃完了，道谢；都结束了
        case thanks, over
    }

    /// 刚打开世界、实现一个以后、没人理以后，各歇几秒；没人理时等几秒。
    static let first: Float = 12, gap: Float = 25, ignoredGap: Float = 75, patience: Float = 40
    /// 乌云停在落点上面多高。
    static let high: Float = 2.15
    private static let raising: Float = 0.6
    /// 小猫小狗个子小：乌云也小一点、飞低一点，镜头就能近一点。
    static func scale(for actor: Actor) -> Float { actor.size < 1.2 ? 0.8 : 1 }
    private static let bites = 4
    /// 一口几秒。
    private static let bite: Float = 0.55

    private unowned let world: World3D
    private(set) var phase = Phase.none
    private(set) var who: String?
    var onEvent: ((Event) -> Void)?
    private var clock: Float = 0
    private var left = WishScene.first
    private lazy var cloud = Self.makeCloud(isLush: world.lush != nil)
    private var toy: Entity?
    /// 乌云飘远了，正在缩小收走。
    private var isLeaving = false
    private var colors: [SIMD3<Float>] = []
    private var spot = SIMD3<Float>.zero
    private var from = SIMD3<Float>.zero, over = SIMD3<Float>.zero, away = SIMD3<Float>.zero
    /// 这一次的乌云多大。
    private var size: Float = 1
    private var drop: (y: Float, speed: Float, hits: Int) = (0, 0, 0)
    private var bitten = 0
    private var thanked = false, danced = false
    /// 转过去等着了没有；吃的还剩多大。
    private var faced = false
    private var leftover: Float = 1
    /// 大个子够不着地上的：吃之前先把东西举到嘴边，举多高（米）、举到几成了。
    private var lift: Float = 0, raised: Float = 0

    init(world: World3D) { self.world = world }

    var isActive: Bool { phase != .none }
    /// 歇够了，该许下一个愿了：小故事先不开始。
    var isDue: Bool { !isActive && left <= 0 }
    /// 乌云来了到吃完：这时不进画板，免得把小动物叫走。
    var isDelivering: Bool { [.cloud, .fall, .landed, .run, .eat].contains(phase) }
    private var actor: Actor? { who.flatMap { world.actors[$0] } }
    /// 涂好了、在陆地上走、跑得到东西跟前的。
    var walkers: [String] { world.actors.filter { $0.value.canFetch }.map(\.key).sorted() }

    private func go(_ next: Phase) {
        phase = next
        clock = 0
    }

    // MARK: 许愿

    func begin(_ id: String) {
        guard world.actors[id] != nil else { return }
        who = id
        world.relay.hands = false
        actor?.halt()
        world.lookAtWisher(id)
        actor?.cheer(lookingAt: world.destination.eye)      // 镜头正在飞过去：看它要停的地方，不然会背对着孩子
        go(.coming)
    }

    /// 孩子去画了；没画完就回来，接着等。
    func startPainting() { go(.painting) }
    func keepWaiting() { go(.waiting) }

    /// 结束：东西和乌云收走，各玩各的。
    func end(rest: Float = WishScene.gap) {
        guard isActive else { return }
        // 吃的缩小收走；乌云不收，自己慢慢飘走（leave）
        if let toy { world.shrinkAway(toy) }
        toy = nil
        actor?.letGo()
        who = nil
        left = rest
        go(.none)
        if !world.relay.hands { world.overview(around: nil, duration: 1.4) }
    }

    // MARK: 送来

    func deliver(_ toy: Entity, colors: [SIMD3<Float>]) {
        guard let actor else { return }
        self.toy = toy
        self.colors = colors
        faced = false
        actor.halt()
        world.relay.hands = false
        let yaw: Float
        (spot, yaw) = world.watchDelivery(to: actor, spots: actor.landings(right: world.right))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw)), turned = simd_quatf(angle: yaw, axis: [0, 1, 0])
        away = right
        size = Self.scale(for: actor)
        over = SIMD3(spot.x, spot.y + Self.high * size, spot.z)
        from = over - right * 6 + SIMD3<Float>(0, 0.35, 0)      // 从画面左边飘进来
        isLeaving = false
        cloud.orientation = turned
        cloud.position = from
        cloud.scale = SIMD3(repeating: size * 0.02)
        world.root.addChild(cloud)
        world.lush?.adopt(cloud)
        toy.orientation = turned
        go(.cloud)
    }

    private func stepCloud() {
        let k = min(1, clock / 2.2), push = clock > 2.4 && clock < 3.1 ? sin((clock - 2.4) / 0.7 * .pi) : 0
        cloud.position = from + (over - from) * (k * k * (3 - 2 * k)) + SIMD3<Float>(0, sin(clock * 4) * 0.04, 0)
        // 一边飘进来一边变大，不突然冒出来；挤的时候扁一下
        cloud.scale = SIMD3<Float>(1 + push * 0.18, 1 - push * 0.22, 1 + push * 0.18) * size * max(Ease.smooth(clock / 0.4), 0.02)
        guard clock >= 2.75, let toy else { return }
        drop = (over.y - 0.75 * size, 0, 0)
        toy.position = SIMD3(spot.x, drop.y, spot.z)
        toy.scale = SIMD3(repeating: 0.02)
        world.root.addChild(toy)
        world.lush?.adopt(toy)
        go(.fall)
    }

    private func stepFall(_ dt: Float) {
        guard let toy else { return }
        if drop.hits < 3 {
            drop.speed -= 7 * dt
            drop.y += drop.speed * dt
            if drop.y <= spot.y {
                drop = (spot.y, abs(drop.speed) * 0.42, drop.hits + 1)
                if drop.hits == 1 { world.sparkle(at: spot, size: 0.5, colors: colors) }
                onEvent?(.bounce)
            }
        }
        if drop.hits >= 3 { drop.y = spot.y }
        toy.position.y = drop.y
        let press = drop.hits > 0 && drop.hits < 3 && drop.speed > 0 ? min(drop.speed * 0.08, 0.18) : 0
        toy.scale = SIMD3<Float>(1 + press, 1 - press, 1 + press) * max(Ease.smooth(clock / 0.3), 0.02)
        if drop.hits >= 3, clock > 1.2 {
            go(.landed)
            actor?.cheer()
            onEvent?(.landed)
        }
    }

    /// 送完慢慢飘走。
    private func leave(_ dt: Float) {
        guard cloud.parent != nil, !isLeaving, phase != .cloud, phase != .fall else { return }
        cloud.scale = SIMD3(repeating: size)
        cloud.position += (away * 1.6 + SIMD3<Float>(0, 0.25, 0)) * dt
        if simd_distance(cloud.position, over) > 8 {
            isLeaving = true
            world.shrinkAway(cloud)
        }
    }

    // MARK: 吃掉

    private func stepEat(_ dt: Float) {
        if clock < 0 { raised = min(1, 1 + clock / Self.raising) }      // 先举起来，还没开始咬
        if bitten < Self.bites, let actor, let toy {
            // 每咬一口低一下头；吃的一点点变小，往它嘴边挪，不会越吃离得越远
            actor.munch(clock < 0 ? 0 : max(0, cos(clock / Self.bite * 2 * .pi)), bite: clock < 0 ? nil : Self.bite, dt: dt)
            leftover += (1 - Float(bitten) / Float(Self.bites) - leftover) * min(1, dt * 12)
            let way = actor.entity.position - spot, long = max(simd_length(SIMD2(way.x, way.z)), 0.01)
            toy.scale = SIMD3(repeating: max(leftover, 0.02))
            let up = raised * raised * (3 - 2 * raised)
            toy.position = spot + SIMD3<Float>(way.x, 0, way.z) / long * max(1 - leftover, lift > 0 ? up : 0) * 0.22
            // 咬小了就再往上挪一点，中间一直在嘴边
            toy.position.y += up * lift * (1 + (1 - leftover) * 0.35)
        }
        guard clock >= 0 else { return }
        let n = min(Self.bites, Int(clock / Self.bite) + 1)
        if n != bitten, bitten < Self.bites {
            bitten = n
            onEvent?(.bite)
            world.sparkle(at: spot + SIMD3<Float>(0, 0.3 + lift, 0), size: 0.25, colors: colors)
            if n == Self.bites {
                actor?.munch(0, dt: .infinity)
                if let toy { world.shrinkAway(toy) }
                toy = nil
                world.relay.splash(at: spot, colors: colors)      // 她的颜色在草地上散开
                actor?.cheer(lookingAt: world.eye)
            }
        }
        if clock > 2.9, !thanked {
            thanked = true
            onEvent?(.thanks)
        }
        if clock > 4.2, !danced {      // 道谢的时候再高兴一次，不干站着
            danced = true
            if actor?.isAnswering == false { actor?.cheer() }
        }
        if clock > 6.5 {
            end()
            onEvent?(.over)
        }
    }

    // MARK: 每帧

    func update(dt: Float) {
        leave(dt)
        guard phase != .none else {
            left -= dt
            if left <= 0, world.relay.isQuiet, !world.stories.isPlaying, !world.isAwakening, !world.isHeld {
                left = 3      // 这会儿不方便就过几秒再问
                onEvent?(.ready)
            }
            return
        }
        clock += dt
        guard let actor else { return end() }
        for other in world.actors.values where other !== actor { other.giveWay() }
        if phase != .run { actor.hold() }
        switch phase {
        case .none, .painting:
            break
        case .coming:
            if clock > 1.5 {
                go(.waiting)
                onEvent?(.asks)
            }
        case .waiting:
            if clock > Self.patience {
                end(rest: Self.ignoredGap)
                onEvent?(.ignored)
            }
        case .cloud:
            if clock > 0.7, !faced { faced = actor.faceSlowly(SIMD2(spot.x, spot.z), dt: dt) }      // 转过去等着接
            stepCloud()
        case .fall:
            stepFall(dt)
        case .landed:
            if clock > 1.7 {
                world.watchEating(actor, at: spot)
                actor.fetch(at: spot)
                go(.run)
            }
        case .run:
            if actor.isFetching, clock < 8 { break }
            if clock < 100 {      // 到了：先停下，再转过去对着吃的
                actor.halt()
                clock = 100
            }
            if actor.look(at: spot, dt: dt) || clock > 102 {
                bitten = 0
                thanked = false
                danced = false
                leftover = 1
                go(.eat)
                lift = actor.size > 1.2 ? actor.height * 0.32 : 0
                raised = 0
                if lift > 0 { clock = -Self.raising }
            }
        case .eat:
            stepEat(dt)
        }
    }

    // MARK: 乌云

    /// 一朵胖乌云，有脸，不吓人。
    private static func makeCloud(isLush: Bool) -> Entity {
        let cloud = Entity()
        cloud.name = "raincloud"
        func ball(_ at: SIMD3<Float>, _ radius: Float, _ material: any Material, depth: Float = 1) {
            let e = ModelEntity(mesh: .generateSphere(radius: radius), materials: [material])
            e.position = at
            e.scale.z = depth
            cloud.addChild(e)
        }
        var gray = PhysicallyBasedMaterial()
        gray.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: "#8790ad"))
        let body = Toon.convert(gray)
        let puffs: [(SIMD3<Float>, Float)] = [
            ([0, 0.08, 0], 0.46), ([-0.48, -0.04, 0], 0.33), ([0.5, -0.03, 0], 0.35), ([-0.24, 0.26, -0.05], 0.33),
            ([0.28, 0.24, -0.05], 0.34), ([0, -0.1, 0.05], 0.38), ([-0.78, -0.12, 0], 0.2), ([0.82, -0.1, 0], 0.21),
        ]
        for (at, radius) in puffs { ball(at, radius, body) }
        if isLush { Lush.outline(cloud, width: 0.012) }
        // 新画面里脸也用云身上的画法：颜色准，夜里跟着暗，不会自己发亮
        func skin(_ color: UIColor) -> any Material {
            guard isLush else { return UnlitMaterial(color: color) }
            gray.baseColor = PhysicallyBasedMaterial.BaseColor(tint: color)
            return Toon.convert(gray)
        }
        let ink = skin(isLush ? Toy.warm : Toon.ink), blush = skin(UIColor(hex: "#f2a0b5"))
        for side: Float in [-1, 1] {
            ball([side * 0.15, 0.1, 0.45], 0.045, ink)
            ball([side * 0.27, 0, 0.41], 0.06, blush, depth: 0.4)
        }
        for k in 0...24 {      // 嘴：一串挨得很紧的小点连成一条笑的弧线
            let a = Float.pi * (1 + Float(k) / 24)
            ball([cos(a) * 0.065, 0.05 + sin(a) * 0.065, 0.47], 0.013, ink)
        }
        Toon.keepClear(cloud)
        return cloud
    }
}
