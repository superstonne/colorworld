import Foundation
import RealityKit
import simd

/// 一个世界里会动的一切：小动物过日子（Actor）、树摇云飘、点到弹一下、刚涂好活过来、镜头（CameraDriver）。
/// 就是 iPad 上 World3D 每帧做的那一半，规则用的是同样几份；画出来在 Kotlin 那边。
@MainActor
final class Life {
    /// Kotlin 装好模型以后量出来的。
    struct Measured: Decodable {
        /// 每只动物的身体从哪到哪（模型自己的坐标，不算影子）：最小的三个数、最大的三个数。
        let bodies: [String: [Float]]
        /// 画面里能动的布景原来在哪。
        let rests: [String: [Float]]
        let awake: [String]
        let isGentle: Bool
    }

    /// 每样东西每帧交回去几个数：位置 3、旋转 4、大小 1、动作放到第几秒、上一段放到第几秒、换到新的几成。
    static let width = 11

    private struct Prop {
        let element: WorldPack.Element
        let rest: SIMD3<Float>
        var spin: Float = 0
    }

    let names: [String]
    private let pack: WorldPack
    private var actors: [String: Actor] = [:]
    private var models: [String: Entity] = [:]
    private var order: [Actor] = []
    let acting: Acting
    /// 守护者的门；内容包里没写在哪的世界没有。
    let door: Door?
    private var props: [Prop] = []
    private(set) var awake: Set<String>
    var isInCeremony: Bool { ceremony != nil }
    /// 镜头退回去看整座岛。
    func overview() { driver.fly(to: driver.rules.home, duration: 1, slack: 100, around: surroundings) }
    private var time: Float = 0
    private var pops: [String: Float] = [:]
    private var hint: (id: String, start: Float)?
    private var nextHint: Float = 3
    private var ceremony: (id: String, time: Float, cheered: Bool, rest: SIMD3<Float>)?

    private(set) var driver: CameraDriver
    private var fingers = Fingers()
    private var pinchHeight: Float?
    /// 活过来的时候她自己动过镜头，完了就不替她退回去。
    private var steered = false

    init(_ pack: WorldPack, _ seen: Measured) {
        self.pack = pack
        UIAccessibility.isReduceMotionEnabled = seen.isGentle
        awake = Set(seen.awake)
        let home = CameraPose(target: pack.camera.target.vec3, distance: pack.camera.distance,
                              pitch: pack.camera.pitch * .pi / 180, yaw: pack.camera.yaw * .pi / 180)
        driver = CameraDriver(rules: CameraRules(home: home, halfView: 40 * .pi / 360))
        for element in pack.elements {
            if element.kind == .actor {
                guard let box = seen.bodies[element.id], box.count == 6 else { continue }
                let holder = Entity(), model = Entity()
                model.ownBounds = BoundingBox(min: SIMD3(box[0], box[1], box[2]), max: SIMD3(box[3], box[4], box[5]))
                model.components.set(ModelComponent())
                model.availableAnimations = [.timeline]
                model.scale = SIMD3(repeating: element.scale ?? 1)
                holder.addChild(model)
                holder.position = element.home?.vec3 ?? .zero
                holder.orientation = Actor.facing(element)
                let actor = Actor(element: element, entity: holder, model: model, nav: pack.nav)
                actors[element.id] = actor
                models[element.id] = model
                order.append(actor)
            } else if let rest = seen.rests[element.id], rest.count == 3 {
                props.append(Prop(element: element, rest: rest.vec3))
            }
        }
        acting = Acting(actors)
        door = pack.door.flatMap { $0.count == 3 ? Door(at: $0.vec3) : nil }
        names = order.map(\.element.id) + props.map(\.element.id)
        for actor in order { actor.wake(awake.contains(actor.element.id)) }
    }

    // MARK: 每帧

