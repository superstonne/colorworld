import RealityKit
import UIKit

/// 一个会动的角色：Blender 做好的骨骼动画 + 自己在世界里过日子。
/// 走的、游的在能走的地图上找路，逛几次回一次家；会飞的起飞、绕一圈、落回枝头。
/// 没涂色的也是活的：慢一点、近一点、歇得久一点，偶尔打盹，隔一阵转过来招呼孩子；涂好的满岛跑、常常开心一跳、互相串门。
/// 数字和浏览器试玩版 playground/src/rules.js 一致，先在那边调好再搬过来。
@MainActor
final class Actor {
    /// 在哪一层活动：同一层的才需要互相让路。
    enum Medium { case land, water, air }

    /// 过日子的劲头。
    struct Temper {
        /// 速度和动作一起乘多少。
        let pace: Float
        /// 一次想走多少米、最多走几秒；离家多少米以内。
        let trip: ClosedRange<Float>
        let longest: Float
        let range: Float
        /// 到站歇几秒，歇着时换小动作的机会，到站后开心一跳的机会。
        let rest: ClosedRange<Float>
        let extra: Float
        let hop: Float
        /// 会飞的一次绕几个点。
        let points: ClosedRange<Int>

        static let calm = Temper(pace: 0.75, trip: 0.7...2.2, longest: 12, range: 2.4, rest: 2.5...6.5, extra: 0.75, hop: 0, points: 1...2)
        static let happy = Temper(pace: 1.15, trip: 2.5...7, longest: 16, range: 99, rest: 1.2...3.5, extra: 0.6, hop: 0.45, points: 2...4)
    }

    /// 脾气：从名字算出来，每次打开都一样，所以没有两只动作一模一样。
    enum Trait: String { case tempo, patience, curious, sleepy }

    /// 转过去以后要做个动作给谁看。
    enum Audience { case child, pal, next }

    /// 和谁碰面。
    private struct Meeting {
        weak var pal: Actor?
        /// 是不是走过去的那只；还等多久。
        let isGoing: Bool
        var left: Float
    }

    /// 碰面：多远以内的、隔几秒才再碰面、面对面多留几米、最多等几秒、走到多近时等着的那只转过去看。
    private static let meetFar: Float = 6, meetEvery: ClosedRange<Float> = 15...30, meetRoom: Float = 0.08, meetWait: Float = 22, meetLook: Float = 2.5
    /// 走着走着隔几秒开心一跳。
    private static let joyEvery: ClosedRange<Float> = 8...18
    /// 没涂色的被点到后，在原地等孩子几秒，好让画板对准它。
    private static let stay: Float = 8

    let element: WorldPack.Element
    let entity: Entity
    let medium: Medium
    /// 身体半径，找路和让路用（米）。
    let body: Float
    /// 身体的中心离脚底多高、身体最长的一边有多长（米），点选用。
    let middle: Float
    let size: Float
    /// 身体多宽、多高（米），镜头让开时用。
    let wide: Float
    let height: Float
    /// 身子的正中往它右手边偏多少（米）。小蛇弯着身子，偏得多，钻帐篷的门时要让回来。
    let aside: Float
    /// 转一圈身体扫到的最远处，互相避让用。
    let reach: Float

    private let model: Entity
    /// 平时待的地方。蝴蝶会搬到涂好的花上。
    private(set) var home: SIMD3<Float>
    private let speed: Float
    private let tempo: Float
    private let patience: Float
    private let curious: Float
    private let sleepy: Float
    /// 会飞的在空中飞多高：活动区中心的高度，不低于落脚点。
    private var cruise: Float
    private var planner: TripPlanner
    private let places: Set<Int>
    private var clips: [String: AnimationResource] = [:]
    private var playing: String?
    /// 涂好了没有。没涂色的也在过日子，只是安静一点。
    private var awake = false

    /// 现在的朝向（绕 Y，弧度）。
    private var yaw: Float
    /// 还要经过的点，空的就是停着。
    private var path: [SIMD3<Float>] = []
    private var trips = 0
    /// 停下来还要歇多久。
    private var rest: Float = 2
    /// 当前这段待机动作还剩多久，播完换一段。
    private var idleLeft: Float = 0
    /// 停下后要慢慢转到的朝向。
    private var settle: Float?
    /// 地方太小走不开：原地做一轮动作，还剩多久。
    private var stepping: Float = 0
    /// 被别的动物挡住多久了。
    private var blocked: Float = 0
    /// 这次出门连着绕了几次路。
    private var yields = 0
    /// 一步也走不了多久了。真的被困死（15 秒）才在 squeeze 秒里挤过去。
    private var trapped: Float = 0
    private var squeeze: Float = 0
    /// 这一帧别的动物都在哪。
    private var near: [Presence] = []
    /// 飞着时被点到：先扇着翅膀转向镜头回应一下，再飞回落脚点开心。
    private var salute: Float = 0
    private var saluteYaw: Float = 0
    private var happyAtHome: SIMD3<Float>?
    private var leap: Leap?
    /// 在空中停一下（跟着回到门边时），然后飞回家。
    private var hover: Float = 0
    /// 被点到：先转向镜头，再开心。
    private var greeting: Float?
    private var happyLeft: Float = 0
    /// move 动作播了多久，跳着走的只在腾空时前进。
    private var moveClock: Float = 0
    /// 正在播的 move 动作，用来调快慢；这次起步走了多久。
    private var mover: AnimationPlaybackController?
    private var started: Float = 0
    private var strode = false
    private var striding = false
    /// 唤醒仪式中，位置由仪式控制。仪式一开始就放下手里的事站好；青蛙跳到一半的，仪式完了接着跳完。
    var inCeremony = false {
        didSet {
            guard inCeremony, !oldValue else { return }
            celebrated = true
            dropAll()
            path = []
            playing = nil
            if medium == .air, !isPerched { playMove() } else { play("idle") }
        }
    }
    /// 仪式刚做完：马上开始过日子，不用排队。
    private var celebrated = false
    /// 刚打开世界，还没排好谁先动；lot 是抽到的签。
    private var opening = false
    private var lot: Float = 0
    /// 还要过多久想招呼孩子；上次招呼完过了多久。
    private var twitch: Float = .random(in: 4...16)
    private var quiet: Float = 99
    /// 转过去以后做个动作给谁看，做哪个动作。
    private var hail: Audience?
    private var show = "happy"
    /// 正在打盹，还睡多久；这次过日子过了多久。
    private var nap: Float = 0
    private var age: Float = 0
    /// 正在和谁碰面；过多久才想再碰面。
    private var date: Meeting?
    private var social: Float = 0
    /// 涂好的走着走着，还要过多久开心一跳。
    private var joy: Float = 0
    /// 正在带孩子去看下一个：看哪、快几倍。
    private var guide: (spot: SIMD2<Float>, haste: Float)?
    var isGuiding: Bool { guide != nil }
    /// 轮到涂它了：在原地等孩子，不走开。
    var isInvited = false
    /// 正在问「谁在跳」：别的都站好，不走开、不蹦、不打盹，不然分不清是谁。
    private var isHushed = false
    /// 站住了，正对着孩子说话。
    private var isAttending = false
    /// 还有几秒算是在出声；正在嚼东西。这两样时嘴自己动，不换别的小动作。
    private var voiced: Float = 0
    private var isChewing = false
    /// 正在演小故事：身体听它的（Stories.swift）。
    private(set) var script: Role?
    /// 演的时候身子前后倒了多少（弧度）。
    private var tilt: Float = 0
    /// 跑起来的那一蹿：跑了几秒；这一帧抬高了多少；抬完在多高。
    private var bounding: Float = 0
    private var lift: (by: Float, at: Float)?
    /// 在水面下的浮上来给她看（surface）；floated 是现在浮起来多少米。
    private var isSurfacing = false
    private var floated: Float = 0
    private var isRunning: Bool { script?.isRunning == true && medium == .land && !isGentle }
    /// 镜头在哪，World3D 每帧告诉它；没告诉时当成在岛的正前方。
    var eye: SIMD3<Float>?

