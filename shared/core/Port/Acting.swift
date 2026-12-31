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
    /// 正说着话的那只，身体跟着声音动。
    let talk = Nod()
    var lush: Lush? { nil }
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
        fileprivate weak var world: World3D?
        /// 台上把镜头带过去以后，她自己动过镜头没有。
        var hands: Bool {
            get { world?.life?.handsOn ?? false }
            set { world?.life?.handsOn = newValue }
        }
        func pause() {}
    }

    /// 小玩法的画面（Port/Stage.swift 说它们怎么交给 Kotlin）；这个世界没有的是空的。
    var spring: SpringScene?, parade: ParadeScene?, doing: DoingScene?, welcome: WelcomeScene?, patrol: PatrolScene?
    var feast: FeastScene?, tidy: TidyScene?, toys: ToysScene?, tale: TaleScene?, movie: MovieScene?
    var mirror: MirrorScene?, draws: DrawScene?
    /// 上次停在这儿的那几样，Kotlin 都读好了没有。
    var hasRendered = false
    var target: SIMD3<Float> { life?.driver.pose.target ?? .zero }
    var doorPosition: SIMD3<Float>? { pack.door.flatMap { $0.count == 3 ? $0.vec3 : nil } }
    /// 潜水艇正巡游：哪样东西挪开原来的地方多少。
    var cruise: (entity: Entity, offset: SIMD3<Float>)?
    /// 撒一把亮点：哪样东西，或者 "at:x,y,z,多大"。
    var onSparkle: (String) -> Void = { _ in }
    private var nextGlitter = Date.distantPast
    private var boxes: [String: (offset: SIMD3<Float>, extents: SIMD3<Float>)] = [:]

    init(_ pack: WorldPack, _ actors: [String: Actor], _ props: [String: Entity] = [:]) {
        (self.pack, self.actors) = (pack, actors)
        entities = props.merging(actors.mapValues(\.entity)) { $1 }
        relay.world = self
    }

    /// 一样东西现在的外框（世界里的米）。大小只量一次，位置跟着它走。
    func box(_ id: String) -> (center: SIMD3<Float>, extents: SIMD3<Float>) {
        guard let entity = entities[id] else { return (.zero, .zero) }
        let at = entity.position
        if let known = boxes[id] { return (at + known.offset, known.extents) }
        let bounds = entity.visualBounds(relativeTo: nil)
        let offset = bounds.isEmpty ? SIMD3<Float>.zero : bounds.center - at, extents = bounds.isEmpty ? SIMD3<Float>.zero : bounds.extents
        boxes[id] = (offset, extents)
        return (at + offset, extents)
    }

    func updateScenes(dt: Float) {
        spring?.update(dt: dt)
        parade?.update(dt: dt)
        doing?.update(dt: dt)
        welcome?.update(dt: dt)
        patrol?.update(dt: dt)
        feast?.update(dt: dt)
        tidy?.update(dt: dt)
        toys?.update(dt: dt)
        tale?.update(dt: dt)
        movie?.update(dt: dt)
        mirror?.update(dt: dt)
        draws?.update(dt: dt)
    }

    // MARK: 小玩法要问的（iPad 在 World3D.swift）

    var isHeld: Bool { life?.isHeld ?? false }
    var viewSize: CGSize { life.map { CGSize(width: CGFloat($0.driver.rules.width), height: CGFloat($0.driver.rules.height)) } ?? .zero }
    func element(for hit: Entity) -> WorldPack.Element? { entities.first { $0.value === hit }.flatMap { pack.element($0.key) } }

    /// 照着一样东西复制一个小的：最长的一边 size 米，底边正中在原点。
    func copy(of id: String, size: Float) -> Entity? {
        guard entities[id] != nil else { return nil }
        let long = box(id).extents, k = size / max(long.max(), 0.01)
        return Toy.body(.copy(id, size), high: long.y * k, wide: max(long.x, long.z) * k)
    }

    func screenPoint(_ p: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        guard let pose = life?.driver.pose, size.height > 0 else { return nil }
        let from = pose.eye, ahead = simd_normalize(pose.target - from), side = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw)), up = simd_cross(side, ahead)
        let way = p - from, far = simd_dot(way, ahead)
        guard far > 0.01 else { return nil }
        let spread: Float = tan(life!.driver.rules.halfView) * far, wide = spread * Float(size.width / size.height)
        let x = simd_dot(way, side) / wide, y = simd_dot(way, up) / spread
        return CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: CGFloat((1 - y) / 2) * size.height)
    }

    func look(over places: [SIMD3<Float>]) { if !isHeld { life?.look(over: places) } }
    func goBack(to pose: CameraPose) { life?.fly(to: pose, duration: 1.2, slack: 100) }

    func thing(_ id: String, at spot: SIMD2<Float>? = nil, least: Float, isLoose: Bool = false) -> Framing.Thing? {
        if let actor = actors[id] {
            let now = actor.entity.position, at = spot.map { SIMD3<Float>($0.x, actor.home.y, $0.y) } ?? now
            return Framing.Thing(id: id, center: at + (actor.center - now), wide: actor.wide, tall: actor.height, least: least, isLoose: isLoose)
        }
        guard entities[id] != nil else { return nil }
        let b = box(id)
        return Framing.Thing(id: id, center: b.center, wide: max(b.extents.x, b.extents.z), tall: b.extents.y, least: least, slack: b.extents.max() / 2 + 0.1, isLoose: isLoose)
    }

    func framing(going: [String: SIMD2<Float>] = [:], besides: [Framing.Thing] = [], isFront: Bool = false) -> Framing {
        var bodies: [Framing.Thing] = besides
        for (id, actor) in actors where actor.medium != .land || actor.script != nil || going[id] != nil {
            if let one = thing(id, at: going[id], least: 0) { bodies.append(one) }
        }
        let rules = life!.driver.rules
        return Framing(rules: rules, around: life!.surroundings, bodies: bodies, front: isFront ? rules.home.yaw : nil)
    }

    @discardableResult
    func frame(_ things: [Framing.Thing], with hero: Framing.Thing? = nil, in framing: Framing) -> CameraPose {
        let now = destination
        guard !isHeld, !things.isEmpty else { return now }
        let pose = framing.pose(for: things, with: hero, from: now)
        guard pose != now else { return now }
        life?.fly(to: pose, duration: 1, slack: 100)
        return destination
    }

    func sparkle(at p: SIMD3<Float>, size: Float, colors: [SIMD3<Float>]) { onSparkle("at:\(p.x),\(p.y),\(p.z),\(size)") }
    /// 点了涂好的花草、树、房子：散开几点。动物会自己开心，不用这个。
    func glitter(_ id: String) {
        guard actors[id] == nil, awakeIDs.contains(id), entities[id] != nil, Beat.now() > nextGlitter else { return }
        nextGlitter = Beat.now().addingTimeInterval(0.4)
        onSparkle(id)
    }
    /// 等她久了，指给她看是哪一个：小动物蹦一下，别的闪一下。
    func beckon(_ id: String) {
        if let actor = actors[id] { actor.hopForJoy() } else {
            life?.praise(id)
            glitter(id)
        }
    }
    func greet(_ id: String) { actors[id]?.cheer(lookingAt: eye) }

    // MARK: 聊天要的（iPad 在 World3D.swift）

    func pop(_ id: String) { life?.praise(id) }
    func overview(around id: String?, duration: Float = 1) { life?.overview() }
    func lookAtWisher(_ id: String, at spot: SIMD3<Float>? = nil) {
        guard let actor = actors[id], !isHeld else { return }
        guard let spot else {
            life?.lookAtWisher(actor)
            return
        }
        life?.watch(actor, over: [spot])
    }
    func watch(_ id: String, over places: [SIMD3<Float>], clearing: Bool = false) {
        guard let actor = actors[id], !isHeld else { return }
        life?.watch(actor, over: places)
    }

    /// 说话时一伸一缩、点点头。样子和 iPad 的 World/Talk.swift 一样。
    @MainActor
    final class Nod {
        private(set) var who: String?
        var mouth: () -> Float = { 0 }
        private var stretch: Float = 0
        func turn(to id: String?) {
            guard who != id else { return }
            who = id
            stretch = 0
        }
        func update(dt: Float) {
            guard who != nil, !UIAccessibility.isReduceMotionEnabled else { return }
            stretch += (mouth() - stretch) * min(1, dt * 22)
        }
        /// 这只现在伸了多少；没在说就是 nil。
        func now(_ id: String) -> Float? { id == who && stretch > 0.001 ? stretch : nil }
    }
}

/// 小动物上台：看谁在做动作时一只一直做、别的站好；平时点到了做一下给她看。照着 iPad 的 World/PlayScene.swift。
@MainActor
final class Acting {
    private let actors: [String: Actor]
    let world: World3D
    private var stories: Stories { world.stories }
    private var roles: [Role] = []

    init(_ pack: WorldPack, _ actors: [String: Actor], _ props: [String: Entity]) {
        self.actors = actors
        world = World3D(pack, actors, props)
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
