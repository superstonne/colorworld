import RealityKit
import UIKit

/// 每天的惊喜在 3D 世界里的那一半：门口的蛋、信、客人，她种的花，她画出来的新朋友。
/// 什么时候来、说什么话在 Days.swift，天色和夜空也在这里每帧跟着走。
@MainActor
final class DayScene {
    /// 一个世界里最多住几位新朋友、种几朵花；更早的在「我的创作」里。
    static let mostFriends = 3, mostFlowers = 12
    private static let growSize: [DayGift.Kind: Float] = [.egg: 0.5, .letter: 0.5, .flower: 0.62, .guest: 0.72]
    private static let hatchling: Float = 0.52

    private unowned let world: World3D
    private let content: DayContent
    private let store: DayStore
    private let sky: DayNight
    private(set) var things: [DayThing] = []
    private var halo: Entity?
    /// 惊喜们现在用的是哪一次打开的新画面。
    private weak var lush: Lush?
    private var haloOn: Float = 0
    private var time: Float = 0
    /// 该去睡觉了：新朋友也睡着。
    var isNight = false
    private var nextPlay: Float = 6
    /// 花种在哪一片附近，朋友住在哪一片附近。
    private static let garden = SIMD2<Float>(0, 4.2)

    init(world: World3D, content: DayContent, store: DayStore) {
        self.world = world
        self.content = content
        self.store = store
        sky = DayNight(world: world, spot: content.moon[world.pack.id])
        lush = world.lush
        if let material = Mood.light(UIColor(hex: "#ffe9a0")) {
            let e = ModelEntity(mesh: .generatePlane(width: 1.5, depth: 1.5), materials: [material])
            e.name = "shadow_glow"
            e.components.set(OpacityComponent(opacity: 0))
            world.root.addChild(e)
            halo = e
        }
    }

    // MARK: 摆在哪

    /// 地面多高：走路的动物家都在地上，取中间那只的，不受台阶上的影响。
    private lazy var ground: Float = {
        let all = world.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }()

    private func stand(at p: SIMD2<Float>) -> SIMD3<Float> { SIMD3(p.x, ground, p.y) }

    /// 不能占的地方：小动物的家、演小故事要站的地方、门、已经摆了东西的。
    private lazy var kept: [Crowd] = {
        var all = world.actors.values.map { Crowd(at: SIMD2($0.home.x, $0.home.z), radius: $0.reach + 0.3) }
        if let plan = StoryPlan.load(folder: world.pack.folder) {
            var spots: [[Float]] = []
            if let part = plan.bridge { spots += part.gate + part.parks.values.flatMap { $0 } }
            if let part = plan.water { spots += part.spots.values.map { $0 } }
            if let part = plan.nap { spots += part.spots.values.map { $0 } }
            all += spots.map { Crowd(at: $0.vec2, radius: 0.55) }
        }
        if let door = world.pack.door, door.count == 3 { all.append(Crowd(at: SIMD2(door[0], door[2]), radius: 1.3)) }
        return all
    }()

    private func taken(besides thing: DayThing? = nil) -> [Crowd] {
        kept + things.filter { $0 !== thing }.map { Crowd(at: SIMD2($0.at.x, $0.at.z), radius: $0.gift.kind == .flower ? 0.45 : 0.75) }
    }

    /// 门口。写好的地方有动物站着，就挪到旁边。
    private var porch: SIMD3<Float> {
        let usual = content.porch[world.pack.id]?.vec2 ?? SIMD2(world.pack.camera.target.vec3.x, world.pack.camera.target.vec3.z + 1)
        let here = world.actors.values.filter { $0.medium == .land }.map { Crowd(at: $0.spot, radius: $0.reach + 0.35) }
        if here.allSatisfy({ Geo.distance($0.at, usual) >= $0.radius }) { return stand(at: usual) }
        return stand(at: world.pack.nav.flatMap { DaySpots.find(in: $0.land, near: usual, clear: DaySpots.open, apart: here + taken()) } ?? usual)
    }