    init(element: WorldPack.Element, entity: Entity, model: Entity, nav: NavMap?) {
        self.element = element
        self.entity = entity
        self.model = model
        let home = element.home?.vec3 ?? .zero
        self.home = home
        yaw = (element.heading ?? 0) * .pi / 180
        let medium: Medium
        switch element.behavior {
        case "fly", "dive": medium = .air      // dive：海底世界里到处游，动起来和飞一样，说话说 swim
        case "swim", "float": medium = .water
        default: medium = .land
        }
        self.medium = medium
        let speed = element.speed ?? Self.usualSpeed(element.behavior)
        self.speed = speed
        tempo = Self.trait(.tempo, of: element.id)
        patience = Self.trait(.patience, of: element.id)
        curious = Self.trait(.curious, of: element.id)
        sleepy = Self.trait(.sleepy, of: element.id)

        let bounds = Self.bodyBounds(of: model, in: entity)
        let extents = bounds.isEmpty ? SIMD3<Float>(repeating: 0.5) : bounds.extents
        middle = bounds.isEmpty ? 0.25 : bounds.center.y
        size = max(extents.x, extents.y, extents.z)
        wide = max(extents.x, extents.z)
        height = extents.y
        aside = bounds.isEmpty ? 0 : bounds.center.z
        let low = bounds.isEmpty ? SIMD3<Float>(repeating: -0.25) : bounds.min, high = bounds.isEmpty ? SIMD3<Float>(repeating: 0.25) : bounds.max
        let farX = max(-low.x, high.x), farZ = max(-low.z, high.z)
        reach = (farX * farX + farZ * farZ).squareRoot()
        var body = min(max(max(extents.x, extents.z) * 0.4, 0.08), 0.35)

        let spot = SIMD2<Float>(home.x, home.z)
        var grid: NavGrid?
        var cells: [Int] = []
        if let nav, medium != .air {
            let g = medium == .water ? nav.water : nav.land
            // 青蛙这样待在荷叶上的，家不在能走的地方，就留在自己的活动圈里
            if g.clearance(spot) > 0 {
                // 家门口比身体窄一点时稍微侧着身，别把它关在家里
                if g.clearance(spot) < body { body = max(body * 0.6, g.clearance(spot)) }
                cells = g.reachable(from: spot, radius: body)
                if !cells.isEmpty { grid = g }
            }
        }
        self.body = body
        let center = element.roam?.center.vec3 ?? home
        cruise = max(center.y, home.y)
        planner = TripPlanner(stride: speed * element.moveCycle, cells: cells, grid: grid,
                              center: SIMD2(center.x, center.z), radius: element.roam?.radius ?? 0, body: body)
        places = Set(cells)

        guard let timeline = model.availableAnimations.first ?? model.findAnimated()?.availableAnimations.first else { return }
        for (name, range) in element.anims ?? [:] where range.count == 2 {
            let start = Double(range[0] - 1) / 24, end = Double(range[1]) / 24
            let view = AnimationView(source: timeline.definition, repeatMode: name == "happy" ? .none : .repeat,
                                     trimStart: start, trimEnd: end)
            clips[name] = try? AnimationResource.generate(with: view)
        }
    }

    // MARK: 身上的衣服（Wear/Clothes.swift）

    /// 骨头和时间轴都和它一样、跟着它一起动的模型。
    private struct Follower {
        let model: Entity
        let clips: [String: AnimationResource]
        var player: AnimationPlaybackController?
    }
    private var followers: [Follower] = []
    /// 身体最近一次放的是哪一段，衣服半路穿上时从同一刻接着放。
    private var now: (name: String, player: AnimationPlaybackController)?

    /// 身体的模型在世界里的位置和大小。
    var place: simd_float4x4 { model.transformMatrix(relativeTo: nil) }

    /// 让一件衣服跟着一起动。它没有动作、少了几段，就不穿，免得身体动了衣服留在原地。
    func join(_ other: Entity) -> Bool {
        guard let timeline = other.availableAnimations.first ?? other.findAnimated()?.availableAnimations.first else { return false }
        var made: [String: AnimationResource] = [:]
        for name in clips.keys {
            guard let range = element.anims?[name], range.count == 2 else { continue }
            let view = AnimationView(source: timeline.definition, repeatMode: name == "happy" ? .none : .repeat,
                                     trimStart: Double(range[0] - 1) / 24, trimEnd: Double(range[1]) / 24)
            made[name] = try? AnimationResource.generate(with: view)
        }
        guard made.count == clips.count else { return false }
        var new = Follower(model: other, clips: made)
        if let now, let clip = made[now.name] {
            let player = (other.findAnimated() ?? other).playAnimation(clip, transitionDuration: 0, startsPaused: false)
            player.speed = now.player.speed
            player.time = now.player.time
            new.player = player
        }
        followers.append(new)
        return true
    }

    func part(with other: Entity) { followers.removeAll { $0.model === other } }

    /// 每只动物的脾气：从 id 算出来的固定的数，和试玩版算出来一样。
    nonisolated static func trait(_ kind: Trait, of id: String) -> Float {
        var h: UInt32 = 2_166_136_261
        for byte in (kind.rawValue + id).utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        h = (h ^ (h >> 15)) &* 0x2c1b_3c6d
        h ^= h >> 13
        let k = Float(Double(h) / 4_294_967_296)
        switch kind {
        case .tempo: return 0.92 + 0.16 * k
        case .patience, .curious: return 0.75 + 0.55 * k
        case .sleepy: return 0.5 + k
        }
    }

    /// 内容包没写速度时用的（米/秒）。
    static func usualSpeed(_ behavior: String?) -> Float {
        switch behavior {
        case "fly": return 0.9
        case "swim": return 0.6
        case "dive": return 0.55
        case "float": return 0.25
        case "hop": return 0.55
        default: return 0.45
        }
    }

    /// 平时的朝向：manifest 的 heading（度，绕 Y）；模型本身面朝 +X。
    static func facing(_ element: WorldPack.Element) -> simd_quatf {
        simd_quatf(angle: (element.heading ?? 0) * .pi / 180, axis: [0, 1, 0])
    }

    /// 身体的大小，不算脚下的影子。
    private static func bodyBounds(of model: Entity, in holder: Entity) -> BoundingBox {
        var box = BoundingBox.empty
        func visit(_ e: Entity) {
            if e.components.has(ModelComponent.self), !Toon.isShadow(e) {
                box = box.union(e.visualBounds(recursive: false, relativeTo: holder))
            }
            for child in e.children { visit(child) }
        }
        visit(model)
        return box
    }

    var spot: SIMD2<Float> { SIMD2(entity.position.x, entity.position.z) }
    /// 身体中心的世界坐标。
    var center: SIMD3<Float> { entity.position + SIMD3<Float>(0, middle, 0) }
    /// 会飞的是不是站在落脚点上。
    var isPerched: Bool { simd_distance(entity.position, home) < 0.03 }
    /// 给别的动物看的样子。
    var presence: Presence {
        let y = entity.position.y
        return Presence(id: element.id, at: spot, reach: reach, low: y, high: y + height, isAir: medium == .air, actor: self)
    }
    private var temper: Temper { awake ? .happy : .calm }
    /// 现在的快慢：走的速度和动作的快慢一起乘这个数，脚才不打滑。
    private var vigor: Float { temper.pace * tempo * zip * (guide?.haste ?? 1) * (script?.haste ?? 1) }
    /// 走得慢的（小猫每秒 0.15 米）在全景里看着像没动：脚步和速度一起加快，最多 1.7 倍，加到每秒 0.36 米为止。
    private var zip: Float { medium == .air ? 1 : min(1.7, max(1, 0.36 / speed)) }
    /// 现在全速每秒走多少米。
    private var swift: Float { speed * vigor }
    private var mates: [Actor] { near.compactMap(\.actor) }
    /// 减弱动态效果：没涂色的留在原地待机、打盹，谁都不自己蹦。
    private var isGentle: Bool { UIAccessibility.isReduceMotionEnabled }
    /// 没有要紧事（闲着，或者只是在地上闲逛），可以和伙伴碰面。
    private var isFree: Bool {
        awake && script == nil && !inCeremony && medium != .air && leap == nil && hail == nil && date == nil && guide == nil && greeting == nil
            && happyLeft <= 0 && stepping <= 0 && squeeze <= 0 && social <= 0
    }
    private var usualYaw: Float { (element.heading ?? 0) * .pi / 180 }

    // MARK: 动作

    /// 不给 speed 就按自己的快慢播。phase：从这一段的几成处开始播。
    private func play(_ name: String, speed: Float? = nil, blend: TimeInterval = 0.25, phase: Float = 0) {
        guard playing != name, let clip = clips[name] else { return }
        playing = name
        if name == "move" { moveClock = 0 }
        let target = model.findAnimated() ?? model
        let controller = target.playAnimation(clip, transitionDuration: blend, startsPaused: false)
        controller.speed = speed ?? tempo
        if phase > 0 { controller.time = TimeInterval(phase * element.seconds(of: name)) }
        mover = name == "move" ? controller : nil
        now = (name, controller)
        for i in followers.indices {
            guard let same = followers[i].clips[name] else { continue }
            let one = followers[i].model, player = (one.findAnimated() ?? one).playAnimation(same, transitionDuration: blend, startsPaused: false)
            player.speed = controller.speed
            if phase > 0 { player.time = controller.time }
            followers[i].player = player
        }
    }

    private func playMove(phase: Float = 0) { play("move", speed: (element.moveRate ?? 1) * vigor, phase: phase) }

    /// 走路的动物，脚步快慢跟着身体实际走的速度，脚才不打滑。share：现在是全速的几成。
    private func keepStep(_ share: Float) {
        guard strides, playing == "move" else { return }
        // 跑的时候有一半时间在半空，脚不用倒腾那么快
        guard let mover else { return }
        mover.speed = (element.moveRate ?? 1) * vigor * share * (isRunning ? 0.7 : 1)
        for one in followers { one.player?.speed = mover.speed }
    }

    private var strides: Bool { element.behavior == "walk" }

