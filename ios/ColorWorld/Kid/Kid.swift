import RealityKit
import UIKit

/// 孩子自己操控的小人，在 3D 世界里的那一半：模型、动作、换装时转的那一圈。怎么走在 KidWalk，什么时候做什么在 Kids。
@MainActor
final class Kid {
    static let id = "kid"
    /// 比模型大一点，在小岛上和小动物站在一起正好。
    static let scale: Float = 1.15
    /// 长出来、换一身各几秒。
    private static let growTime: Float = 0.6, dressTime: Float = 0.8
    /// 走着时隔几秒看一次路有没有被挡住（秒）。
    private static let lookEvery: Float = 0.4

    /// 一身：模型和贴图。
    struct Look {
        let name: String
        let model: Entity
        /// 站着不动的样子，画板的小预览用。
        let still: Entity
        let clips: [String: AnimationResource]
    }

    let holder = Entity()
    /// 现在身上的新画法是谁给的，给的是哪一身。
    private weak var painter: Lush?
    private weak var painted: Entity?
    /// 只给说话时的动作用（Talk.swift），这里不碰它。
    let bob = Entity()
    private(set) var body: KidWalk
    private(set) var look: Look
    private let content: KidContent
    private let route: KidRoute?
    private var playing = ""
    private var player: AnimationPlaybackController?
    private var grown: Float
    private var dressing: (time: Float, next: Look, swapped: () -> Void)?
    private var goal: SIMD2<Float>?
    private var nextLook: Float = 0

    init(look: Look, content: KidContent, route: KidRoute?, at: SIMD3<Float>, yaw: Float, grows: Bool) {
        self.look = look
        self.content = content
        self.route = route
        let stride = (walk: content.stride.walk * Self.scale, run: content.stride.run * Self.scale)
        body = KidWalk(at: at, yaw: yaw, seconds: content.seconds, stride: stride)
        grown = grows ? 0 : Self.growTime
        holder.name = Self.id
        bob.addChild(look.model)
        holder.addChild(bob)
        place()
        play()
    }

    /// 读一身的模型，贴上这张画。
    static func load(_ name: String, content: KidContent, picture: CGImage) async throws -> Look {
        guard let folder = KidContent.folder else { throw CocoaError(.fileNoSuchFile) }
        let model = try await Entity(contentsOf: folder.appendingPathComponent("models/" + name + ".usdz"))
        let texture = try await TextureResource(image: picture, options: .init(semantic: .color))
        Toon.apply(to: model)
        wear(texture, on: model)
        let still = model.clone(recursive: true)
        var clips: [String: AnimationResource] = [:]
        if let timeline = model.availableAnimations.first ?? model.findAnimated()?.availableAnimations.first {
            for (name, range) in content.moves where range.count == 2 {
                // 第 1 帧在 0 秒。循环的那几段头尾两帧一样，正好接上
                let view = AnimationView(source: timeline.definition, repeatMode: KidContent.loops.contains(name) ? .repeat : .none,
                                         trimStart: Double(range[0] - 1) / content.fps, trimEnd: Double(range[1] - 1) / content.fps)
                clips[name] = try? AnimationResource.generate(with: view)
            }
        }
        return Look(name: name, model: model, still: still, clips: clips)
    }