    private func plot(for gift: DayGift, besides thing: DayThing?) -> SIMD2<Float>? {
        guard let land = world.pack.nav?.land else { return nil }
        let door = content.porch[world.pack.id]?.vec2, free = taken(besides: thing) + (door.map { [Crowd(at: $0, radius: 0.9)] } ?? [])
        return gift.kind == .flower ? DaySpots.find(in: land, near: Self.garden, clear: DaySpots.beds, apart: free)
            : DaySpots.find(in: land, near: door ?? Self.garden, clear: DaySpots.open, apart: free)
    }

    /// 花园里还种得下。
    var canPlant: Bool {
        store.gallery(in: world.pack.id).filter { $0.kind == .flower }.count < Self.mostFlowers
            && plot(for: DayGift(kind: .flower, shape: "", world: ""), besides: nil) != nil
    }

    // MARK: 摆出来

    /// 刚打开世界，幕布还盖着：以前的都已经在那儿了。
    func fill() {
        let old = store.gallery(in: world.pack.id)
        for one in old.filter({ $0.kind == .flower }).prefix(Self.mostFlowers) + old.filter(\.isFriend).prefix(Self.mostFriends) {
            var gift = one
            // 打开的那一下就退出去了，还没来得及记住住在哪：现在找一处
            guard let shape = content.shape(gift.form), let spot = gift.at?.vec2 ?? plot(for: gift, besides: nil) ?? content.porch[world.pack.id]?.vec2,
                  let toy = DayDress.toy(shape, wearing: store.picture(of: gift)?.cgImage, size: size(of: gift), isLush: world.lush != nil) else { continue }
            if gift.at == nil {
                gift.at = [spot.x, spot.y]
                store.keep(gift)
            }
            // 花先是她上次看到的大小，等一下当着她的面长
            place(DayThing(gift: gift, toy: toy, size: size(of: gift), at: stand(at: spot), scale: gift.kind == .flower ? DayGift.sizes[min(gift.seen ?? 0, DayGift.sizes.count - 1)] : 1))
        }
        if let gift = store.waiting, let thing = make(gift, at: porch, scale: 1) { place(thing) }
    }

    private func size(of gift: DayGift) -> Float { gift.inside != nil ? Self.hatchling : Self.growSize[gift.kind] ?? 0.5 }

    /// 门口的那个，还没画完的穿着她画了一半的样子。
    private func make(_ gift: DayGift, at spot: SIMD3<Float>, scale: Float) -> DayThing? {
        guard let shape = content.shape(gift.shape), let sheet = DayDress.sheet(shape) else { return nil }
        let size = Self.growSize[gift.kind] ?? 0.5
        guard let toy = Toy.make(store.open(gift, sheet: sheet), size: size, isLush: world.lush != nil) else { return nil }
        return DayThing(gift: gift, toy: toy, size: size, at: spot, scale: scale)
    }

    private func place(_ thing: DayThing) {
        world.root.addChild(thing.holder)
        things.append(thing)
        thing.dress(in: world.lush)
    }

    /// 穿上她画的样子。
    func wear(_ thing: DayThing, _ engine: PaperEngine) {
        guard let toy = Toy.make(engine, size: thing.size, isLush: world.lush != nil) else { return }
        thing.wear(toy, in: world.lush)
    }

    var waiting: DayThing? { things.first { $0.gift.opened == nil && !$0.isLeaving } }

    /// 当着孩子的面来到门口：从小长到大，脚下亮一圈。
    func arrive(_ gift: DayGift) -> DayThing? {
        guard let thing = make(gift, at: porch, scale: 0) else { return nil }
        place(thing)
        thing.grow(to: 1)
        thing.hop()
        world.sparkle(at: thing.at + SIMD3<Float>(0, 0.3, 0), size: 0.6, colors: [])
        return thing
    }

    /// 蛋里的小家伙从蛋的位置长出来，蛋同时缩掉。
    func hatch(_ egg: DayThing, _ toy: Entity) -> DayThing {
        let baby = DayThing(gift: egg.gift, toy: toy, size: Self.hatchling, at: egg.at, scale: 0.05)
        egg.leave()
        place(baby)
        baby.grow(to: 1)
        return baby
    }