    /// 一段动作按自己的快慢播完要几秒。
    private func lasts(_ name: String) -> Float { max(element.seconds(of: name) / tempo, 0.5) }

    /// 待机：几种小动作换着来，歇的时间不够播完时就不换，免得耽误出门。
    private func idle(dt: Float) {
        idleLeft -= dt
        if voiced > 0, playing == "talk" { return }
        if isChewing, playing == "chew" { return }
        if let playing, playing.hasPrefix("idle"), idleLeft > 0 { return }
        let extras = ["idle2", "idle3"].filter { clips[$0] != nil && $0 != playing && rest >= lasts($0) * 0.7 }
        var next = "idle"
        if let extra = extras.randomElement(), Float.random(in: 0...1) < temper.extra { next = extra }
        idleLeft = lasts(next)
        play(next)
    }

    /// 放下正在做的事（不管走到哪）。
    private func dropAll() {
        part()
        guide = nil
        greeting = nil
        settle = nil
        hail = nil
        stepping = 0
        hover = 0
        happyLeft = 0
        salute = 0
        happyAtHome = nil
        nap = 0
    }

    /// 开始过日子。isAwake：涂好了；没涂色的也是活的，只是安静一点。
    func wake(_ isAwake: Bool) {
        dropAll()
        awake = isAwake
        playing = nil
        trapped = 0
        path = []
        age = 0
        social = .random(in: 0...Self.meetEvery.lowerBound)
        joy = .random(in: Self.joyEvery)
        opening = !celebrated
        lot = .random(in: 0...1)
        celebrated = false
        rest = medium == .air ? 0.3 : .random(in: 0.8...3)
        // 仪式开始时正跳到一半：接着跳完，不停在水面上
        if let leap, leap.time > 0.2, simd_distance(entity.position, leap.from) > 0.01, simd_distance(entity.position, leap.position) < 0.01 {
            playMove(phase: min(leap.time, 0.99))
            return
        }
        leap = nil
        if medium == .air, simd_distance(entity.position, home) > 0.1 {
            opening = false
            flyHome()
            return
        }
        // 每只从不同的地方开始播，不会一起点头
        let phase = Float.random(in: 0..<1)
        idleLeft = lasts("idle") * (1 - phase)
        play("idle", phase: phase)
    }

    /// 刚打开世界：按抽的签在 5 秒里一只接一只动起来，最前面的一开始就在走。
    private func awaitTurn() {
        opening = false
        let others = mates, rank = others.filter { $0.lot < lot }.count
        rest = max(0, (Float(rank) + Float.random(in: 0..<1)) / Float(others.count + 1) * 5 - 1)
    }

    /// 开心一下。给了镜头的位置就先转过去看着孩子。
    func cheer(lookingAt eye: SIMD3<Float>? = nil) {
        guard let eye, !inCeremony else {
            beHappy()
            return
        }
        if hail != nil { happyLeft = 0 }      // 正在和别人打招呼：马上转过来看孩子
        part()
        guide = nil
        hail = nil
        settle = nil
        stepping = 0
        nap = 0
        if !awake, leap == nil, medium != .air || isPerched { path = [] }
        let heading = Geo.heading(from: spot, to: SIMD2(eye.x, eye.z))
        if leap != nil {        // 跳到一半，落地再开心
            happyAtHome = eye
            return
        }
        if medium == .air, !isPerched {
            salute = 0.9
            saluteYaw = heading
            happyAtHome = eye
            path = []
            hover = 0
            return
        }
        greeting = heading
    }

    private func beHappy() {
        greeting = nil
        happyAtHome = nil
        guard clips["happy"] != nil else { return }
        // 半空中不播站着的动作
        if medium == .air, !isPerched {
            playMove()
            return
        }
        playing = nil
        play("happy", blend: 0.15)
        happyLeft = lasts("happy")
    }

    /// 开心完（或者招呼完）接着过日子。
    private func resume() {
        let shown = hail
        hail = nil
        playing = nil
        idleLeft = 0
        if inCeremony {
            idle(dt: 0)
            return
        }
        switch shown {
        case .child:
            quiet = 0
            pause()
        case .pal:
            date = nil
            social = .random(in: Self.meetEvery)
            rest = .random(in: 0.6...3)
        case .next:
            // 看完那边，回头看看孩子
            rest = 4
            if let eye {
                greeting = Geo.heading(from: spot, to: SIMD2(eye.x, eye.z))
                return
            }
        case nil:
            if !awake, path.isEmpty { rest = Self.stay }
        }
        if !path.isEmpty || hover > 0 { playMove() } else if nap <= 0 { idle(dt: 0) }
    }

    // MARK: 歇着时

    /// 停下来歇一会儿；没涂色的有时打个盹，同时最多两只，自己会醒。
    private func pause() {
        rest = Float.random(in: temper.rest) * patience
        idleLeft = 0
        guard !awake, !isHushed, clips["sleep"] != nil, age >= 10, medium != .air || isPerched,
              mates.filter({ $0.nap > 0 }).count < 2, Float.random(in: 0...1) < 0.2 * sleepy else { return }
        nap = .random(in: 9...17)
        play("sleep", blend: 0.6)
    }

    /// 没涂色的隔一阵转过来看看孩子，做个小动作：「给我涂颜色吧」。一次只有一只，两次之间至少隔 4 秒。
    private func beckon() -> Bool {
        guard !awake, !isHushed, twitch <= 0, medium != .air || isPerched,
              !mates.contains(where: { $0.hail == .child || $0.quiet < 4 }) else { return false }
        twitch = Float.random(in: 18...34) / curious
        let extras = ["idle2", "idle3"].filter { clips[$0] != nil }
        let hops = !isGentle && Float.random(in: 0...1) < 0.5
        let look = eye ?? SIMD3<Float>(0, 0, 18)
        face(SIMD2(look.x, look.z), for: .child, show: hops ? "happy" : extras.randomElement() ?? (isGentle ? "idle" : "happy"))
        return true
    }

    /// 转过去，然后做个动作给它看。
    private func face(_ point: SIMD2<Float>, for audience: Audience, show name: String) {
        settle = Geo.heading(from: spot, to: point)
        hail = audience
        show = name
    }

    private func showOff() {
        guard show != "happy", clips[show] != nil else {
            beHappy()
            if happyLeft <= 0 { resume() }
            return
        }
        playing = nil
        play(show)
        happyLeft = lasts(show)
    }

    /// 孩子点它了：没涂色的停在原地别走开。涂好的转过来开心一下再接着走，这里不用管。
    func standStill() {
        guard !awake, !inCeremony, leap == nil, medium != .air else { return }
        dropAll()
        path = []
        if playing?.hasPrefix("idle") != true {
            idleLeft = 0
            idle(dt: 0)
        }
        rest = max(rest, Self.stay)
    }

    // MARK: 接力（Relay.swift）

    /// 带孩子去看 target 那边：快步过去，朝着它开心一下，再回头看孩子。size：那边那个东西的半径；top：它有多高。
    func lead(to target: SIMD3<Float>, size: Float, top: Float) -> Bool {
        guard !inCeremony, leap == nil else { return false }
        dropAll()
        path = []
        opening = false
        let here = spot, to = SIMD2<Float>(target.x, target.z), usual = swift
        func haste(_ far: Float) -> Float { min(3, max(1, far / (usual * 3))) }
        if medium == .air {
            let d = max(Geo.distance(here, to), 0.01), k = max(0, d - size - 0.35) / d, end = here + (to - here) * k
            path = [SIMD3<Float>(end.x, top + 0.25, end.y)]
            hover = 2.5
            guide = (to, haste(d * k))
            playMove()
            return true
        }
        let crowd = presence.crowd(near, body: body), room = size + reach + 0.12, far = Geo.distance(here, to)
        // 站近一点、少绕路，别站到孩子和那个东西中间挡着
        let look = eye ?? SIMD3<Float>(0, 0, 18), toEye = SIMD2<Float>(look.x, look.z) - to, view = max(Geo.distance(.zero, toEye), 0.01)
        func cost(_ q: SIMD2<Float>) -> Float {
            let d = Geo.distance(q, to), front = ((q - to) * toEye).sum() / view / max(d, 0.01)
            return d + Geo.distance(q, here) * 0.15 + 2 * max(0, front - 0.25)
        }
        if let grid = planner.grid, spots.isEmpty {
            var options: [(at: SIMD2<Float>, cost: Float)] = []
            for i in planner.cells {
                let q = grid.center(i), d = Geo.distance(q, to)
                if d <= room || d >= far - 0.2 || crowd.contains(where: { Geo.distance($0.at, q) < $0.radius + body }) { continue }
                options.append((q, cost(q)))
            }
            options.sort { $0.cost < $1.cost }
            for option in options.prefix(4) {
                guard let route = planner.route(from: here, to: option.at, avoiding: crowd) else { continue }
                guide = (to, haste(Geo.length(from: here, route)))
                follow(route, y: entity.position.y)
                return true
            }
        }
        point(at: to)      // 过不去：原地转过去看
        return true
    }

    /// 朝着下一个开心一下。
    private func point(at target: SIMD2<Float>) {
        guide = nil
        face(target, for: .next, show: "happy")
    }