    /// 镜头 6 个数（站在哪、看着哪），后面每样东西 width 个，次序和 names 一样，最后是门（Door.width 个）。
    func step(dt: Float) -> [Float] {
        let dt = min(max(dt, 0), 0.1)
        time += dt
        _ = driver.step(dt: dt, still: ceremony != nil, around: surroundings)
        updateHint()
        acting.look(from: driver.pose.eye, at: driver.pose.target)
        if ceremony != nil { for actor in order { actor.giveWay() } }
        for actor in order {
            let mates = order.filter { $0 !== actor }
            actor.eye = driver.pose.eye
            actor.update(dt: dt, among: mates.map(\.presence) + mates.compactMap(\.landing))
            models[actor.element.id]?.stepAnimation(dt)
        }
        let grown = stepCeremony(dt)
        for (id, start) in pops where time - start > 0.9 { pops[id] = nil }

        var out: [Float] = []
        out.reserveCapacity(6 + names.count * Self.width + Door.width)
        let eye = driver.pose.eye, target = driver.pose.target
        out += [eye.x, eye.y, eye.z, target.x, target.y, target.z]
        for actor in order {
            let e = actor.entity, id = actor.element.id, q = e.orientation.vector, model = models[id]
            var at = e.position, size = pop(id)
            if ceremony?.id == id {
                at.y += grown.up
                size = grown.size
            }
            let now = model?.player?.moment ?? 0, old = model?.fading
            let share = old.map { 1 - $0.left / $0.whole } ?? 1
            out += [at.x, at.y, at.z, q.x, q.y, q.z, q.w, size, now, old?.player.moment ?? now, share]
        }
        for i in props.indices { out += pose(of: i, dt: dt) }
        return out + (door?.step(dt) ?? Array(repeating: 0, count: Door.width))
    }

    /// 布景：挪开原来的位置多少、绕自己转多少、放大几倍。数字和 World3D.update 一样。
    private func pose(of i: Int, dt: Float) -> [Float] {
        let element = props[i].element, rest = props[i].rest, id = element.id
        var move = SIMD3<Float>.zero, turn = simd_quatf(angle: 0, axis: [0, 1, 0]), size = pop(id)
        if let hint, hint.id == id { size *= 1 + sin(min(1, (time - hint.start) / 1.4) * .pi) * 0.045 }
        switch element.motion {
        case "sway": turn = simd_quatf(angle: sin(time * 1.6) * 0.035 + (pops[id].map { tapShake(time - $0) } ?? 0), axis: [0, 0, 1])
        case "drift": move.x = sin(time * 0.25) * 0.6
        case "bloom": size *= 1 + sin(time * 1.3 + rest.z) * 0.035
        case "glow": size *= 1 + sin(time * 2.2) * 0.03
        case "twinkle": size *= 1 + max(0, sin(time * 3 + rest.x)) * 0.08
        case "flow": move.y = Waves.river(time)
        case "spin", "whirl":
            // 涂活以后才慢慢转
            if awake.contains(id), !UIAccessibility.isReduceMotionEnabled { props[i].spin += dt * 0.45 }
            turn = simd_quatf(angle: props[i].spin, axis: axis(of: element))
        default: break
        }
        let q = turn.vector
        return [move.x, move.y, move.z, q.x, q.y, q.z, q.w, size, 0, 0, 1]
    }

    /// 风车、摩天轮正对着涂色时的镜头转，旋转木马绕着柱子转（见 Turning.swift）。
    private func axis(of element: WorldPack.Element) -> SIMD3<Float> {
        guard element.motion == "spin" else { return [0, 1, 0] }
        let toward = element.paintCamera.position.vec3 - element.paintCamera.lookAt.vec3
        let flat = SIMD3<Float>(toward.x, 0, toward.z)
        return simd_length(flat) > 0.001 ? simd_normalize(flat) : [0, 0, 1]
    }

    // MARK: 点到了

