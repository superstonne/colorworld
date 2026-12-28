import RealityKit
import UIKit

/// 菜地在 3D 世界里的那一半：一垄土、一棵请她来种的小芽、地里长出来的、篮子和里面的。
/// 什么时候长、说什么话在 Gardener.swift。每一个都是她画的那张，数目由存档定，所以离开再回来还在。
@MainActor
final class GardenScene {
    /// 她种出来的一个。
    final class Fruit {
        var crop: Crop
        let thing: Thing
        var isStored: Bool

        init(crop: Crop, thing: Thing, isStored: Bool) {
            self.crop = crop
            self.thing = thing
            self.isStored = isStored
        }
    }

    enum Hit { case sprout, fruit(Fruit), basket }

    /// 地里的、篮子、小芽最长的一边（米）；放进篮子缩到几成；篮子里最多摆几种。
    static let fruitSize: Float = 0.36, crateSize: Float = 0.95, sproutSize: Float = 0.36, small: Float = 0.62, kinds = Garden.columns
    /// 贴在小东西上的画不用整张那么大，一排好几个也不占内存。
    private static let paper: CGFloat = 0.5

    private unowned let world: World3D
    let garden: Garden
    private let store: CropStore
    private(set) var fruits: [Fruit] = []
    private var leaving: [Thing] = []
    private var sprout: Thing?, crate: Thing?
    private weak var lush: Lush?
    private let soil = Entity()
    private var time: Float = 0, nextHop: Float = 4
    /// 正在台上：小芽不自己跳。
    var isBusy = false

    init(world: World3D, garden: Garden, store: CropStore) {
        self.world = world
        self.garden = garden
        self.store = store
        lush = world.lush
    }

    /// 地里还没摘的，从左到右；篮子里的。
    var ripe: [Fruit] { fruits.filter { !$0.isStored } }
    var stored: [Fruit] { fruits.filter(\.isStored) }
    /// 篮子里有哪几种。
    var basket: [Crop] {
        var seen = Set<String>()
        return stored.map(\.crop).filter { seen.insert($0.id).inserted }
    }

    // MARK: 摆在哪

    /// 地面多高：走路的动物家都在地上，取中间那只的。
    private lazy var ground: Float = {
        let all = world.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }()

    func stand(_ spot: [Float], up: Float = 0) -> SIMD3<Float> { SIMD3(spot[0], ground + up, spot[1]) }
    private static let soil: Float = 0.05

    /// 篮子里第 kind 种的第 k 个，一共 kinds 种。
    private func shelf(kind: Int, k: Int, kinds: Int) -> SIMD3<Float> {
        // 篮子一直转过来看着她，里面的跟着转
        let turn = simd_quatf(angle: crate?.facing ?? 0, axis: [0, 1, 0])
        let at = Garden.shelf(kind: kind, k: k, kinds: kinds)
        return stand(garden.basket, up: at.y) + turn.act(SIMD3<Float>(at.x, 0, at.z))
    }

    // MARK: 摆出来

    /// 离开这个世界：都收走。
    func clear() {
        for thing in fruits.map(\.thing) + [sprout, crate].compactMap({ $0 }) + leaving { thing.holder.removeFromParent() }
        soil.removeFromParent()
        fruits = []
        leaving = []
        sprout = nil
        crate = nil
    }

    /// 刚打开世界，幕布还盖着：土、篮子、上次没摘完和没送完的都已经在那儿了。
    func fill() {
        till()
        if let toy = Self.toy(garden.crate, id: "crate", size: Self.crateSize, isLush: world.lush != nil) {
            crate = add(Thing(id: "garden-crate", toy: toy, size: Self.crateSize, at: stand(garden.basket), scale: 1))
        }
        let all = store.planted(in: world.pack.id)
        // 最近种的几种，早的在左边，和 basket 的次序一样
        let kept = Array(all.filter { $0.stored > 0 }.prefix(Self.kinds).reversed())
        for (kind, crop) in kept.enumerated() {
            guard let toy = self.toy(of: crop) else { continue }
            for k in 0..<min(crop.stored, garden.beds.count) {
                let thing = Thing(id: "\(crop.id)-s\(k)", toy: toy.clone(recursive: true), size: Self.fruitSize, at: shelf(kind: kind, k: k, kinds: kept.count), scale: Self.small)
                fruits.append(Fruit(crop: crop, thing: add(thing), isStored: true))
            }
        }
        if let crop = all.first(where: { $0.ripe > 0 }) { grow(crop, scale: 1) }
        refresh()
    }

