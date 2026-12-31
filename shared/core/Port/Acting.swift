import Foundation
import RealityKit

/// 口令动作（Talk/TalkMoves.swift）和小故事（World/Stories.swift）要问 3D 世界的几样。安卓没有 iPad 的 World3D，由 Life 装好交给它。
@MainActor
final class World3D {
    fileprivate(set) var eye = SIMD3<Float>.zero, right = SIMD3<Float>(1, 0, 0)
    let pack: WorldPack
    let actors: [String: Actor], entities: [String: Entity]
    /// 镜头朝哪；小东西挂在哪。
    let camera = Entity(), root = Entity()
    let relay = Sounds()
    var lush: AnyObject? { nil }
    /// 正演着，别的动物安静一点。
    var isHushed = false { didSet { if isHushed != oldValue { actors.values.forEach { $0.hush(isHushed) } } } }
    /// 她点了空地，正走过去的那只。
    weak var called: Role?
    /// 给台上让出来的一条道（iPad 的 World/Aisle.swift，原样共用）。
    private(set) lazy var aisle = Aisle(world: self)
    /// 镜头正往哪飞。
    var destination: CameraPose { life!.driver.destination }
    /// Life 建好自己以后填上。
    weak var life: Life?
    private(set) lazy var stories = Stories(world: self)

    var awakeIDs: Set<String> { life?.awake ?? [] }
    var isAwakening: Bool { life?.isInCeremony ?? false }
    var isMakingRoom: Bool { isAwakening }
    /// 故事只在 Life 走每一帧时演，那时它一定在。
    var wishes: WishStage { life!.wishes }

    /// iPad 的涂色接力还没搬过来，只留出声这一样：叫谁、多大声、等几秒。
    @MainActor
    final class Sounds {
        var play: ((String, Float, Double) -> Void)?
        var isBusy: Bool { false }
        var isQuiet: Bool { true }
    }

    init(_ pack: WorldPack, _ actors: [String: Actor]) {
        (self.pack, self.actors) = (pack, actors)
        entities = actors.mapValues(\.entity)
    }
    func box(_ id: String) -> BoundingBox { entities[id]?.ownBounds ?? .empty }
}

/// 小动物上台：看谁在做动作时一只一直做、别的站好；平时点到了做一下给她看。照着 iPad 的 World/PlayScene.swift。
@MainActor
final class Acting {
    private let actors: [String: Actor]
    let world: World3D
    private var stories: Stories { world.stories }
    private var roles: [Role] = []

    init(_ pack: WorldPack, _ actors: [String: Actor]) {
        self.actors = actors
        world = World3D(pack, actors)
    }

    /// 每帧告诉它孩子从哪边看。
    func look(from eye: SIMD3<Float>, at target: SIMD3<Float>) {
        world.eye = eye
        let way = SIMD3<Float>(target.x - eye.x, 0, target.z - eye.z)
        if simd_length(way) > 0.001 { world.right = simd_normalize(SIMD3(-way.z, 0, way.x)) }
        let ahead = target - eye, flat = max(simd_length(way), 0.0001)
        world.camera.orientation = simd_quatf(angle: atan2(-ahead.x, -ahead.z), axis: [0, 1, 0]) * simd_quatf(angle: atan2(ahead.y, flat), axis: [1, 0, 0])
    }

    /// 手上没事、能来演的：元素 id → 怎么走动。正演着小故事时谁都不借。
    var free: [String: String] { stories.isPlaying ? [:] : actors.filter { $0.value.canPlay() }.mapValues { $0.element.behavior ?? "walk" } }

    /// 喂食时大家都站好等着，不会拖到一半走开。who 是说想吃的那只，请不来就返回 false。
    func gather(_ who: String?) -> Bool {
        let free = self.free.keys.sorted()
        guard !free.isEmpty, who.map(free.contains) ?? true else { return false }
        for id in free {
            let role = enter(actors[id]!, haste: 1)
            role.then(.face(nil), .until(always: true) { _ in false })
            roles.append(role)
        }
        return true
    }

    /// who 一直做 command，别的站好。有谁在地上忙着、请不来，它可能也在蹦，就先不演，返回 false。
    func begin(_ command: Command, by who: String, awake: Set<String>) -> Bool {
        let free = Set(self.free.keys)
        guard free.contains(who), actors.allSatisfy({ !awake.contains($0.key) || free.contains($0.key) || $0.value.medium == .air }) else { return false }
        for id in free.sorted() {
            let role = enter(actors[id]!, haste: 1)
            role.then(.face(nil))
            if id == who { for step in over(command.move, for: role.actor) { role.then(step) } } else { role.then(.until(always: true) { _ in false }) }
            roles.append(role)
        }
        return true
    }