    func tapped(_ id: String) {
        guard pack.element(id)?.isBackdrop != true, ceremony?.id != id else { return }
        if hint?.id == id { hint = nil }
        if !UIAccessibility.isReduceMotionEnabled, pops[id] == nil { pops[id] = time }
        actors[id]?.standStill()
        actors[id]?.cheer(lookingAt: driver.pose.eye)
    }

    /// 只弹一下，不打断它正做着的动作。
    func praise(_ id: String) { if !UIAccessibility.isReduceMotionEnabled, pops[id] == nil { pops[id] = time } }

    /// 它现在站在哪，检查用。
    func place(of id: String) -> SIMD3<Float>? { actors[id]?.entity.position }

    /// 镜头飞到门的正前方。
    func watchDoor() {
        guard let door else { return }
        driver.fly(to: CameraPose(target: door.place + [0, 1.25, 0], distance: 6.8, pitch: -0.2, yaw: driver.rules.home.yaw), duration: 1.3, slack: 1.6, around: surroundings)
    }

    /// 朝门里冲过去，最后一段由铺满画面的光接上。
    func enterDoor() {
        guard let door else { return }
        driver.fly(to: CameraPose(target: door.place + [0, 1.1, 0], distance: 1.7, pitch: -0.15, yaw: driver.pose.yaw), duration: 1.3, slack: 1.6, around: surroundings)
    }

    /// 找对了一个：星星飞到门上，会走的自己走回门边。
    func bringHome(_ id: String, index: Int, of count: Int) {
        guard let door else { return }
        let prop = props.first { $0.element.id == id }
        door.collect(index, from: actors[id]?.center ?? prop.map { $0.rest + [0, 0.4, 0] } ?? door.place)
        actors[id]?.walk(to: door.waiting(index, of: count))
    }

    func cheerAll() { for actor in order where awake.contains(actor.element.id) { tapped(actor.element.id) } }

    private func pop(_ id: String) -> Float { pops[id].map { tapBounce(time - $0) } ?? 1 }

    /// 没涂过的小东西轮流轻轻鼓一下，提示「这个可以点」。
    private func updateHint() {
        if let now = hint, time - now.start > 1.4 { hint = nil }
        guard time >= nextHint, ceremony == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        nextHint = time + .random(in: 2.5...4.5)
        let asleep = props.map(\.element).filter { pack.isHero($0.id) && !awake.contains($0.id) && pops[$0.id] == nil && $0.paintCamera.orthoHeight <= 3.5 }
        hint = asleep.randomElement().map { ($0.id, time) }
    }

    // MARK: 刚涂好，活过来

    /// 画好了：镜头凑过去，它浮起来、高兴、落地，然后开始过日子。布景弹一下。
    func awaken(_ id: String) {
        settle()
        awake.insert(id)
        guard let actor = actors[id] else {
            if pack.element(id)?.isBackdrop != true { pops[id] = time }
            return
        }
        actor.standStill()
        guard !UIAccessibility.isReduceMotionEnabled else {
            actor.wake(true)
            return
        }
        actor.inCeremony = true
        steered = false
        ceremony = (id, 0, false, actor.entity.position)
        look(at: actor)
    }

    /// 从正面偏一点、稍高一点看它；有别的动物挡在前面就换一边、抬高一点（World3D.ceremonyView）。
    private func look(at actor: Actor) {
        let size = max(actor.size, 0.25), center = actor.center
        let face = actor.entity.orientation.act([1, 0, 0])
        let front = simd_normalize(SIMD3<Float>(face.x, 0, face.z) + SIMD3(0, 0, 0.0001))
        let side = simd_quatf(angle: 0.55, axis: [0, 1, 0]).act(front), usual = atan2(side.x, side.z), far = max(size * 2.6, 1.2)
        var best = CameraPose(target: center + [0, size * 0.15, 0], distance: far, pitch: -0.2, yaw: usual)
        search: for pitch: Float in [-0.2, -0.5, -0.8] {
            for off: Float in [0, -0.5, 0.5, -1, 1, -1.6, 1.6] {
                var pose = best
                (pose.pitch, pose.yaw) = (pitch, usual + off)
                let isFree = order.allSatisfy { $0 === actor || !covers($0, from: pose.eye, to: center) }
                if isFree {
                    best = pose
                    break search
                }
            }
        }
        driver.fly(to: best, duration: 0.9, slack: size * 0.6, around: surroundings)
        actor.turnNow(to: driver.destination.eye)      // 脸朝着孩子
    }