    /// 会飞的搬到新的落脚点，以后就住在那边。from：从哪飞进画面。
    func moveIn(_ perch: SIMD3<Float>, from: SIMD3<Float>?) {
        dropAll()
        path = []
        opening = false
        if let from { entity.position = from }
        home = perch
        cruise = max(cruise, perch.y + 0.3)
        planner.center = SIMD2(perch.x, perch.z)
        let far = Geo.distance(spot, planner.center)
        guide = (planner.center, min(4.8, max(1, far / (swift * 1.2))))
        flyHome()
    }

    /// 轮到它了：在原地等孩子。在外面飞的快点回来。
    func stay(for seconds: Float) {
        standStill()
        if medium == .air, !isPerched, !inCeremony {
            dropAll()
            path = []
            guide = (SIMD2(home.x, home.z), 2.5)
            flyHome()
        }
        rest = max(rest, seconds)
    }

    /// 招呼一下孩子：看着她跳一跳。
    func wave() {
        guard !isGentle, !isHushed, path.isEmpty, hover <= 0, leap == nil, hail == nil, greeting == nil, happyLeft <= 0, !inCeremony,
              medium != .air || isPerched else { return }
        nap = 0
        stepping = 0
        let look = eye ?? SIMD3<Float>(0, 0, 18)
        face(SIMD2(look.x, look.z), for: .child, show: "happy")
    }

    /// 直接转过去，仪式开始前用（那时画板还盖着）。
    func turnNow(to point: SIMD3<Float>) {
        yaw = Geo.heading(from: spot, to: SIMD2(point.x, point.z))
        entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
    }

    // MARK: 许愿（WishScene.swift）

    /// 涂好了、在陆地上走、现在就站在能走的地方的，才跑得到掉下来的东西跟前。
    var canFetch: Bool { awake && medium == .land && spots.isEmpty && !inCeremony && (planner.grid?.clearance(spot) ?? 0) > 0 }
    /// 正在跑过去。
    var isFetching: Bool { !path.isEmpty }

    /// 放下手里的事，站在原地。
    func halt() {
        guard leap == nil, !inCeremony else { return }
        dropAll()
        path = []
        squeeze = 0
        opening = false
        hold()
        playing = nil
        idleLeft = 0
        idle(dt: 0)
    }

    /// 每帧叫一次：别走开，也不去找伙伴。
    func hold() {
        rest = max(rest, 3)
        social = max(social, 3)
    }

    /// 一口一口地吃：身子往前点一下，嘴跟着嚼。share 是点到几成；bite 是一口几秒，nil 是还没开始咬或者吃完了。
    func munch(_ share: Float, bite: Float? = nil, dt: Float) {
        isChewing = bite != nil && !isGentle && clips["chew"] != nil
        // 孩子正好点了它：先高兴，再接着嚼
        if isChewing, let bite, playing?.hasPrefix("idle") == true || playing == "talk" {
            play("chew", speed: element.seconds(of: "chew") / bite, blend: 0.08)
        }
        lean(toward: isGentle ? 0 : -0.22 * share, limit: 3 * dt)
    }

    func letGo() {
        isChewing = false
        lean(toward: 0, limit: .infinity)
        rest = min(rest, 1)
        social = max(social, 6)
    }

    // MARK: 说话（Talk.swift）

    /// 开口说话：闲着的、在逛的站住，转过来看着孩子。正在演小故事、开心、去吃东西、飞着的，接着做手里的，边做边说。
    func attend(lookingAt eye: SIMD3<Float>) {
        guard script == nil, !inCeremony, leap == nil, guide == nil, !isAnswering, medium != .air || isPerched else { return }
        halt()
        settle = Geo.heading(from: spot, to: SIMD2(eye.x, eye.z))
        isAttending = true
    }

    /// 说着话时每帧叫一次，别走开。孩子点了它，它照样回应。
    func keepTalking() { if isAttending { hold() } }

    /// 每帧告诉它自己的声音有多大（0–1）：站着时嘴跟着一张一合，停顿时合上；没有下巴的角色只动身体。
    func speak(_ mouth: Float, dt: Float) {
        guard !isGentle, clips["talk"] != nil else { return }
        voiced = mouth > 0.12 ? 0.25 : voiced - dt
        if voiced > 0 {
            if playing?.hasPrefix("idle") == true { play("talk", speed: 1, blend: 0.1) }
        } else if playing == "talk" {
            idleLeft = lasts("idle")
            play("idle", blend: 0.18)
        }
    }

    func doneTalking() {
        voiced = 0
        guard isAttending else { return }
        isAttending = false
        rest = min(rest, 1)
    }

    /// 别人在许愿：地上的先原地待着，不走到镜头前面，也不踩到掉下来的东西。
    func giveWay() {
        guard medium == .land, script == nil, leap == nil, !inCeremony, spots.isEmpty else { return }
        if !path.isEmpty { halt() }
        rest = max(rest, 1 + lot * 3)
        social = max(social, 3)
    }

    /// 挡着镜头了：走到旁边最近的一处。isClear：站在那里就不挡了。swimming：在水里的也让。
    func stepAside(swimming: Bool = false, where isClear: (SIMD2<Float>) -> Bool) {
        guard medium == .land || swimming && medium == .water, script == nil, !inCeremony, leap == nil, guide == nil, !isAnswering, spots.isEmpty, let grid = planner.grid else { return }
        if let end = path.last, isClear(SIMD2(end.x, end.z)) { return }      // 已经在让了
        let here = spot, crowd = presence.crowd(near, body: body)
        let open = planner.cells.map { grid.center($0) }.filter { q in
            isClear(q) && !crowd.contains { Geo.distance($0.at, q) < $0.radius + body }
        }.sorted { Geo.distance($0, here) < Geo.distance($1, here) }
        for q in open.prefix(4) {
            guard let route = planner.route(from: here, to: q, avoiding: crowd) else { continue }
            dropAll()
            opening = false
            follow(route, y: entity.position.y)
            return
        }
    }

    /// 台上要去的、已经站着的那一处：别的动物别占着。
    var claim: (at: SIMD2<Float>, reach: Float)? { script?.goal.map { (at: $0, reach: reach) } }

    /// 平常的步子走到 point 要几秒。过不去、不在地上走是 nil。
    func seconds(to point: SIMD2<Float>) -> Float? {
        guard medium == .land, spots.isEmpty, let route = planner.route(from: spot, to: point, avoiding: []) else { return nil }
        return Geo.length(from: spot, route) / max(speed * temper.pace * tempo * zip, 0.01)
    }

    /// 走得到的地方里离 point 最近的一处。最近的也比 far 远（隔着河、在水里），或者它不在地上走，就是 nil。
    /// half 是那样东西从中心往左右、前后各占多大：大东西走到它边上就算到了，不拿它的中心量。
    /// eye 是镜头在哪：给了就尽量站在朝着镜头的这一面，别走到树后面看不见。
    func footing(near point: SIMD2<Float>, half: SIMD2<Float> = .zero, eye: SIMD2<Float>? = nil, within far: Float) -> SIMD2<Float>? {
        guard medium == .land, spots.isEmpty, let grid = planner.grid else { return nil }
        var best: (at: SIMD2<Float>, score: Float)?
        for i in planner.cells {
            let q = grid.center(i), gap = simd_max(simd_abs(q - point) - half, .zero)
            guard simd_length(gap) <= far else { continue }
            let isBehind = eye.map { simd_dot(q - point, $0 - point) < 0 } ?? false
            let score = Geo.distance(q, point) + (isBehind ? 10 : 0)
            if score < best?.score ?? .infinity { best = (q, score) }
        }
        return best?.at
    }

    /// 东西可以掉在哪，最合适的在前：附近走得到、看得见（在画面里偏左或偏右）、旁边没别的动物的几块空地。right 是画面的右边。
    func landings(right: SIMD3<Float>) -> [SIMD3<Float>] {
        let here = spot, y = entity.position.y
        var open: [(at: SIMD2<Float>, score: Float)] = []
        // 周围都不合适时：走得到的地方里，离它 1.2 米左右的那格，总不会掉进水里
        var spare: (at: SIMD2<Float>, miss: Float)?
        if let grid = planner.grid {
            for i in planner.cells {
                let q = grid.center(i), d = Geo.distance(q, here)
                if abs(d - 1.2) < spare?.miss ?? .infinity { spare = (q, abs(d - 1.2)) }
                if d < 1.15 || d > 2.2 || near.contains(where: { Geo.distance($0.at, q) < $0.reach + 0.45 }) { continue }
                // 吃的时候站的地方也得走得到，不然跑到半路就停了
                if let seat = seat(at: SIMD3(q.x, y, q.y)), grid.clearance(seat) <= 0 { continue }
                open.append((q, abs((q.x - here.x) * right.x + (q.y - here.y) * right.z) / d - abs(d - 1.5)))
            }
        }
        // 挨得太近的只留一个，换一处才真的换了地方
        var picked: [SIMD2<Float>] = []
        for one in open.sorted(by: { $0.score > $1.score }) where picked.allSatisfy({ Geo.distance($0, one.at) > 0.6 }) {
            picked.append(one.at)
        }
        if picked.isEmpty { picked = [spare?.at ?? here + SIMD2(right.x, right.z) * 1.2] }
        return picked.map { SIMD3($0.x, y, $0.y) }
    }