    /// 跳到以后住的地方，记住在哪。太挤了找不到地方就留在原地。
    func settle(_ thing: DayThing) {
        let spot = plot(for: thing.gift, besides: thing) ?? SIMD2(thing.at.x, thing.at.z)
        thing.gift.at = [spot.x, spot.y]
        store.keep(thing.gift)
        thing.jump(to: stand(at: spot))
        if thing.gift.kind == .flower { thing.grow(to: DayGift.sizes[0]) }
        guard thing.gift.isFriend else { return }
        // 住不下的那位缩小告别，画还在「我的创作」里
        for old in things.filter({ $0.gift.isFriend && $0.gift.opened != nil && !$0.isLeaving }).sorted(by: { $0.gift.made > $1.gift.made }).dropFirst(Self.mostFriends) { old.leave() }
    }

    func thing(_ id: String) -> DayThing? { things.first { $0.gift.id == id && !$0.isLeaving } }

    // MARK: 点到了

    /// 屏幕上在哪、多大一圈。
    func circle(of thing: DayThing) -> (center: CGPoint, radius: CGFloat)? {
        guard let p = world.screenPoint(thing.center, in: world.viewSize),
              let top = world.screenPoint(thing.center + SIMD3<Float>(0, thing.size * 0.5, 0), in: world.viewSize) else { return nil }
        return (p, max(hypot(top.x - p.x, top.y - p.y), 34))
    }

    /// 手指点的是哪一个。actor 是同时点到的动物：它离手指更近就算它的。
    func touched(at point: CGPoint, over actor: Actor?) -> DayThing? {
        var best: (far: CGFloat, thing: DayThing)?
        for thing in things where !thing.isLeaving {
            guard let c = circle(of: thing) else { continue }
            let far = hypot(c.center.x - point.x, c.center.y - point.y)
            if far < max(c.radius * 1.1, 40), far < best?.far ?? .infinity { best = (far, thing) }
        }
        guard let best else { return nil }
        if let actor, let p = world.screenPoint(actor.center, in: world.viewSize), hypot(p.x - point.x, p.y - point.y) < best.far { return nil }
        return best.thing
    }

    // MARK: 每帧

    func update(dt: Float, night: Float, created: Float) {
        time += dt
        sky.update(dt: dt, night: night, created: created)
        // 家长关了又打开：住下来的也跟着换回新画法
        if world.lush !== lush {
            lush = world.lush
            for thing in things { thing.dress(in: lush) }
        }
        let shade = world.lush?.footShade ?? 1
        for thing in things {
            thing.shade(shade)
            thing.isAsleep = isNight && thing.gift.isFriend
            thing.update(dt: dt, time: time, eye: world.eye)
        }
        for thing in things where thing.isGone { thing.holder.removeFromParent() }      // 已经缩没了
        things.removeAll { $0.isGone }
        // 平时自己玩：朋友偶尔跳一下，门口的蛋晃一晃
        if time > nextPlay, !world.isHushed {
            nextPlay = time + .random(in: 3...6)
            let pick = things.filter { !$0.isBusy && !$0.isAsleep && ($0.gift.isFriend || $0.gift.opened == nil) }.randomElement()
            if let pick { if pick.gift.opened == nil && pick.gift.kind == .egg { pick.shake(0.7) } else { pick.hop() } }
        }
        let gift = waiting
        haloOn += ((gift == nil ? 0 : 1) - haloOn) * min(1, dt * 2.5)
        if let gift { halo?.position = gift.at + SIMD3<Float>(0, 0.02, 0) }
        halo?.components.set(OpacityComponent(opacity: haloOn * (0.55 + 0.2 * sin(time * 2))))
        // 小动物走路绕开它们；花很矮，种在路边，不用躲
        world.extras = things.filter { $0.gift.kind != .flower && !$0.isLeaving }.map(\.presence)
    }
}
