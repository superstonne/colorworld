import RealityKit

/// 玩具拿在手上、飞过去、插进笔筒、从画架里跳出来。什么时候做什么在 ToysPlay.swift。
@MainActor
final class ToysScene {
    @MainActor
    private final class Item {
        let id: String
        let holder = Entity()
        var from: SIMD3<Float>, to: SIMD3<Float>
        var time: Float = 0, long: Float, arc: Float
        /// 从多大变到 1。
        var small: Float
        /// 正拿着的是谁。
        weak var owner: Actor?
        init(_ id: String, from: SIMD3<Float>, to: SIMD3<Float>, long: Float, arc: Float, small: Float) {
            self.id = id
            self.from = from
            self.to = to
            self.long = long
            self.arc = arc
            self.small = small
        }
    }

    static let size: Float = 0.5
    private unowned let world: World3D
    private var items: [Item] = []
    private var hidden: [Entity] = []

    init(world: World3D) { self.world = world }

    /// 从架子上拿走：原来那个先藏起来，这样一共还是一个。
    private func take(_ id: String) {
        guard let entity = world.entities[id], entity.isEnabled else { return }
        entity.isEnabled = false
        hidden.append(entity)
    }

    private func add(_ item: Item, _ toy: Entity) {
        item.holder.name = "toy"
        item.holder.addChild(toy)
        item.holder.position = item.from
        item.holder.scale = SIMD3(repeating: item.small)
        world.root.addChild(item.holder)
        items.append(item)
    }

    /// 从架子飞到它手上。
    func hold(_ id: String, _ toy: Entity, by actor: Actor) {
        let from = world.box(id).center - SIMD3<Float>(0, Self.size / 2, 0)
        take(id)
        let item = Item(id, from: from, to: hand(actor), long: 0.9, arc: 0.5, small: 0.6)
        item.owner = actor
        add(item, toy)
    }

    /// 从架子飞到一处放下。
    func bring(_ id: String, _ toy: Entity, to spot: SIMD3<Float>) {
        let from = world.box(id).center - SIMD3<Float>(0, Self.size / 2, 0)
        take(id)
        add(Item(id, from: from, to: spot, long: 1, arc: 0.7, small: 0.8), toy)
    }

    /// 手上的那样放到 spot。
    func give(_ id: String, to spot: SIMD3<Float>) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        item.owner = nil
        item.from = item.holder.position
        item.to = spot
        item.time = 0
        item.long = 0.8
        item.arc = 0.4
        item.small = 1
    }

    /// 一支笔插进笔筒，第 k 支。桌上那支还在，还能再点。
    func plant(_ id: String, _ k: Int, at cup: SIMD3<Float>) {
        let box = world.box(id), slot = Toys.slot(k)
        guard let pen = world.copy(of: id, size: box.extents.max() * 0.7) else { return }
        // 往外歪：绕着和歪的方向垂直的横轴转
        let holder = Entity()
        holder.orientation = simd_quatf(angle: 0.24, axis: SIMD3<Float>(slot.lean.z, 0, -slot.lean.x))
        holder.addChild(pen)
        add(Item(id, from: box.center - SIMD3<Float>(0, box.extents.y / 2, 0), to: cup + slot.at, long: 0.6, arc: 0.6, small: 1), holder)
    }

    /// 从画架里跳到 spot。
    func pop(_ id: String, _ toy: Entity, from easel: String, to spot: SIMD3<Float>) {
        take(id)
        add(Item(id, from: world.box(easel).center, to: spot, long: 1, arc: 0.8, small: 0.05), toy)
    }

    /// 都收走，架子上的摆回来。
    func rest() {
        items.forEach { $0.holder.removeFromParent() }
        items = []
        hidden.forEach { $0.isEnabled = true }
        hidden = []
    }

    private func hand(_ actor: Actor) -> SIMD3<Float> {
        actor.entity.position + actor.upright.act(SIMD3<Float>(1, 0, 0)) * actor.size * 0.5 + SIMD3<Float>(0, actor.height * 0.3, 0)
    }

    func update(dt: Float) {
        for item in items {
            if let owner = item.owner { item.to = hand(owner) }
            item.time = min(item.long, item.time + dt)
            let k = item.time / item.long, e = k * k * (3 - 2 * k)
            item.holder.position = item.from + (item.to - item.from) * e + SIMD3<Float>(0, 4 * item.arc * e * (1 - e), 0)
            item.holder.scale = SIMD3(repeating: item.small + (1 - item.small) * e)
        }
    }
}