    /// 吃 point 上的东西时站在哪：从自己这边过去，不绕到东西后面。已经够得着就不动。
    private func seat(at point: SIMD3<Float>) -> SIMD2<Float>? {
        let to = SIMD2<Float>(point.x, point.z), here = spot, far = max(Geo.distance(here, to), 0.01), room = reach + 0.24
        return far > room ? to + (here - to) * (room / far) : nil
    }
    /// 吃的时候它的正中间在哪，镜头要看得见。
    func centerEating(at point: SIMD3<Float>) -> SIMD3<Float> {
        seat(at: point).map { SIMD3($0.x, center.y, $0.y) } ?? center
    }

    /// 快步跑到 point 跟前，停在吃得着的地方。
    func fetch(at point: SIMD3<Float>) {
        halt()
        guard var goal = seat(at: point) else { return }
        let to = SIMD2<Float>(point.x, point.z)
        if let grid = planner.grid, let i = planner.cells.min(by: { Geo.distance(grid.center($0), goal) < Geo.distance(grid.center($1), goal) }),
           Geo.distance(grid.center(i), goal) < 0.4 { goal = grid.center(i) }
        guide = (to, 1.6)
        squeeze = 8      // 急着去吃，别的动物不挡它
        follow(planner.route(from: spot, to: goal, avoiding: []) ?? [goal], y: entity.position.y)
    }

    /// 慢慢转过去对着 point，对准了返回 true。
    func look(at point: SIMD3<Float>, dt: Float) -> Bool {
        let heading = Geo.heading(from: spot, to: SIMD2(point.x, point.z))
        turn(toward: heading, dt: dt, rate: 6)
        return abs(Geo.difference(yaw, heading)) < 0.1
    }

    // MARK: 找伙伴

    /// 走到一个闲着的伙伴跟前。只在同一张地图上找：陆地找陆地，水里找水里。
    private func meet(among others: [Crowd]) -> Bool {
        guard isFree, !isGentle, let grid = planner.grid, spots.isEmpty, Float.random(in: 0...1) < 0.5 else { return false }
        let here = spot
        let friends = mates
            .filter { $0.isFree && $0.medium == medium && $0.planner.grid != nil && $0.spots.isEmpty && Geo.distance($0.spot, here) < Self.meetFar }
            .sorted { Geo.distance($0.spot, here) < Geo.distance($1.spot, here) }
        for pal in friends.prefix(2) {
            let d = reach + pal.reach + Presence.gap + Self.meetRoom, toMe = Geo.heading(from: pal.spot, to: here)
            var left = 3
            for k in 0..<12 where left > 0 {
                // 从靠自己这边开始，左右轮流往后找一个站得下的地方
                let side: Float = k % 2 == 1 ? 1 : -1
                let a = toMe + side * Float((k + 1) / 2) * .pi / 6
                let q = pal.spot + SIMD2<Float>(cos(a), -sin(a)) * d
                guard let i = grid.index(q), places.contains(i), Geo.distance(here, q) >= planner.stride,
                      !others.contains(where: { Geo.distance($0.at, q) < $0.radius + body }) else { continue }
                left -= 1
                guard let route = planner.route(from: here, to: q, avoiding: others),
                      Geo.length(from: here, route) <= swift * Self.meetWait * 0.8 else { continue }
                date = Meeting(pal: pal, isGoing: true, left: Self.meetWait)
                pal.wait(for: self)
                follow(route, y: entity.position.y)
                return true
            }
        }
        return false
    }

    /// 有伙伴要过来：正在闲逛的话就停下来等。
    private func wait(for pal: Actor) {
        if !path.isEmpty {
            path = []
            idleLeft = 0
        }
        settle = nil
        rest = Self.meetWait
        date = Meeting(pal: pal, isGoing: false, left: Self.meetWait)
    }

    /// 不碰面了，两边都放下。
    private func part() {
        guard let old = date else { return }
        date = nil
        social = .random(in: Self.meetEvery)
        guard let pal = old.pal, pal.date?.pal === self, pal.hail != .pal else { return }
        pal.date = nil
        pal.rest = min(pal.rest, 1)
    }

    /// 走到伙伴跟前了：两只转过来面对面，都开心一下。走到别处去了就算了。
    private func greetPal() -> Bool {
        guard let pal = date?.pal, pal.date?.pal === self,
              Geo.distance(spot, pal.spot) <= reach + pal.reach + Presence.gap + Self.meetRoom + 0.1 else {
            part()
            return false
        }
        face(pal.spot, for: .pal, show: "happy")
        pal.face(spot, for: .pal, show: "happy")
        return true
    }

    /// 等着伙伴走过来，近了就转过去看它。
    private func expect(dt: Float) {
        date?.left -= dt
        guard let now = date, now.left > 0, let pal = now.pal, pal.date?.pal === self else {
            part()
            rest = 1
            return
        }
        idle(dt: dt)
        let heading = Geo.heading(from: spot, to: pal.spot)
        if Geo.distance(spot, pal.spot) < Self.meetLook, abs(Geo.difference(yaw, heading)) > 0.5 { settle = heading }
    }

    // MARK: 走动

    /// 去某个地方（挑战里跟着回到门边）。走不到就去离它最近的、走得到的地方。
    func walk(to point: SIMD3<Float>) {
        guard awake, script?.yield() ?? true else { return }
        part()
        hail = nil
        settle = nil
        stepping = 0
        let y = entity.position.y
        if medium == .air {
            path = [SIMD3(point.x, max(y, cruise), point.z)]
            hover = 2
            return
        }
        var goal = SIMD2<Float>(point.x, point.z)
        if let grid = planner.grid {
            guard let i = grid.nearestOpen(goal, radius: body, where: { places.contains($0) }) else { return }
            if grid.index(goal) != i { goal = grid.center(i) }
        }
        if let route = planner.route(from: spot, to: goal, avoiding: []) { follow(route, y: y) }
    }

    private func follow(_ route: [SIMD2<Float>], y: Float) {
        path = route.map { SIMD3<Float>($0.x, y, $0.y) }
    }

    private func flyHome() {
        hover = 0
        path = [home]
        playMove()
    }

    /// 歇够了，决定接下来去哪。
    private func setOut(among others: [Crowd]) {
        if !awake, isGentle {
            rest = Float.random(in: temper.rest) * patience
            return
        }
        trips += 1
        if medium == .air {
            // 起飞，绕几个点，再落回枝头
            let c = planner.center
            // 至少飞够一轮动作：点挑近了就多绕一个
            let points = Int.random(in: temper.points), nest = SIMD2<Float>(home.x, home.z)
            for k in 0..<6 {
                let route = path.map { SIMD2<Float>($0.x, $0.z) } + [nest]
                if k >= points, Geo.length(from: spot, route) >= planner.stride { break }
                let a = Float.random(in: 0..<(2 * .pi)), r = Float.random(in: 0.3...1).squareRoot() * planner.radius
                path.append(SIMD3<Float>(c.x + cos(a) * r, cruise + Float.random(in: 0.1...0.45), c.y + sin(a) * r))
            }
            path.append(home)
            return
        }
        // 青蛙：挑另一片荷叶跳过去
        let free = spots.filter { s in
            let at = SIMD2<Float>(s.x, s.z)
            return Geo.distance(spot, at) > 0.05 && !others.contains { Geo.distance($0.at, at) < $0.radius + body }
        }
        if let next = free.randomElement() {
            leap = Leap(from: entity.position, to: next)
            return
        }
        let y = entity.position.y
        let door = SIMD2<Float>(home.x, home.z)
        // 逛三次回一次家
        if trips >= 4, Geo.distance(spot, door) > planner.stride, let route = planner.route(from: spot, to: door, avoiding: others) {
            trips = 0
            follow(route, y: y)
            return
        }
        if meet(among: others) { return }
        if let route = wander(among: others) {
            follow(route, y: y)
        } else if planner.canTravel {
            rest = .random(in: 1...2.5)      // 都被挡住了，过会儿再说
            trapped += rest
            breakOut(among: others)
        } else {
            // 走不开：原地做完整的一轮动作，顺便换个方向
            stepping = element.moveCycle
            settle = usualYaw + Float.random(in: -0.6...0.6)
        }
    }

    /// 挑个地方逛：远近看心情，没涂色的不走远。
    private func wander(among others: [Crowd]) -> [SIMD2<Float>]? {
        guard let grid = planner.grid, planner.cells.count > 1 else {
            var rng = SystemRandomNumberGenerator()
            return planner.trip(from: spot, avoiding: others, using: &rng)
        }
        let here = spot, door = SIMD2<Float>(home.x, home.z), mood = temper
        let wish = max(planner.stride, min(Float.random(in: mood.trip), swift * mood.longest))
        var options: [(at: SIMD2<Float>, score: Float)] = []
        for _ in 0..<40 {
            guard let i = planner.cells.randomElement() else { break }
            let q = grid.center(i), d = Geo.distance(here, q)
            if d < planner.stride || others.contains(where: { Geo.distance($0.at, q) < $0.radius + body }) { continue }
            // 离家太远的每米扣 2 分
            options.append((q, abs(d - wish) + max(0, Geo.distance(door, q) - mood.range) * 2))
        }
        options.sort { $0.score < $1.score }
        for option in options.prefix(4) {
            if let route = planner.route(from: here, to: option.at, avoiding: others) { return route }
        }
        return nil
    }