    private static func wear(_ texture: TextureResource, on entity: Entity) {
        if entity.name.hasPrefix("shadow_") { return }
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
            entity.components.set(component)
        }
        for child in entity.children { wear(texture, on: child) }
    }

    // MARK: 给别人看的

    var center: SIMD3<Float> { holder.position + SIMD3<Float>(0, content.middle * Self.scale, 0) }
    var height: Float { content.height * Self.scale }
    var spot: SIMD2<Float> { body.spot }
    /// 停住了、手上也没事，身上也没在换。
    var isFree: Bool { body.isFree && dressing == nil }
    /// 小动物走路时绕开它。
    var presence: Presence {
        Presence(id: Self.id, at: spot, reach: 0.24, low: holder.position.y, high: holder.position.y + height, isAir: false)
    }

    // MARK: 要做什么

    /// 走过去，到了再做 acts。
    func go(to goal: SIMD2<Float>, in world: World3D, then acts: [KidWalk.Act] = [], looking: SIMD2<Float>? = nil) {
        guard let route else { return }
        self.goal = goal
        nextLook = Self.lookEvery
        body.go(route.plan(from: body.at, to: goal, avoiding: crowd(in: world)), then: acts, looking: looking)
    }

    /// 停下来做这些，看着 looking。
    func perform(_ acts: [KidWalk.Act], looking: SIMD2<Float>? = nil) {
        goal = nil
        body.perform(acts, looking: looking)
    }

    /// 换一身：转一圈，转到背面时换上。
    func change(to next: Look, swapped: @escaping () -> Void) {
        if let old = dressing { put(on: old.next) }
        guard !UIAccessibility.isReduceMotionEnabled else {
            put(on: next)
            return swapped()
        }
        dressing = (0, next, swapped)
    }

    private func put(on next: Look) {
        look.model.removeFromParent()
        look = next
        bob.addChild(next.model)
        playing = ""
        play()
    }

    private func crowd(in world: World3D) -> [Crowd] {
        let me = presence
        let others = world.actors.values.map(\.presence).filter { !$0.isAir } + world.extras
        return me.crowd(others, body: KidRoute.body)
    }

    // MARK: 每帧

    func update(dt: Float, in world: World3D) {
        nextLook -= dt
        // 走着走着有小动物挡在前面：绕开它。在桥上时一条路走到底
        if let goal, let route, nextLook <= 0 {
            nextLook = Self.lookEvery
            if body.path.isEmpty { self.goal = nil } else if let next = body.path.first, abs(body.at.y - route.ground) < 0.01, abs(next.y - route.ground) < 0.01 {
                let crowd = self.crowd(in: world), near = SIMD2(next.x, next.z)
                if !route.land.isStraight(spot, near, radius: KidRoute.body, avoiding: crowd) {
                    body.reroute(route.plan(from: body.at, to: goal, avoiding: crowd))
                }
            }
        }
        body.step(dt, eye: SIMD2(world.eye.x, world.eye.z))
        grown = min(grown + dt, Self.growTime)
        if var now = dressing {
            let old = now.time
            now.time += dt
            dressing = now
            if old < Self.dressTime / 2, now.time >= Self.dressTime / 2 {
                put(on: now.next)
                now.swapped()
            }
            if now.time >= Self.dressTime { dressing = nil }
        }
        // 森林开着新画面时，它和小动物用一样的画法；刚打开、刚换了一身都要重新给它换上
        if let lush = world.lush, lush !== painter || look.model !== painted {
            painter = lush
            painted = look.model
            lush.adopt(look.model)
        }
        place()
        play()
    }

    private func place() {
        // 换装时转一整圈，中间稍微蹲一点
        let k = dressing.map { Ease.smooth($0.time / Self.dressTime) } ?? 0, dip = sin(k * .pi) * 0.1
        let size = Self.scale * max(0.01, Ease.smooth(grown / Self.growTime))
        holder.position = body.at
        holder.scale = SIMD3(size * (1 + dip * 0.5), size * (1 - dip), size * (1 + dip * 0.5))
        holder.orientation = simd_quatf(angle: body.yaw + body.twirl + k * 2 * .pi, axis: [0, 1, 0])
    }

    private func play() {
        let clip = body.clip
        if clip.name != playing, let next = look.clips[clip.name] {
            // 走和跑换着来时脚步对得上：从一样的几成处接着播
            let isGait = ["walk", "run"].contains(clip.name) && ["walk", "run"].contains(playing)
            let share = isGait ? (player?.time ?? 0).truncatingRemainder(dividingBy: seconds(playing)) / seconds(playing) : 0
            let new = (look.model.findAnimated() ?? look.model).playAnimation(next, transitionDuration: playing.isEmpty ? 0 : clip.blend, startsPaused: false)
            if share > 0 { new.time = share * seconds(clip.name) }
            player = new
            playing = clip.name
        }
        player?.speed = clip.rate
    }

    private func seconds(_ name: String) -> Double { Double(content.seconds[name] ?? 1) }

    // MARK: 点到了

    /// 手指点的是不是它。hit 是正好指着的别的东西：离手指更近的小动物、没涂过的东西先让给它们，不挡着孩子去涂色。
    func isTouched(at point: CGPoint, over hit: Entity?, in world: World3D) -> Bool {
        guard let middle = world.circle(around: Self.id), let foot = world.screenPoint(holder.position, in: world.viewSize),
              let head = world.screenPoint(holder.position + SIMD3<Float>(0, height, 0), in: world.viewSize) else { return false }
        let tall = max(hypot(head.x - foot.x, head.y - foot.y), 1), wide = max(tall * 0.36, 26)
        // 从脚到头的一根粗线
        let along = min(max(((point.x - foot.x) * (head.x - foot.x) + (point.y - foot.y) * (head.y - foot.y)) / (tall * tall), 0), 1)
        let far = hypot(foot.x + (head.x - foot.x) * along - point.x, foot.y + (head.y - foot.y) * along - point.y)
        guard far <= wide else { return false }
        guard let hit else { return true }
        guard !world.isDoor(hit), world.gem(for: hit) == nil else { return false }
        guard let element = world.element(for: hit), !element.isBackdrop else { return true }
        // 挡在它前面的
        if let seen = world.sight(at: point), world.element(for: seen.entity)?.id == element.id, element.kind == .scenery,
           seen.far < simd_distance(world.eye, center) - 0.4 { return false }
        guard element.kind == .actor || !world.awakeIDs.contains(element.id), let other = world.circle(around: element.id) else { return true }
        return hypot(middle.center.x - point.x, middle.center.y - point.y) <= hypot(other.center.x - point.x, other.center.y - point.y)
    }
}

extension KidContent {
    static let loops: Set<String> = ["idle", "idle2", "walk", "run", "sitting"]
}