    /// 一垄土：几个压扁的圆球挨在一起。
    private func till() {
        var brown = PhysicallyBasedMaterial()
        brown.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: "#a9774f"))
        let material = Toon.convert(brown)
        soil.name = "soil"
        func ball(_ at: SIMD3<Float>, _ size: SIMD3<Float>) {
            let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [material])
            e.position = at
            e.scale = size
            soil.addChild(e)
        }
        let p = garden.plot
        ball(stand([(p[0] + p[2]) / 2, (p[1] + p[3]) / 2]), [(p[2] - p[0]) / 2, Self.soil * 0.7, (p[3] - p[1]) / 2])
        for bed in garden.beds { ball(stand(bed), [0.17, Self.soil, 0.17]) }
        world.root.addChild(soil)
        world.lush?.adopt(soil)
    }

    @discardableResult
    private func add(_ thing: Thing) -> Thing {
        world.root.addChild(thing.holder)
        thing.dress(in: world.lush)
        return thing
    }

    static func toy(_ prop: Garden.Prop, id: String, size: Float, isLush: Bool) -> ModelEntity? {
        guard let sheet = Food.sheet(Food(word: id, zh: "", parts: prop.parts, taste: nil)) else { return nil }
        let fills = Dictionary(uniqueKeysWithValues: prop.colors.enumerated().map { (String($0.offset + 2), $0.element) })
        let engine = PaperEngine(artID: id, sheet: sheet, fills: fills)
        return Toy.make(engine, size: size, wearing: engine.textureImage(scale: paper), isLush: isLush)
    }

    /// 她画的那张，鼓成立体的。
    private func toy(of crop: Crop) -> ModelEntity? {
        guard let food = Food.find(crop.word), let sheet = Food.sheet(food), let picture = store.picture(of: crop)?.cgImage else { return nil }
        return Toy.make(PaperEngine(artID: crop.id, sheet: sheet), size: Self.fruitSize, wearing: Self.half(picture), isLush: world.lush != nil)
    }

    private static func half(_ picture: CGImage) -> CGImage {
        guard let context = Paper.makeContext(scale: paper) else { return picture }
        context.interpolationQuality = .high
        context.draw(picture, in: Paper.bounds(context))
        return context.makeImage() ?? picture
    }

    /// 地里一排一样的。scale 是 0 时先埋着，等着一个个冒出来。
    func grow(_ crop: Crop, scale: Float) {
        guard let toy = self.toy(of: crop) else { return }
        for k in 0..<min(crop.count ?? 0, garden.beds.count) where k >= crop.picked ?? 0 {
            let thing = Thing(id: "\(crop.id)-\(k)", toy: toy.clone(recursive: true), size: Self.fruitSize, at: stand(garden.beds[k], up: Self.soil * 0.6), scale: scale)
            fruits.append(Fruit(crop: crop, thing: add(thing), isStored: false))
        }
        refresh()
    }

    /// 还没冒出来的都长好：中途去做别的了，回来地里也是满的。
    func ripen() { ripe.forEach { $0.thing.grow(to: 1) } }

    /// 地里空了，小芽就回来，请她再种。
    func refresh() {
        guard ripe.isEmpty, !isBusy else {
            if let old = sprout {
                old.leave()
                leaving.append(old)
                sprout = nil
            }
            return
        }
        guard sprout == nil, let toy = Self.toy(garden.sprout, id: "sprout", size: Self.sproutSize, isLush: world.lush != nil) else { return }
        let new = add(Thing(id: "garden-sprout", toy: toy, size: Self.sproutSize, at: stand(garden.beds[garden.beds.count / 2], up: Self.soil * 0.6), scale: 0))
        new.grow(to: 1)
        sprout = new
    }

    // MARK: 摘和送

    /// 摘下来，跳进篮子。
    func stow(_ fruit: Fruit) {
        let kinds = basket.map(\.id)
        fruit.isStored = true
        update(fruit.crop)
        // 第五种来了：最早的那种先收起来，画还在「我的创作」里
        if !kinds.contains(fruit.crop.id), kinds.count >= Self.kinds, let oldest = basket.filter({ $0.id != fruit.crop.id }).min(by: { $0.made < $1.made }) {
            for old in stored where old.crop.id == oldest.id { drop(old) }
        }
        fruit.thing.grow(to: Self.small)
        // 别的在 update 里自己挪好，刚摘的跳过去
        let all = basket, now = all.map(\.id).firstIndex(of: fruit.crop.id) ?? 0, k = stored.filter { $0.crop.id == fruit.crop.id }.count - 1
        fruit.thing.jump(to: shelf(kind: now, k: max(k, 0), kinds: all.count))
    }

    /// 同一次种的都记着新的数目。
    func update(_ crop: Crop) {
        for fruit in fruits where fruit.crop.id == crop.id { fruit.crop = crop }
    }

    private func drop(_ fruit: Fruit) {
        fruits.removeAll { $0 === fruit }
        fruit.thing.leave()
        leaving.append(fruit.thing)
    }

    /// 送到嘴边。
    func hand(_ fruit: Fruit, to mouth: SIMD3<Float>) {
        fruits.removeAll { $0 === fruit }
        update(fruit.crop)
        leaving.append(fruit.thing)
        fruit.thing.jump(to: mouth)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            fruit.thing.leave()
        }
    }

    // MARK: 点到了

    private func circle(of thing: Thing) -> (center: CGPoint, radius: CGFloat)? {
        guard let p = world.screenPoint(thing.center, in: world.viewSize),
              let top = world.screenPoint(thing.center + SIMD3<Float>(0, thing.size * 0.5, 0), in: world.viewSize) else { return nil }
        return (p, max(hypot(top.x - p.x, top.y - p.y), 30))
    }

    /// 小芽在屏幕上哪里，画板从那里长出来。
    var bedPoint: CGPoint? { world.screenPoint(stand(garden.beds[garden.beds.count / 2], up: 0.2), in: world.viewSize) }

    /// 手指点的是哪一样。actor 是同时点到的动物：它离手指更近就算它的。
    func touched(at point: CGPoint, over actor: Actor?) -> Hit? {
        func nearest(_ things: [Thing]) -> (far: CGFloat, id: String)? {
            things.compactMap { thing -> (far: CGFloat, id: String)? in
                guard let c = circle(of: thing) else { return nil }
                let far = hypot(c.center.x - point.x, c.center.y - point.y)
                return far < max(c.radius * 1.15, 40) ? (far, thing.id) : nil
            }.min { $0.far < $1.far }
        }
        let found: (far: CGFloat, hit: Hit)?
        if let near = nearest(fruits.map(\.thing)), let fruit = fruits.first(where: { $0.thing.id == near.id }) {
            found = (near.far, .fruit(fruit))
        } else if let near = nearest([sprout].compactMap { $0 }) {
            found = (near.far, .sprout)
        } else if let near = nearest([crate].compactMap { $0 }) {
            found = (near.far, .basket)
        } else {
            found = nil
        }
        guard let found else { return nil }
        if let actor, let p = world.screenPoint(actor.center, in: world.viewSize), hypot(p.x - point.x, p.y - point.y) < found.far { return nil }
        return found.hit
    }

    /// 点了小芽、篮子：动一下。
    func bump(_ hit: Hit) {
        switch hit {
        case .sprout: sprout?.hop()
        case .basket: crate?.shake(0.5)
        case .fruit(let fruit): fruit.thing.hop()
        }
    }

    // MARK: 每帧

    /// 小动物走路绕开它们。
    var presences: [Presence] { ([sprout, crate].compactMap { $0 } + ripe.map(\.thing)).map(\.presence) }

    func update(dt: Float) {
        time += dt
        let all = fruits.map(\.thing) + [sprout, crate].compactMap { $0 } + leaving
        // 家长关了又打开：也跟着换回新画法
        if world.lush !== lush {
            lush = world.lush
            for thing in all { thing.dress(in: lush) }
            lush?.adopt(soil)
        }
        let shown = basket
        for (kind, crop) in shown.enumerated() {
            for (k, fruit) in stored.filter({ $0.crop.id == crop.id }).enumerated() { fruit.thing.follow(shelf(kind: kind, k: k, kinds: shown.count)) }
        }
        // 篮子里的不落影子在半空
        let lifted = Set(stored.map(\.thing.id))
        let shade = world.lush?.footShade ?? 1
        for thing in all {
            thing.shade(lifted.contains(thing.id) ? 0 : shade)
            thing.update(dt: dt, time: time, eye: world.eye)
        }
        for thing in leaving where thing.isGone { thing.holder.removeFromParent() }
        leaving.removeAll { $0.isGone }
        if time > nextHop, !isBusy, !world.isHushed {
            nextHop = time + .random(in: 4...7)
            (sprout ?? ripe.randomElement()?.thing)?.hop()
        }
    }
}

extension Step {
    /// 一口一口地吃。
    static func eat(_ bites: Int) -> Step {
        Step { role, dt, _ in
            let bite: Float = 0.55, t = role.memo.time
            guard t < bite * Float(bites) else {
                role.actor.munch(0, dt: .infinity)
                return true
            }
            role.actor.stand(dt: dt)
            role.actor.munch(max(0, cos(t / bite * 2 * .pi)), bite: bite, dt: dt)
            return false
        }
    }
}