    /// 只在几个地方之间跳（青蛙在荷叶上），跑不到别处。
    var staysOnSpots: Bool { !spots.isEmpty }

    private var spots: [SIMD3<Float>] {
        guard let list = element.spots, list.count > 1 else { return [] }
        return list.filter { $0.count == 3 }.map(\.vec3)
    }

    /// 真的被困死了（贴着别的动物，很久一步也走不了）才挤出去。
    private func breakOut(among others: [Crowd]) {
        guard trapped >= 15, others.contains(where: { Geo.distance($0.at, spot) < $0.radius + body + 0.05 }) else { return }
        trapped = 0
        squeeze = 2.5
        rest = 0
    }

    /// 从一片荷叶跳到另一片：先转过去，再跳。
    private func step(_ jump: Leap, dt: Float) {
        var jump = jump
        let heading = Geo.heading(from: SIMD2(jump.from.x, jump.from.z), to: SIMD2(jump.to.x, jump.to.z))
        if jump.time == 0, abs(Geo.difference(yaw, heading)) > 0.05 {
            idle(dt: dt)
            turn(toward: heading, dt: dt, rate: turnRate)
            return
        }
        playMove()
        jump.time += dt * vigor / max(element.moveCycle, 0.1)
        entity.position = jump.time < 1 ? jump.position : jump.to
        leap = jump.time < 1 ? jump : nil
        if leap == nil { arrive() }
    }

    private func arrive() {
        trapped = 0
        if let eye = happyAtHome {
            happyAtHome = nil
            rest = .random(in: temper.rest)
            cheer(lookingAt: eye)
            return
        }
        blocked = 0
        yields = 0
        if script != nil { return }      // 接下来做什么由故事定
        if let guide, medium != .air {
            point(at: guide.spot)
            return
        }
        guide = nil
        if date?.isGoing == true, greetPal() { return }
        if squeeze > 0 {      // 还挤着就马上再走
            rest = 0.1
            idleLeft = 0
        } else {
            pause()
            if nap > 0 { return }
            if !isGentle, !isHushed, Float.random(in: 0...1) < temper.hop {
                beHappy()
                return
            }
        }
        // 回到家时转回平时的朝向，别的时候想看哪看哪
        if Geo.distance(spot, SIMD2(home.x, home.z)) < 0.1, spots.isEmpty {
            settle = usualYaw
        } else if Float.random(in: 0...1) < 0.4 {
            settle = yaw + Float.random(in: -1...1)
        }
    }

    /// 跳着走的动作里，腾空的那一段（占整轮的 20%–74%）才前进，蹲下和落地时脚不滑。
    private var hopFactor: Float {
        guard element.behavior == "hop" else { return 1 }
        let cycle = max(element.moveCycle, 0.1)
        let t = moveClock.truncatingRemainder(dividingBy: cycle) / cycle
        return t > 0.2 && t < 0.74 ? 1 / 0.54 : 0
    }

    private func turn(toward heading: Float, dt: Float, rate: Float) {
        yaw = Geo.turn(yaw, toward: heading, limit: rate * dt)
        entity.orientation = pose
    }

    private var pose: simd_quatf { tilt == 0 ? upright : upright * simd_quatf(angle: tilt, axis: [0, 0, 1]) }

    /// 每秒最多转多少（弧度）。
    private var turnRate: Float {
        switch medium {
        case .air: return 3.5 * vigor
        case .water: return (element.behavior == "float" ? 1.4 : 2.4) * vigor
        case .land: return 3 * vigor
        }
    }

    private func advance(dt: Float, among others: [Crowd]) {
        guard let goal = path.first else { return }
        let here = spot, there = SIMD2<Float>(goal.x, goal.z)
        let d = Geo.distance(here, there)
        let air = medium == .air, last = path.count == 1, y = entity.position.y
        var climb: Float = 0, wanted = goal.y
        if air {
            // 最后一段是回家降落，其余都在巡航高度
            if last, simd_distance(goal, home) < 0.01 { wanted = Flight.height(landing: goal.y, cruise: cruise, distance: d) }
            wanted = max(wanted, presence.clearing(near, near: isGuiding ? 0.2 : 0.9))      // 被请来时大家都在旁边，快碰到了才从头顶过
            climb = Flight.climb(from: y, to: wanted, speed: swift, dt: dt * (isGuiding ? 1.7 : 1))
        }
        // 一直走到正好落在点上，不跳过去；会飞的还要等高度也到了
        if last ? d < 1e-4 && (!air || abs(goal.y - y) < 1e-4) : d <= 0.03 {
            path.removeFirst()
            if path.isEmpty, hover <= 0 { arrive() }
            return
        }
        if d < 1e-4 {      // 已经在落脚点正上方，只差高度
            playMove()
            entity.position.y += climb
            return
        }
        // 最后一两厘米方向算不准，不再转身，直接走完
        let close = last && d < 0.015
        let heading = close ? yaw : Geo.heading(from: here, to: there)
        turn(toward: heading, dt: dt, rate: turnRate)
        var pace = close ? 1 : Geo.pace(off: Geo.difference(yaw, heading))
        // 在空中转弯时也往前飘，不定在半空
        if air { pace = max(pace, 0.3) * Flight.pace(below: wanted - y) }
        var start: Float = 1
        if strides {
            // 到站前 0.3 秒放慢；起步 0.25 秒内加到全速，和动作过渡同步
            if last { pace *= max(0.3, min(1, d / (swift * 0.3))) }
            if !strode { started = 0 }
            start = min(1, (started + dt) / 0.25)
        }
        let step = min(d, swift * dt * pace * start * hopFactor)
        let next = here + (there - here) * (step / d)
        // 前面的动物还没飞过头顶：先升高，不往前
        if air, presence.bumps(into: near, at: next, climb: climb) {
            playMove()
            entity.position.y += climb
            return
        }
        // 前面有别的动物：停下等一等，等不到就绕开，绕不开就换个地方
        // 挤过去要挤到完全错开为止，不停在别人身上
        if squeeze > 0 {
            let touching = presence.crowd(near, body: body).contains { Geo.distance($0.at, here) < $0.radius + body }
            squeeze = max(squeeze - dt, touching ? dt : 0)
        }
        let bump = medium != .air && squeeze <= 0 && others.contains { c in
            let after = Geo.distance(c.at, next)
            return after < c.radius + body && after < Geo.distance(c.at, here)
        }
        if bump {
            blocked += dt
            trapped += dt
            if blocked > 0.25 { idle(dt: dt) }
            if blocked > 0.5, let end = path.last {
                blocked = 0
                yields += 1
                if yields > 2 { part() }
                let around = yields <= 2 ? planner.route(from: here, to: SIMD2(end.x, end.z), avoiding: others) : nil
                if let route = around ?? wander(among: others) {
                    follow(route, y: end.y)
                } else {
                    path = []
                    rest = .random(in: 0.5...2)
                    breakOut(among: others)
                }
            }
            return
        }
        if moveClock > 1 { trapped = 0 }
        blocked = 0
        playMove()
        started += dt
        striding = true
        moveClock += dt * vigor
        // 原地转身时脚也要倒腾，不低于 0.6 倍
        keepStep(pace < 0.05 ? 0.6 : pace)
        entity.position += SIMD3<Float>(next.x - here.x, climb, next.y - here.y)
    }

    /// others 是别的动物现在的样子。
    func update(dt: Float, among others: [Presence]) {
        near = others
        striding = false
        land()
        age += dt
        quiet += dt
        social -= dt
        twitch -= dt
        // 正在挤出去时谁也不让
        let crowd = squeeze > 0 ? [] : presence.crowd(others, body: body)
        if script?.run(dt: dt, among: crowd) != true { live(dt: dt, among: crowd) }
        strode = striding
        bound(dt: dt)
        float(dt: dt)
    }

    /// 跑一步蹿一下的时间（秒）、蹿多高（占身高几成）、身子前后倒多少（弧度）。
    static let bound: (seconds: Float, high: Float, tilt: Float) = (0.36, 0.22, 0.2)

    /// 跑：一蹿一蹿的，上去时抬头，下来时低头。只动这一帧看到的高度，找路、站哪都按地面算。
    private func bound(dt: Float) {
        guard isRunning, striding else {
            if bounding > 0 { lean(toward: 0, limit: .infinity) }
            bounding = 0
            return
        }
        bounding += dt
        let way = bounding / Self.bound.seconds, share = way - way.rounded(.down)
        lean(toward: Self.bound.tilt * sin(share * 2 * .pi), limit: .infinity)
        let by = 4 * Self.bound.high * height * share * (1 - share)
        entity.position.y += by
        lift = (by, entity.position.y)
    }