    /// 请上台的。会飞会游、正在半空的没请。
    var cast: [String] { roles.map(\.actor.element.id) }

    /// 演完了，各自接着过日子。
    func end() {
        roles.forEach { $0.dismiss() }
        roles = []
    }

    /// 做一个动作给她看，做完自己走开。正忙着就返回 false。
    func show(_ command: Command, by id: String) -> Bool {
        guard let actor = actors[id], actor.canPlay() else { return false }
        let role = enter(actor, haste: 1.6)
        role.then(.face(nil))
        for step in command.move.steps(for: actor, in: world, to: command.to) { role.then(step) }
        shown = role
        return true
    }
    /// 角色不抓着动物，动物抓着角色；这里留一份好问它演完没有。
    private var shown: Role?

    // MARK: 点了空地，叫一只过来

    private var called: Role?

    /// 离 point 最近的、涂好又闲着的走过去，到了看着她跳一下。刚叫过来的那只还没走到，就让它改去新的地方。
    /// 谁都过不去（隔着河）：离那里最近的朝那边走到头，再叫 short，让它开口说一句。没有谁能走才是 false。
    func call(to point: SIMD2<Float>, short: @escaping @MainActor (String) -> Void) -> Bool {
        func send(_ role: Role, to spot: SIMD2<Float>, isShort: Bool) {
            role.then(.go(spot), .face(nil))
            if isShort { role.then(.run { short($0.actor.element.id) }, .hop()) } else { role.then(.hop()) }
        }
        func turn(_ role: Role, to spot: SIMD2<Float>, isShort: Bool = false) {
            role.restart()
            role.actor.stop()
            send(role, to: spot, isShort: isShort)
        }
        let now = called.flatMap { $0.isGone ? nil : $0 }
        if let now, let spot = now.actor.footing(near: point, within: 0.8) {
            turn(now, to: spot)
            return true
        }
        let free = actors.sorted { $0.key < $1.key }.compactMap { _, actor -> (actor: Actor, spot: SIMD2<Float>, far: Float)? in
            guard actor.canPlay(), let spot = actor.footing(near: point, within: 0.8) else { return nil }
            return (actor, spot, Geo.distance(actor.spot, spot))
        }
        guard let one = free.min(by: { $0.far < $1.far }) ?? nearest(to: point, or: now?.actor) else { return false }
        let isShort = Geo.distance(one.spot, point) > 0.8
        if let now, one.actor === now.actor {
            turn(now, to: one.spot, isShort: isShort)
            return true
        }
        let role = enter(one.actor, haste: 1.8)
        send(role, to: one.spot, isShort: isShort)
        called = role
        world.called = role
        return true
    }

    /// 谁都到不了 point 时派谁去：现在离得最近的，走到它够得着的最近一处。
    private func nearest(to point: SIMD2<Float>, or busy: Actor?) -> (actor: Actor, spot: SIMD2<Float>, far: Float)? {
        actors.sorted { $0.key < $1.key }.compactMap { _, actor -> (actor: Actor, spot: SIMD2<Float>, far: Float)? in
            guard actor.canPlay() || actor === busy, let spot = actor.footing(near: point, within: .infinity) else { return nil }
            return (actor, spot, Geo.distance(actor.spot, point))
        }.min { $0.far < $1.far }
    }

    private func enter(_ actor: Actor, haste: Float) -> Role {
        let role = Role(actor: actor, stories: stories, haste: haste)
        actor.enterStage(role)
        return role
    }

    /// 站在原地一遍遍地做，够她慢慢找。
    private func over(_ move: Command.Move, for actor: Actor) -> [Step] {
        let once: [Step]
        switch move {
        case .sleep: once = [.sleep { _ in false }]
        case .spin: once = [.whirl(2, seconds: 1.8), .wait(0.5, always: true)]
        case .dance: once = [.sway(2.7), .wait(0.4, always: true)]
        default: once = [.bounce(2, high: max(0.35, actor.height * 0.55)), .wait(0.6, always: true)]
        }
        return Array(repeating: once, count: 60).flatMap { $0 }
    }
}