    private func covers(_ other: Actor, from eye: SIMD3<Float>, to spot: SIMD3<Float>) -> Bool {
        let way = spot - eye, k = simd_dot(other.center - eye, way) / max(simd_length_squared(way), 0.0001)
        return k > 0.03 && k < 0.95 && simd_distance(eye + way * k, other.center) < other.size * 0.4
    }

    /// 浮起来 0.6 秒、高兴 0.7 秒、跳下来 0.4 秒、站一会儿。
    private func stepCeremony(_ dt: Float) -> (up: Float, size: Float) {
        guard var now = ceremony, let actor = actors[now.id] else { return (0, 1) }
        now.time += dt
        let t = now.time
        if t >= 0.6, !now.cheered {
            now.cheered = true
            actor.cheer()
        }
        ceremony = now
        let k: Float
        switch t {
        case ..<0.6: k = 1 - (1 - t / 0.6) * (1 - t / 0.6)
        case ..<1.3: k = 1
        case ..<1.7: k = 1 - ((t - 1.3) / 0.4) * ((t - 1.3) / 0.4)
        default: k = 0
        }
        if t >= 2 { settle() }
        return (0.3 * k, 1 + 0.15 * k)
    }

    private func settle() {
        guard let now = ceremony, let actor = actors[now.id] else { return }
        ceremony = nil
        actor.inCeremony = false
        actor.wake(true)
        if !steered { driver.fly(to: driver.rules.home, duration: 1, slack: 100, around: surroundings) }
        steered = false
    }

    // MARK: 手指和镜头

    private var surroundings: Surroundings {
        Surroundings(field: nil, bodies: order.map { a in
            let p = a.entity.position, r = a.wide / 2
            return Surroundings.Body(x: p.x, z: p.z, low: p.y + min(r, a.height / 2), high: p.y + max(a.height - r, a.height / 2), radius: r)
        })
    }

    func resize(width: Float, height: Float) {
        guard width > 0, height > 0 else { return }
        driver.rules.width = width
        driver.rules.height = height
    }

    enum Touch: Int32 { case down, move, up, cancel, hold, drop }

    /// 手指动了。坐标是点（dp）。返回 1 是点了一下，2 是长按，0 是别的。
    func touch(_ kind: Touch, finger id: Int32, at: SIMD2<Float>, time: Double) -> Int32 {
        let finger = Fingers.Finger(id: id, at: at)
        let actions: [Fingers.Action]
        switch kind {
        case .down: actions = fingers.begin(finger, time: time)
        case .move: actions = fingers.move([finger], time: time)
        case .up: actions = fingers.end(finger, time: time)
        case .cancel: actions = fingers.end(finger, time: time, cancelled: true)
        case .hold: actions = fingers.hold()
        case .drop: actions = fingers.drop()
        }
        var result: Int32 = 0
        for action in actions {
            switch action {
            case .grab:
                if ceremony != nil { steered = true }
                driver.grab(around: surroundings)
            case .drag(let dx, let dy, let dt): driver.drag(dx: dx, dy: dy, dt: dt)
            case .pinch(let factor, let from, let to):
                let level = pinchHeight ?? 0.05
                pinchHeight = level
                driver.pinch(by: factor, from: from, to: to, level: level)
            case .twist: break
            case .release(let still):
                pinchHeight = nil
                driver.release(still: still)
            case .tap: result = 1
            case .longPress: result = 2
            }
        }
        return result
    }
}