    /// 水面多高。
    static let water: Float = -0.02

    /// 要浮起来多少，身子才有八成在水面上。只有在水面下游的（小鱼）要浮，鸭子、天鹅本来就在上面。
    var rise: Float { element.behavior == "swim" ? max(0, Self.water + height * 0.3 - (home.y + middle)) : 0 }

    /// 聊天时小鱼浮上来，不然只看得见一点鳍。演完自己沉回去。
    func surface() { isSurfacing = rise > 0 }

    /// 还要往上浮多少，镜头先对准浮上来的地方。
    var rising: Float { isSurfacing ? rise - floated : 0 }

    /// 慢慢浮、慢慢沉。和 bound 一样只动这一帧看到的高度，找路、站哪还按原来的算。
    private func float(dt: Float) {
        let goal = isSurfacing ? rise : 0
        guard floated != goal || floated > 0 else { return }
        floated += min(max(goal - floated, -dt * 0.3), dt * 0.3)
        entity.position.y += floated
        lift = ((lift?.by ?? 0) + floated, entity.position.y)
    }

    /// 先放回地面再算这一帧。这中间别处挪过它的高度，就听那边的。
    private func land() {
        guard let lift else { return }
        self.lift = nil
        if entity.position.y == lift.at { entity.position.y -= lift.by }
    }

    private func live(dt: Float, among others: [Crowd]) {
        if happyLeft > 0 {
            happyLeft -= dt
            if happyLeft <= 0 { resume() }
            return
        }
        guard !inCeremony else { return }
        if opening { awaitTurn() }
        if let heading = greeting {
            if medium == .air, !path.isEmpty || hover > 0 { playMove() } else { idle(dt: dt) }
            turn(toward: heading, dt: dt, rate: 7)
            if abs(Geo.difference(yaw, heading)) < 0.1 { beHappy() }
            return
        }
        if salute > 0 {
            salute -= dt
            playMove()
            turn(toward: saluteYaw, dt: dt, rate: 7)
            if salute <= 0 { flyHome() }
            return
        }
        if let leap {
            step(leap, dt: dt)
            return
        }
        if !path.isEmpty {
            if date != nil {
                date?.left -= dt
                if let now = date, now.left <= 0 { part() }
            }
            // 涂好的走着走着高兴得跳一下
            if awake, medium != .air, date == nil, guide == nil, squeeze <= 0 {
                joy -= dt
                if joy <= 0 {
                    joy = .random(in: Self.joyEvery)
                    if !isGentle, !isHushed {
                        beHappy()
                        return
                    }
                }
            }
            advance(dt: dt, among: others)
            return
        }
        if hover > 0 {
            hover -= dt
            playMove()
            if let guide { turn(toward: Geo.heading(from: spot, to: guide.spot), dt: dt, rate: 7) }
            if hover <= 0 {
                guide = nil
                if medium == .air { flyHome() } else { hover = 0 }
            }
            return
        }
        if stepping > 0 {
            stepping -= dt
            playMove()
            keepStep(1)
            if let settle { turn(toward: settle, dt: dt, rate: 1.2) }
            if stepping <= 0 {
                settle = nil
                pause()
            }
            return
        }
        if let heading = settle {
            // 转身时脚也在动，不是原地打滑
            if medium == .air {
                idle(dt: dt)
            } else {
                playMove()
                keepStep(0.6)
            }
            turn(toward: heading, dt: dt, rate: turnRate * 0.7)
            if abs(Geo.difference(yaw, heading)) < 0.02 {
                settle = nil
                if hail != nil { showOff() }
            }
            return
        }
        if nap > 0 {
            nap -= dt
            if nap <= 0 {
                nap = 0
                rest = .random(in: 0.8...2)
                idleLeft = 0
                idle(dt: 0)
            }
            return
        }
        if date != nil {
            expect(dt: dt)
            return
        }
        if beckon() { return }
        idle(dt: dt)
        rest -= dt
        // 小动作播完再出发
        if rest <= 0, !isInvited, !isHushed, playing == nil || playing == "idle" { setOut(among: others) }
    }
}

// MARK: 小故事（Role.swift、Stories.swift）

/// 演小故事时借出身体：怎么站、怎么走、怎么睡。演什么、什么时候演不归这里管。
extension Actor {
    /// 手上没有要紧事，可以来演。flying：会飞的正飞着、正停在半空也行。
    func canPlay(flying: Bool = false) -> Bool { script == nil && !isAnswering && isReady(flying: flying) }

    /// 放得下手上的事，马上能来：正招手、正和伙伴打招呼、正带路、正挤过去的都放得下（enterStage 会放下）。
    /// 只有正在活过来、正跳在半空的不行；会飞的要停着，flying 时飞着也行。
    func canDrop(flying: Bool) -> Bool {
        awake && !inCeremony && leap == nil && (medium != .air || flying || isPerched)
    }

    /// 身体腾得出来；不管是不是正在演小故事、正在回应她。
    private func isReady(flying: Bool) -> Bool {
        guard awake, !inCeremony, !opening else { return false }
        guard leap == nil, hail == nil, guide == nil, happyAtHome == nil else { return false }
        return squeeze <= 0 && (medium == .air && flying || hover <= 0 && (medium != .air || isPerched))
    }

    /// 正在回应孩子，或者正在开心。
    var isAnswering: Bool { happyLeft > 0 || isCalled }
    /// 孩子刚点了它，正转过去。
    var isCalled: Bool { greeting != nil || salute > 0 }
    /// 站直时朝哪。正在扎猛子也不歪，镜头对准它时用。
    var upright: simd_quatf { simd_quatf(angle: yaw, axis: [0, 1, 0]) }

    func enterStage(_ role: Role) {
        // 还在演别的：先正式退出那边，不然那个故事会一直等它，永远散不了场
        if let old = script, old !== role { old.leave() }
        stop()
        // 正招手、正带路的也放下，不然演完了还接着做那半件
        hail = nil
        guide = nil
        happyAtHome = nil
        opening = false
        hover = 0
        blocked = 0
        yields = 0
        trapped = 0
        nap = 0
        rest = 3
        script = role
    }

    func leaveStage() {
        script = nil
        isSurfacing = false
        lean(toward: 0, limit: .infinity)
        settle = nil
        if playing == "sleep" { playing = nil }
        idleLeft = 0
        rest = .random(in: 0.6...3)
        social = .random(in: Self.meetEvery)
        if medium == .air, !isPerched, salute <= 0 { flyHome() }
    }

    /// 放下手里的事，站住。
    func stop() {
        part()
        path = []
        settle = nil
        stepping = 0
    }

    func stand(dt: Float) {
        rest = 3
        idle(dt: dt)
    }

    func hopForJoy() { beHappy() }

    /// 大家安静：打盹的醒过来，在地上走的站住；正在演的、正飞着的不动它。
    func hush(_ on: Bool) {
        isHushed = on
        guard on, script == nil else { return }
        if nap > 0 {
            nap = 0
            playing = nil
            idleLeft = 0
            idle(dt: 0)
        }
        if medium != .air || isPerched { halt() }
    }

    func doze() { play("sleep", blend: 0.6) }

    /// 在水里划着。
    func paddle() { playMove() }

    /// 身子前后倒：正数抬头，负数低头。limit 是这一帧最多倒多少弧度。
    func lean(toward angle: Float, limit: Float) {
        guard tilt != angle else { return }
        tilt += min(max(angle - tilt, -limit), limit)
        entity.orientation = pose
    }

    /// 慢慢转过去看着一个地方，对准了返回 true。
    func faceSlowly(_ point: SIMD2<Float>, dt: Float) -> Bool {
        let heading = Geo.distance(spot, point) > 0.01 ? Geo.heading(from: spot, to: point) : yaw
        if strides {
            playMove()
            keepStep(0.6)
        } else {
            idle(dt: dt)
        }
        turn(toward: heading, dt: dt, rate: turnRate * 0.7)
        guard abs(Geo.difference(yaw, heading)) <= 0.04 else { return false }
        idleLeft = 0
        return true
    }

    /// 起跳前对准，对准了返回 true。
    func aim(at point: SIMD2<Float>, dt: Float) -> Bool {
        let heading = Geo.heading(from: spot, to: point)
        playMove()
        guard abs(Geo.difference(yaw, heading)) > 0.05 else { return true }
        turn(toward: heading, dt: dt, rate: turnRate)
        return false
    }

    /// 落在 point 不会碰到谁。
    func canLand(at point: SIMD2<Float>) -> Bool {
        !presence.crowd(near, body: body).contains { Geo.distance($0.at, point) < $0.radius + body }
    }

    /// 请停在落点上、没在演的让开。
    func clearLanding(at point: SIMD2<Float>) {
        for one in near {
            guard let other = one.actor, other.script == nil, other.medium == medium else { continue }
            let room: Float = reach + other.reach + Presence.gap
            guard Geo.distance(other.spot, point) < room else { continue }
            other.stepAside(swimming: true) { Geo.distance($0, point) > room + 0.05 }
        }
    }

