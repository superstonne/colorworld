import RealityKit
import UIKit

/// 一个会动的角色：Blender 做好的骨骼动画 + 自己在世界里过日子。
/// 走的、游的在能走的地图上找路，逛几次回一次家；会飞的起飞、绕一圈、落回枝头；没涂色的在睡觉。
@MainActor
final class Actor {
    /// 在哪一层活动：同一层的才需要互相让路。
    enum Medium { case land, water, air }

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
    /// 转一圈身体扫到的最远处，互相避让用。
    let reach: Float

    private let model: Entity
    private let home: SIMD3<Float>
    private let speed: Float
    /// 会飞的在空中飞多高：活动区中心的高度，不低于落脚点。
    private let cruise: Float
    private let planner: TripPlanner
    private let places: Set<Int>
    private var clips: [String: AnimationResource] = [:]
    private var playing: String?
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
    /// 唤醒仪式中，位置由仪式控制。
    var inCeremony = false
    /// 睡着时隔几秒轻轻动一下，等孩子发现。
    private var twitch: Float = .random(in: 2...6)
    private var fidgetRest: Transform?

    init(element: WorldPack.Element, entity: Entity, model: Entity, nav: NavMap?) {
        self.element = element
        self.entity = entity
        self.model = model
        let home = element.home?.vec3 ?? .zero
        self.home = home
        yaw = (element.heading ?? 0) * .pi / 180
        let medium: Medium
        switch element.behavior {
        case "fly": medium = .air
        case "swim", "float": medium = .water
        default: medium = .land
        }
        self.medium = medium
        let speed = element.speed ?? Self.usualSpeed(element.behavior)
        self.speed = speed

        let bounds = Self.bodyBounds(of: model, in: entity)
        let extents = bounds.isEmpty ? SIMD3<Float>(repeating: 0.5) : bounds.extents
        middle = bounds.isEmpty ? 0.25 : bounds.center.y
        size = max(extents.x, extents.y, extents.z)
        wide = max(extents.x, extents.z)
        height = extents.y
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

    /// 内容包没写速度时用的（米/秒）。
    static func usualSpeed(_ behavior: String?) -> Float {
        switch behavior {
        case "fly": return 0.9
        case "swim": return 0.6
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
    private var isPerched: Bool { simd_distance(entity.position, home) < 0.03 }
    /// 给别的动物看的样子。
    var presence: Presence {
        let y = entity.position.y
        return Presence(id: element.id, at: spot, reach: reach, low: y, high: y + height, isAir: medium == .air)
    }
    private var usualYaw: Float { (element.heading ?? 0) * .pi / 180 }

    // MARK: 动作

    private func play(_ name: String, speed: Float = 1, blend: TimeInterval = 0.25) {
        guard playing != name, let clip = clips[name] else { return }
        playing = name
        if name == "move" { moveClock = 0 }
        let target = model.findAnimated() ?? model
        let controller = target.playAnimation(clip, transitionDuration: blend, startsPaused: false)
        controller.speed = speed
        mover = name == "move" ? controller : nil
    }

    private func playMove() { play("move", speed: element.moveRate ?? 1) }

    /// 走路的动物，脚步快慢跟着身体实际走的速度，脚才不打滑。share：现在是全速的几成。
    private func keepStep(_ share: Float) {
        guard strides, playing == "move" else { return }
        mover?.speed = (element.moveRate ?? 1) * share
    }

    private var strides: Bool { element.behavior == "walk" }

    /// 待机：大多数时候是 idle，隔一阵换成别的小动作。
    private func idle(dt: Float) {
        idleLeft -= dt
        if let playing, playing.hasPrefix("idle"), idleLeft > 0 { return }
        var next = "idle"
        let extras = ["idle2", "idle3"].filter { clips[$0] != nil }
        if playing == "idle", let extra = extras.randomElement(), Float.random(in: 0...1) < 0.5 { next = extra }
        idleLeft = max(element.seconds(of: next), 0.5)
        play(next)
    }

    private func doze() {
        if clips["sleep"] != nil { play("sleep", blend: 0.6) } else { play("idle", speed: 0.5) }
    }

    /// 活过来的会到处走；没涂色的在原地睡觉，等孩子发现。
    func wake(_ isAwake: Bool) {
        standStill()
        awake = isAwake
        playing = nil
        greeting = nil
        settle = nil
        stepping = 0
        hover = 0
        happyLeft = 0
        salute = 0
        happyAtHome = nil
        leap = nil
        trapped = 0
        path = []
        guard isAwake else {
            // 会飞的睡在落脚点上，不悬在半空
            if medium == .air { entity.position = home }
            doze()
            return
        }
        // 会飞的醒来先起飞转一圈
        rest = medium == .air ? 0.3 : .random(in: 0.8...3)
        if medium == .air, simd_distance(entity.position, home) > 0.1 {
            flyHome()
        } else {
            idleLeft = 0
            idle(dt: 0)
        }
    }

    /// 开心一下。给了镜头的位置就先转过去看着孩子。
    func cheer(lookingAt eye: SIMD3<Float>? = nil) {
        guard let eye, awake, !inCeremony else {
            beHappy()
            return
        }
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
        happyLeft = element.seconds(of: "happy")
    }

    /// 开心完接着做原来的事。
    private func resume() {
        playing = nil
        idleLeft = 0
        if !awake, !inCeremony {
            doze()
        } else if !path.isEmpty || hover > 0 {
            playMove()
        } else {
            idle(dt: 0)
        }
    }

    // MARK: 睡着时

    /// 隔几秒原地轻轻一蹦、转一下头，让孩子注意到「这里有个小家伙」。
    private func fidget(dt: Float) {
        twitch -= dt
        guard twitch <= 0, fidgetRest == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        twitch = .random(in: 4...8)
        let rest = entity.transform
        fidgetRest = rest
        var up = rest
        up.translation.y += min(0.05, size * 0.12)
        up.rotation = rest.rotation * simd_quatf(angle: .random(in: -0.12...0.12), axis: [0, 1, 0])
        entity.move(to: up, relativeTo: entity.parent, duration: 0.16, timingFunction: .easeOut)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, self.fidgetRest != nil else { return }
            self.entity.move(to: rest, relativeTo: self.entity.parent, duration: 0.22, timingFunction: .easeIn)
            try? await Task.sleep(nanoseconds: 240_000_000)
            self.standStill()
        }
    }

    /// 蹦到一半也立刻站回原位（唤醒仪式开始前要用，仪式会记住这个位置）。
    func standStill() {
        guard let rest = fidgetRest else { return }
        fidgetRest = nil
        entity.stopAllAnimations(recursive: false)
        entity.transform = rest
    }

    // MARK: 走动

    /// 去某个地方（挑战里跟着回到门边）。走不到就去离它最近的、走得到的地方。
    func walk(to point: SIMD3<Float>) {
        guard awake else { return }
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
        trips += 1
        if medium == .air {
            // 起飞，经过一两个点，再落回枝头
            let c = planner.center
            // 至少飞够一轮动作：点挑近了就多绕一个
            let points = Int.random(in: 1...2), nest = SIMD2<Float>(home.x, home.z)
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
        var rng = SystemRandomNumberGenerator()
        if let route = planner.trip(from: spot, avoiding: others, using: &rng) {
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
        jump.time += dt / max(element.moveCycle, 0.1)
        entity.position = jump.time < 1 ? jump.position : jump.to
        leap = jump.time < 1 ? jump : nil
        if leap == nil { arrive() }
    }

    private func arrive() {
        trapped = 0
        if let eye = happyAtHome {
            happyAtHome = nil
            rest = .random(in: 2...5)
            cheer(lookingAt: eye)
            return
        }
        rest = squeeze > 0 ? 0.1 : .random(in: 2...5)      // 还挤着就马上再走
        idleLeft = 0
        blocked = 0
        yields = 0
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
        entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
    }

    /// 每秒最多转多少（弧度）。
    private var turnRate: Float {
        switch medium {
        case .air: return 3.5
        case .water: return element.behavior == "float" ? 1.4 : 2.4
        case .land: return 3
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
            wanted = max(wanted, presence.clearing(near))
            climb = Flight.climb(from: y, to: wanted, speed: speed, dt: dt)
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
            if last { pace *= max(0.3, min(1, d / (speed * 0.3))) }
            if !strode { started = 0 }
            start = min(1, (started + dt) / 0.25)
        }
        let step = min(d, speed * dt * pace * start * hopFactor)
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
                var rng = SystemRandomNumberGenerator()
                let around = yields <= 2 ? planner.route(from: here, to: SIMD2(end.x, end.z), avoiding: others) : nil
                if let route = around ?? planner.trip(from: here, avoiding: others, using: &rng) {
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
        moveClock += dt
        // 原地转身时脚也要倒腾，不低于 0.6 倍
        keepStep(pace < 0.05 ? 0.6 : pace)
        entity.position += SIMD3<Float>(next.x - here.x, climb, next.y - here.y)
    }

    /// others 是别的动物现在的样子。
    func update(dt: Float, among others: [Presence]) {
        near = others
        striding = false
        // 正在挤出去时谁也不让
        live(dt: dt, among: squeeze > 0 ? [] : presence.crowd(others, body: body))
        strode = striding
    }

    private func live(dt: Float, among others: [Crowd]) {
        if happyLeft > 0 {
            happyLeft -= dt
            if happyLeft <= 0 { resume() }
            return
        }
        guard !inCeremony else { return }
        guard awake else {
            fidget(dt: dt)
            return
        }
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
            advance(dt: dt, among: others)
            return
        }
        if hover > 0 {
            hover -= dt
            playMove()
            if hover <= 0 { if medium == .air { flyHome() } else { hover = 0 } }
            return
        }
        if stepping > 0 {
            stepping -= dt
            playMove()
            keepStep(1)
            if let settle { turn(toward: settle, dt: dt, rate: 1.2) }
            if stepping <= 0 {
                settle = nil
                rest = .random(in: 2...5)
                idleLeft = 0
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
            if abs(Geo.difference(yaw, heading)) < 0.02 { settle = nil }
            return
        }
        idle(dt: dt)
        rest -= dt
        // 小动作播完再出发
        if rest <= 0, playing == nil || playing == "idle" { setOut(among: others) }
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