    /// 正跳在半空时，落点那里先当成有它在，别的动物就不会游进来。
    var landing: Presence? {
        guard let at = script?.landing else { return nil }
        return Presence(id: element.id, at: at, reach: reach, low: home.y, high: home.y + height, isAir: false)
    }

    /// 跳在半空：share 是跳到几成。
    func soar(from: SIMD3<Float>, to point: SIMD2<Float>, share k: Float, high: Float) {
        playMove()
        let there = SIMD3<Float>(point.x, from.y, point.y), far = Geo.distance(SIMD2(from.x, from.z), point)
        var p = from + (there - from) * k
        if k < 1 { p.y += 4 * high * k * (1 - k) }
        entity.position = p
        lean(toward: k < 1 ? atan2(4 * high * (1 - 2 * k), far) * 0.8 : 0, limit: .infinity)
    }

    /// 自己找路走到 point，到了返回 true。
    func travel(to point: SIMD2<Float>, memo: inout Role.Memo, dt: Float) -> Bool {
        // 队友已经在自己的位置站好了：身子不碰着就能过，不然桥头那么窄，后来的过不去
        let isLate = memo.jam > Role.tight
        let others = near.flatMap { one in
            presence.crowd([one], body: body).map { c -> Crowd in
                // 要去的地方本来就在篮子、镜子旁边：别绕到够不着，大个子转一圈会扫到它也没关系
                if one.actor == nil { return Crowd(at: c.at, radius: min(c.radius, max(0, Geo.distance(one.at, point) - body - 0.02))) }
                guard let mate = one.actor?.script, mate.isStill || isLate else { return c }
                return Crowd(at: c.at, radius: (c.radius + body) * Role.still - body)
            }
        }
        // 被挡住时 advance 会随便挑个地方散步，能一直走到岛的另一头：让开一小会儿就回来，重新找路
        let isAstray = path.last.map { Geo.distance(SIMD2($0.x, $0.z), point) > 0.06 } ?? false
        memo.astray = isAstray ? memo.astray + dt : 0
        if memo.astray > Role.stray {
            memo.astray = 0
            memo.nextTry = 0
            path = []
        }
        // 一直没更近：挡在路上的闲客让开，不然它一直站着，这只就永远到不了
        let far = Geo.distance(spot, point)
        if far < memo.nearest - 0.05 {
            memo.nearest = far
            memo.jam = 0
        }
        memo.jam += dt
        if memo.jam > Role.jam {
            memo.call -= dt
            if memo.call <= 0 {
                memo.call = 0.5
                clearWay(to: point)
            }
            if memo.jam > Role.push, squeeze <= 0 {
                memo.jam = Role.jam
                squeeze = 1
            }
        }
        if !path.isEmpty {
            // 绕着走的路紧贴着别人，差一两厘米就过不去：稍微挤一下
            if memo.isRound, trapped > 1.5 {
                trapped = 0
                squeeze = 1
            }
            advance(dt: dt, among: others)
            return false
        }
        if Geo.distance(spot, point) < 0.06 { return true }
        idle(dt: dt)
        guard memo.time >= memo.nextTry else { return false }
        memo.nextTry = memo.time + 0.6
        memo.trips += 1
        // 几次都被别的动物堵着：先朝那边走，碰上了 advance 会让路、换路，大家就散开了
        let round = planner.route(from: spot, to: point, avoiding: others)
        memo.isRound = round != nil
        if let route = round ?? (memo.trips > 3 ? planner.route(from: spot, to: point, avoiding: []) : nil) {
            follow(route, y: entity.position.y)
        }
        return false
    }

    /// 沿着写好的路走，走完返回 true。ahead 是排在前面的那只，离它太近就等一等。
    func tread(_ way: [SIMD3<Float>], behind ahead: Actor?, memo: inout Role.Memo, dt: Float, among others: [Crowd]) -> Bool {
        guard memo.index < way.count else { return true }
        let goal = way[memo.index], isLast = memo.index == way.count - 1
        let here = spot, there = SIMD2<Float>(goal.x, goal.z), d = Geo.distance(here, there)
        if d < (isLast ? 0.004 : 0.02) {
            if isLast { entity.position = goal }
            memo.index += 1
            return isLast
        }
        // 前面的还没走开，或者路上有别的动物：等一等
        let next = here + (there - here) * (0.05 / d)
        let isBlocked = others.contains { c in
            let after = Geo.distance(c.at, next)
            // 队友停好了、或者正站着让我：身子不碰着就能过。按转一圈那么大的圆躲，桥头太窄，会互相等
            let mate = near.first { $0.at == c.at }?.actor?.script
            let isCalm = mate.map { $0.isParked || $0.memo.isHalted } ?? false
            return after < (c.radius + body) * (isCalm ? Role.slim : 1) && after < Geo.distance(c.at, here)
        }
        var isQueuing = false
        if let ahead {
            let far = Geo.distance(here, ahead.spot), room = reach + ahead.reach + Role.gap + (memo.isHalted ? 0.12 : 0)
            isQueuing = far < room && Geo.distance(next, ahead.spot) < far
        }
        if isQueuing || isBlocked && memo.held < 25 {
            memo.isHalted = true
            if !isQueuing {
                memo.held += dt
                if memo.held > 1 { shooIdlers() }
            }
            rest = 0
            idle(dt: dt)
            return false
        }
        memo.isHalted = false
        if !isBlocked { memo.held = 0 }
        let heading = d < 0.02 ? yaw : Geo.heading(from: here, to: there)
        turn(toward: heading, dt: dt, rate: turnRate)
        playMove()
        if !strode { started = 0 }
        started += dt
        striding = true
        moveClock += dt * vigor
        var share = Geo.pace(off: Geo.difference(yaw, heading)) * min(1, started / 0.25)
        if isLast { share *= max(0.3, min(1, d / (swift * 0.3))) }
        keepStep(share < 0.05 ? 0.6 : share)
        let k = min(d, swift * dt * share) / d
        entity.position += (goal - entity.position) * k
        return false
    }

    /// 请站在路上、没在演的走到路外面去。
    private func clearWay(to point: SIMD2<Float>) {
        let way: [SIMD2<Float>] = [spot] + (planner.route(from: spot, to: point, avoiding: []) ?? [point])
        for one in near {
            guard let other = one.actor, other.script == nil, other.medium == medium else { continue }
            let room: Float = reach + other.reach + 0.05
            let isClear: (SIMD2<Float>) -> Bool = { q in
                (1..<way.count).allSatisfy { Geo.distance(q, from: way[$0 - 1], to: way[$0]) > room }
            }
            if !isClear(other.spot) { other.stepAside(where: isClear) }
        }
    }

    /// 请挡路的闲客挪一挪。
    private func shooIdlers() {
        for other in near {
            guard let actor = other.actor, actor.script == nil, Geo.distance(other.at, spot) < other.reach + reach + 0.2 else { continue }
            actor.rest = 0
        }
    }

    /// 飞到 point 停下，到了返回 true。远的时候飞高一点，近了落下来。
    func drift(to point: SIMD3<Float>, dt: Float) -> Bool {
        playMove()
        let to = SIMD2<Float>(point.x, point.z), over = Geo.distance(spot, to), wanted = point.y + min(0.5, over * 0.45)
        let up = swift * 0.8 * dt
        var p = entity.position
        p.y += min(max(wanted - p.y, -up), up)
        if over > 0.02 {
            turn(toward: Geo.heading(from: spot, to: to), dt: dt, rate: turnRate)
            let k = min(over, swift * dt * min(1, 0.25 + over)) / over
            p.x += (to.x - p.x) * k
            p.z += (to.y - p.z) * k
        }
        entity.position = p
        return simd_distance(p, point) < 0.03
    }

    /// 坐在她画的东西上（Draw/）：座位在哪就在哪，跟着它转、跟着它一颠一颠地歪。
    func sit(on point: SIMD3<Float>, heading: Float, lean: Float, dt: Float) {
        stand(dt: dt)
        tilt = lean
        turn(toward: heading, dt: dt, rate: 9)
        entity.position = point
    }

    /// 停在一个会动的东西上。
    func ride(_ point: SIMD3<Float>, dt: Float) {
        rest = 0
        idle(dt: dt)
        entity.position += (point - entity.position) * min(1, dt * 8)
    }
}

extension WorldPack.Element {
    /// 一段动作有多长（秒，按原速）。没有这段动作时是 0。
    func seconds(of clip: String) -> Float {
        guard let range = anims?[clip], range.count == 2 else { return 0 }
        return Float(range[1] - range[0] + 1) / 24
    }

    /// 走完一整轮 move 要多久（秒，按实际播放的倍速）。
    var moveCycle: Float { seconds(of: "move") / max(moveRate ?? 1, 0.1) }
}

extension Entity {
    /// 带动画的那个子实体（USDZ 里骨骼动画常挂在下一层）。
    func findAnimated() -> Entity? {
        if !availableAnimations.isEmpty { return self }
        for child in children { if let found = child.findAnimated() { return found } }
        return nil
    }
}
