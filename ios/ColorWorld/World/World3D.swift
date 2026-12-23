import RealityKit
import UIKit

/// 一个世界的 3D 场景：加载岛和角色、换上孩子的画、镜头、点选、角色行为。
/// 和 SwiftUI 的连接在 WorldView.swift。
@MainActor
final class World3D {
    let pack: WorldPack
    let root = Entity()
    let camera = PerspectiveCamera()
    private let store: ArtStore
    /// 每个元素的实体：环境元素是岛里的 el_<id>，角色是各自的模型。
    private(set) var entities: [String: Entity] = [:]
    private var actors: [String: Actor] = [:]
    private var door: Entity?
    /// 内容包里的门模型（door.usdz）；没有就用简单的发光拱门。
    private var doorModel: Entity?
    /// 魔法宝石：实体 → 宝石。
    private var gems: [ObjectIdentifier: WorldPack.Gem] = [:]
    private var gemEntities: [Entity] = []
    private var motions: [(Entity, String, Transform)] = []
    private var time: Float = 0
    /// 已经画出第一帧（开场动画等到这时再淡出，中间不露空白）。
    private(set) var hasRendered = false
    /// 已经活过来的元素。
    private var awakeIDs: Set<String> = []
    /// 等她发现：没涂过的东西轮流轻轻「呼吸」一下。元素 → 开始的时间和原来的姿态。
    private var hints: [String: (start: Float, rest: Transform)] = [:]
    private var nextHint: Float = 3
    /// 正在进行的唤醒仪式，点一下跳过时直接落到结束的样子。
    private var ceremony: (id: String, image: CGImage, rest: Transform)?

    // 镜头：围着 target 转，distance 远，pitch 俯仰，yaw 水平角
    private(set) var target: SIMD3<Float>
    private(set) var distance: Float
    private(set) var pitch: Float
    private(set) var yaw: Float
    let distanceRange: ClosedRange<Float> = 2...26

    /// Intel 云端 Mac 的模拟器没有真 GPU，RealityKit 一加载模型就崩。
    static var unsupportedSimulator: Bool {
        #if targetEnvironment(simulator) && arch(x86_64)
        return true
        #else
        return false
        #endif
    }

    init(pack: WorldPack, store: ArtStore) {
        self.pack = pack
        self.store = store
        target = pack.camera.target.vec3
        distance = pack.camera.distance
        pitch = pack.camera.pitch * .pi / 180
        yaw = pack.camera.yaw * .pi / 180
        camera.camera.fieldOfViewInDegrees = 40
        root.addChild(camera)
        // 灯光：暖色主光带柔影 + 冷色补光，和美术渲染的 A 画风一致
        let key = DirectionalLight()
        key.light.color = UIColor(hex: "#fff2df")
        key.light.intensity = 3200
        key.shadow = DirectionalLightComponent.Shadow(maximumDistance: 30, depthBias: 2)
        key.look(at: .zero, from: [-6, 12, 8], relativeTo: nil)
        root.addChild(key)
        let fill = DirectionalLight()
        fill.light.color = UIColor(hex: "#d6e8ff")
        fill.light.intensity = 1400
        fill.look(at: .zero, from: [7, 6, -6], relativeTo: nil)
        root.addChild(fill)
        placeCamera()
    }

    // MARK: 加载

    func load() async throws {
        if FileManager.default.fileExists(atPath: pack.url("door.usdz").path) {
            // 门保留原来的发光材质，不转卡通着色，门里的光才是亮的
            doorModel = try? await Entity(contentsOf: pack.url("door.usdz"))
        }
        let island = try await Entity(contentsOf: pack.url(pack.scene))
        Toon.apply(to: island)
        root.addChild(island)
        for gem in pack.gems {
            guard let e = island.findEntity(named: gem.entity) else { continue }
            e.generateCollisionShapes(recursive: true)
            e.components.set(InputTargetComponent())
            e.isEnabled = false
            gems[ObjectIdentifier(e)] = gem
            gemEntities.append(e)
        }
        for element in pack.elements {
            let entity: Entity
            switch element.kind {
            case .scenery:
                guard let name = element.entity, let found = island.findEntity(named: name) else { continue }
                entity = found
                if let motion = element.motion, motion != "none" { motions.append((found, motion, found.transform)) }
            case .actor:
                guard let file = element.file else { continue }
                let model = try await Entity(contentsOf: pack.url(file))
                Toon.apply(to: model)
                let holder = Entity()
                holder.name = element.id
                holder.addChild(model)
                holder.position = element.home?.vec3 ?? .zero
                holder.orientation = Actor.facing(element)
                if let s = element.scale, s != 1 { model.scale *= SIMD3(repeating: s) }
                root.addChild(holder)
                entity = holder
                actors[element.id] = Actor(element: element, entity: holder, model: model)
            }
            entity.generateCollisionShapes(recursive: true)
            entity.components.set(InputTargetComponent())
            entities[element.id] = entity
            // 没画过的是黑白的：白底加墨线
            let saved = store.art(world: pack.id, element: element.id)
            if let image = store.texture(world: pack.id, element: element.id) ?? (element.blank == "model" ? nil : blankTexture(element)) {
                paint(element.id, with: image)
            }
            actors[element.id]?.wake(saved?.isAwake == true)
            if saved?.isAwake == true { awakeIDs.insert(element.id) }
        }
    }

    /// 没涂过时的贴图：白纸 + 线稿。
    private func blankTexture(_ element: WorldPack.Element) -> CGImage? {
        guard let sheet = pack.sheet(for: element) else { return nil }
        return PaperEngine(artID: "blank", sheet: sheet).textureImage()
    }

    // MARK: 换贴图

    /// 把孩子的画换成这个元素所有模型的颜色贴图。
    func paint(_ id: String, with image: CGImage) {
        guard let entity = entities[id],
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        Self.visitModels(entity) { model in
            guard !Toon.isShadow(model), var component = model.components[ModelComponent.self] else { return }
            component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
            model.components.set(component)
        }
    }

    private static func visitModels(_ entity: Entity, _ body: (Entity) -> Void) {
        if entity.components.has(ModelComponent.self) { body(entity) }
        for child in entity.children { visitModels(child, body) }
    }

    // MARK: 活过来（SPEC 5.3）

    /// 孩子画好了：约 2.5 秒的唤醒仪式。角色带着她的笔迹浮起、眨眼动耳朵、跳下来落地开始走；
    /// 环境元素的颜色从她第一笔的地方向外晕开。old 是之前的贴图（没有就是黑白线稿），point 是第一笔在纸上的位置。
    /// 中途可以被 settleAwakening() 直接跳到结束。
    func awaken(_ id: String, image: CGImage, old: CGImage?, from point: CGPoint?) async {
        guard let element = pack.element(id), let entity = entities[id] else { return }
        settleAwakening()
        endHint(id)
        awakeIDs.insert(id)
        ceremony = (id, image, entity.transform)
        guard !UIAccessibility.isReduceMotionEnabled else {
            settleAwakening()
            return
        }
        func wait(_ s: Double) async -> Bool {
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            return !Task.isCancelled && ceremony?.id == id
        }
        sparkle(at: entity, size: max(element.paintCamera.orthoHeight, 0.4))
        if let actor = actors[id] {
            let rest = entity.transform
            paint(id, with: image)
            actor.inCeremony = true
            // 带着笔迹浮起来，轻轻放大
            var up = rest
            up.translation.y += 0.3
            up.scale = rest.scale * 1.15
            entity.move(to: up, relativeTo: entity.parent, duration: 0.6, timingFunction: .easeOut)
            guard await wait(0.6) else { return }
            actor.cheer()  // 眨眼、动耳朵
            guard await wait(0.7) else { return }
            // 跳下来，落地
            entity.move(to: rest, relativeTo: entity.parent, duration: 0.4, timingFunction: .easeIn)
            guard await wait(0.45) else { return }
            sparkle(at: entity, size: 0.3)
        } else {
            await reveal(id, from: old ?? blankTexture(element), to: image, center: point)
            guard ceremony?.id == id, !Task.isCancelled else { return }
            bloom(entity)
        }
        settleAwakening()
    }

    /// 唤醒仪式直接落到结束的样子：贴图换好、位置复原、角色开始自己的行为。
    func settleAwakening() {
        guard let current = ceremony else { return }
        ceremony = nil
        paint(current.id, with: current.image)
        if let entity = entities[current.id] {
            entity.stopAllAnimations(recursive: false)
            entity.transform = current.rest
        }
        if let actor = actors[current.id] {
            actor.inCeremony = false
            actor.wake(true)
            overview(around: current.id)
        }
    }

    var isAwakening: Bool { ceremony != nil }

    /// 不放仪式，直接活过来（演示录像一次唤醒全部时用）。
    func wakeNow(_ id: String, image: CGImage) {
        endHint(id)
        awakeIDs.insert(id)
        paint(id, with: image)
        actors[id]?.wake(true)
    }

    /// 颜色从第一笔的地方一圈圈晕开：旧贴图上叠一个越来越大的圆，圆里是新画。
    private func reveal(_ id: String, from old: CGImage?, to new: CGImage, center point: CGPoint?) async {
        guard let old, old.width == new.width, old.height == new.height else {
            paint(id, with: new)
            return
        }
        let w = CGFloat(new.width), h = CGFloat(new.height)
        let k = w / Paper.size.width
        let c = point.map { CGPoint(x: $0.x * k, y: h - $0.y * k) } ?? CGPoint(x: w / 2, y: h / 2)
        let far = [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)]
            .map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? w
        let steps = 6
        for step in 1...steps {
            guard ceremony?.id == id, !Task.isCancelled else { return }
            let t = CGFloat(step) / CGFloat(steps)
            let r = far * (1 - (1 - t) * (1 - t))
            guard step < steps,
                  let ctx = CGContext(data: nil, width: new.width, height: new.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else {
                paint(id, with: new)
                return
            }
            let all = CGRect(x: 0, y: 0, width: w, height: h)
            ctx.draw(old, in: all)
            ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.clip()
            ctx.draw(new, in: all)
            if let frame = ctx.makeImage() { paint(id, with: frame) }
            try? await Task.sleep(nanoseconds: 130_000_000)
        }
    }

    /// 一团小光点，唤醒和落地时用。
    private func sparkle(at entity: Entity, size: Float) {
        var particles = ParticleEmitterComponent.Presets.magic
        particles.emitterShape = .sphere
        particles.emitterShapeSize = SIMD3(repeating: min(size, 2) * 0.5)
        particles.burstCount = 90
        particles.isEmitting = false
        let spark = Entity()
        spark.components.set(particles)
        root.addChild(spark)
        spark.setPosition(entity.visualBounds(relativeTo: nil).center, relativeTo: nil)
        if var p = spark.components[ParticleEmitterComponent.self] {
            p.burst()
            spark.components.set(p)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            spark.removeFromParent()
        }
    }

    private func bloom(_ entity: Entity) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        var big = entity.transform
        big.scale *= 1.12
        let rest = entity.transform
        entity.move(to: big, relativeTo: entity.parent, duration: 0.18, timingFunction: .easeOut)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            entity.move(to: rest, relativeTo: entity.parent, duration: 0.3, timingFunction: .easeInOut)
        }
    }

    // MARK: 点选

    /// 点到的实体属于哪个元素。往上找到元素自己的实体为止。
    func element(for hit: Entity) -> WorldPack.Element? {
        var e: Entity? = hit
        while let current = e {
            if let id = entities.first(where: { $0.value === current })?.key { return pack.element(id) }
            if current === door { return nil }
            e = current.parent
        }
        return nil
    }

    /// 点到的是不是魔法宝石。
    func gem(for hit: Entity) -> WorldPack.Gem? {
        var e: Entity? = hit
        while let current = e {
            if let gem = gems[ObjectIdentifier(current)] { return gem }
            e = current.parent
        }
        return nil
    }

    /// 挑战开始时宝石出现，结束时藏起来。
    func showGems(_ visible: Bool) {
        for e in gemEntities {
            e.isEnabled = visible
            guard visible, let gem = gems[ObjectIdentifier(e)], let spot = gem.show, spot.count == 3 else { continue }
            e.setPosition(spot.vec3, relativeTo: nil)
        }
    }

    func cheerGem(_ id: String) {
        guard let e = gemEntities.first(where: { gems[ObjectIdentifier($0)]?.id == id }) else { return }
        bloom(e)
    }

    /// 彩虹：孩子在这个世界里每用一种新颜色，彩虹就多亮一道（最多七道）。她自己画过彩虹就用她的画。
    func refreshRainbow(colors: [String]) {
        guard let element = pack.element("rainbow"), store.art(world: pack.id, element: "rainbow")?.isAwake != true,
              let sheet = pack.sheet(for: element) else { return }
        // 色带从外到内：块越高越靠外
        let w = TracedArt.width
        var top = [Int: Int](), bottom = [Int: Int]()
        for (i, label) in sheet.art.labels.enumerated() where sheet.inside.contains(Int(label)) {
            let r = Int(label), y = i / w
            top[r] = min(top[r] ?? y, y)
            bottom[r] = max(bottom[r] ?? y, y)
        }
        let height: (Int) -> Int = { bottom[$0, default: 0] - top[$0, default: 0] }
        let stripes = sheet.bands.isEmpty ? sheet.inside.sorted { height($0) > height($1) } : sheet.bands
        var fills: [String: String] = [:]
        for (stripe, color) in zip(stripes, colors.prefix(7)) { fills[String(stripe)] = color }
        let engine = PaperEngine(artID: "rainbow", sheet: sheet, fills: fills)
        if let image = engine.textureImage() { paint("rainbow", with: image) }
    }

    func isDoor(_ hit: Entity) -> Bool {
        var e: Entity? = hit
        while let current = e {
            if current === door { return true }
            e = current.parent
        }
        return false
    }

    func greet(_ id: String) { actors[id]?.cheer() }

    /// 门和宝石的实体（演示录像点它们用）。
    var doorEntity: Entity? { door }
    func gemEntity(_ id: String) -> Entity? { gemEntities.first { gems[ObjectIdentifier($0)]?.id == id } }

    /// 一个实体的中心在屏幕上的位置（size 是 3D 画面的大小）；在镜头后面返回 nil。
    func screenPoint(of entity: Entity, in size: CGSize) -> CGPoint? {
        let p = entity.visualBounds(relativeTo: nil).center
        let v = camera.transformMatrix(relativeTo: nil).inverse * SIMD4(p, 1)
        guard v.z < -0.01, size.height > 0 else { return nil }
        let t = tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        let x = v.x / (-v.z * t * Float(size.width / size.height)), y = v.y / (-v.z * t)
        return CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: CGFloat((1 - y) / 2) * size.height)
    }

    // MARK: 镜头

    func placeCamera() {
        let offset = SIMD3<Float>(cos(pitch) * sin(yaw), -sin(pitch), cos(pitch) * cos(yaw)) * distance
        camera.position = target + offset
        camera.look(at: target, from: camera.position, relativeTo: nil)
    }

    /// 单指拖动：平移镜头，按屏幕方向在地面上移动。
    func pan(dx: Float, dy: Float) {
        let k = distance * 0.0018
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw)), forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        target += right * (-dx * k) + forward * (dy * k)
        target.x = min(max(target.x, -9), 9)
        target.z = min(max(target.z, -9), 9)
        placeCamera()
    }

    /// 按现在的 target、distance、pitch、yaw 平滑地移过去。
    private func moveCamera(duration: Float) {
        let offset = SIMD3<Float>(cos(pitch) * sin(yaw), -sin(pitch), cos(pitch) * cos(yaw)) * distance
        let eye = target + offset
        let transform = Transform(scale: .one, rotation: lookRotation(from: eye, to: target), translation: eye)
        if UIAccessibility.isReduceMotionEnabled || duration <= 0 {
            camera.transform = transform
        } else {
            camera.move(to: transform, relativeTo: nil, duration: TimeInterval(duration), timingFunction: .easeInOut)
        }
    }

    /// 唤醒仪式的镜头：从角色正面偏一点（四分之三侧面）、稍高一点看它，背后看得到天空。
    func ceremonyView(_ id: String, duration: Float = 0.9) {
        guard let actor = actors[id] else { return }
        let bounds = actor.entity.visualBounds(relativeTo: nil)
        let size = max(bounds.extents.y, max(bounds.extents.x, bounds.extents.z), 0.4)
        let face = actor.entity.orientation.act([1, 0, 0])
        let front = simd_normalize(SIMD3<Float>(face.x, 0, face.z) + SIMD3(0, 0, 0.0001))
        let side = simd_quatf(angle: 0.55, axis: [0, 1, 0]).act(front)
        target = bounds.center + SIMD3(0, size * 0.15, 0)
        distance = min(max(size * 2.6, distanceRange.lowerBound), distanceRange.upperBound)
        pitch = -0.2
        yaw = atan2(side.x, side.z)
        moveCamera(duration: duration)
    }

    /// 仪式完了：镜头平滑地退回世界的视角，角色留在画面里。
    func overview(around id: String?, duration: Float = 1.0) {
        if let id, let actor = actors[id] {
            target = SIMD3(actor.entity.position.x, pack.camera.target.vec3.y, actor.entity.position.z)
        } else {
            target = pack.camera.target.vec3
        }
        distance = pack.camera.distance
        pitch = pack.camera.pitch * .pi / 180
        yaw = pack.camera.yaw * .pi / 180
        moveCamera(duration: duration)
    }

    /// 直接设镜头（演示录像绕岛转时用）。
    func setCamera(yaw: Float, pitch: Float, distance: Float, target: SIMD3<Float>? = nil) {
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
        if let target { self.target = target }
        placeCamera()
    }

    func zoom(by factor: Float) {
        distance = min(max(distance / factor, distanceRange.lowerBound), distanceRange.upperBound)
        placeCamera()
    }

    func turn(by radians: Float) {
        yaw -= radians
        placeCamera()
    }

    /// 镜头飞到一个元素前面，从它的涂色视角看过去（进画板前）。
    func focus(on element: WorldPack.Element, close: Bool) {
        var look = element.paintCamera.lookAt.vec3
        var from = element.paintCamera.position.vec3
        // 角色的涂色相机按「站在家里、朝向 0」给出；它可能走开了、转了身，相机跟着它现在的位置和朝向转
        if let actor = actors[element.id], let home = element.home?.vec3 {
            let q = actor.entity.orientation, at = actor.entity.position
            look = at + q.act(look - home)
            from = at + q.act(from - home)
        }
        let direction = simd_normalize(from - look)
        let span = max(element.paintCamera.orthoHeight, 0.4)
        let d = close ? span * 1.6 : max(span * 4, 5)
        target = look
        distance = d
        yaw = atan2(direction.x, direction.z)
        // 进画板时对准涂色视角；平时从斜上方看，地面不会挡住镜头
        pitch = close ? -asin(max(-1, min(1, direction.y))) : min(-asin(max(-1, min(1, direction.y))), -0.6)
        let offset = SIMD3<Float>(cos(pitch) * sin(yaw), -sin(pitch), cos(pitch) * cos(yaw)) * d
        let transform = Transform(scale: .one, rotation: lookRotation(from: look + offset, to: look), translation: look + offset)
        if UIAccessibility.isReduceMotionEnabled {
            camera.transform = transform
        } else {
            camera.move(to: transform, relativeTo: nil, duration: 0.55, timingFunction: .easeInOut)
        }
    }

    private func lookRotation(from eye: SIMD3<Float>, to point: SIMD3<Float>) -> simd_quatf {
        let probe = Entity()
        probe.look(at: point, from: eye, relativeTo: nil)
        return probe.orientation
    }

    // MARK: 门

    /// 守护者之门：核心词大多独立理解以后出现。
    func showDoor(_ visible: Bool) {
        guard visible != (door != nil), let spot = pack.door, spot.count == 3 else { return }
        if !visible {
            door?.removeFromParent()
            door = nil
            return
        }
        let arch = Entity()
        if let doorModel {
            arch.addChild(doorModel.clone(recursive: true))
        } else {
            let glow = UnlitMaterial(color: UIColor(hex: "#fff3a3"))
            let frame = ModelEntity(mesh: .generateBox(width: 0.9, height: 1.4, depth: 0.12, cornerRadius: 0.4), materials: [glow])
            frame.position.y = 0.7
            arch.addChild(frame)
        }
        arch.position = spot.vec3
        arch.generateCollisionShapes(recursive: true)
        arch.components.set(InputTargetComponent())
        root.addChild(arch)
        door = arch
    }

    var doorPosition: SIMD3<Float>? { door?.position }

    // MARK: 每帧

    func update(dt: Float) {
        hasRendered = true
        time += dt
        updateHints()
        for (entity, motion, rest) in motions {
            var t = rest
            t.scale *= hintScale(entity)
            switch motion {
            case "sway":
                t.rotation = rest.rotation * simd_quatf(angle: sin(time * 1.6) * 0.035, axis: [0, 0, 1])
            case "drift":
                t.translation = rest.translation + SIMD3(sin(time * 0.25) * 0.6, 0, 0)
            case "bloom":
                t.scale = rest.scale * (1 + sin(time * 1.3 + rest.translation.z) * 0.035)
            case "glow":
                t.scale = rest.scale * (1 + sin(time * 2.2) * 0.03)
            case "twinkle":
                t.scale = rest.scale * (1 + max(0, sin(time * 3 + rest.translation.x)) * 0.08)
            case "flow":
                t.translation = rest.translation + SIMD3(0, sin(time * 1.4) * 0.008, 0)
            default:
                break
            }
            entity.transform = t
        }
        for (id, hint) in hints {
            guard let entity = entities[id], !motions.contains(where: { $0.0 === entity }) else { continue }
            var t = hint.rest
            t.scale *= hintScale(entity)
            entity.transform = t
        }
        for actor in actors.values { actor.update(dt: dt) }
        if let glow = door?.findEntity(named: "glow") {
            glow.scale = SIMD3(repeating: 1 + sin(time * 2.4) * 0.04)
        }
    }

    // MARK: 等她发现

    /// 没涂过的小东西轮流轻轻鼓一下（1.4 秒，放大不到 5%），提示「这个可以点」。天空、草地这种大块不动。
    private func updateHints() {
        for (id, hint) in hints where time - hint.start > 1.4 { endHint(id) }
        guard time >= nextHint, ceremony == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        nextHint = time + .random(in: 2.5...4.5)
        let asleep = pack.elements.filter {
            $0.kind == .scenery && !awakeIDs.contains($0.id) && hints[$0.id] == nil && $0.paintCamera.orthoHeight <= 3.5
        }
        guard let pick = asleep.randomElement(), let entity = entities[pick.id] else { return }
        hints[pick.id] = (time, entity.transform)
    }

    private func hintScale(_ entity: Entity) -> Float {
        guard let hint = hints.first(where: { entities[$0.key] === entity })?.value else { return 1 }
        return 1 + sin(min(1, (time - hint.start) / 1.4) * .pi) * 0.045
    }

    private func endHint(_ id: String) {
        guard let hint = hints.removeValue(forKey: id) else { return }
        // 有自己动作的元素每帧都会重算姿态，不用复原
        if let entity = entities[id], !motions.contains(where: { $0.0 === entity }) { entity.transform = hint.rest }
    }

    /// 挑战里找到的动物跟着回到门边。
    func bringHome(_ id: String) {
        guard let actor = actors[id], let door = doorPosition else { return }
        actor.walk(to: door + SIMD3(Float.random(in: -0.8...0.8), 0, Float.random(in: 0.4...1.0)))
    }
}

/// 一个会动的角色：Blender 做好的 idle / move / happy 骨骼动画 + 在活动范围里走来走去。
@MainActor
final class Actor {
    let element: WorldPack.Element
    let entity: Entity
    private let model: Entity
    private var clips: [String: AnimationResource] = [:]
    private var playing: String?
    private var awake = false
    private var goal: SIMD3<Float>?
    private var rest: Float = 2
    /// 唤醒仪式中，位置由仪式控制。
    var inCeremony = false
    /// 睡着时隔几秒轻轻动一下，等孩子发现。
    private var twitch: Float = .random(in: 2...6)

    init(element: WorldPack.Element, entity: Entity, model: Entity) {
        self.element = element
        self.entity = entity
        self.model = model
        guard let timeline = model.availableAnimations.first ?? model.findAnimated()?.availableAnimations.first else { return }
        for (name, range) in element.anims ?? [:] where range.count == 2 {
            let start = Double(range[0] - 1) / 24, end = Double(range[1]) / 24
            let view = AnimationView(source: timeline.definition, repeatMode: name == "happy" ? .none : .repeat,
                                     trimStart: start, trimEnd: end)
            clips[name] = try? AnimationResource.generate(with: view)
        }
    }

    private func play(_ name: String, speed: Float = 1) {
        guard playing != name, let clip = clips[name] else { return }
        playing = name
        let target = model.findAnimated() ?? model
        let controller = target.playAnimation(clip, transitionDuration: 0.25, startsPaused: false)
        controller.speed = speed
    }

    /// 平时的朝向：manifest 的 heading（度，绕 Y）；模型本身面朝 +X。
    static func facing(_ element: WorldPack.Element) -> simd_quatf {
        simd_quatf(angle: (element.heading ?? 0) * .pi / 180, axis: [0, 1, 0])
    }

    /// 活过来的会到处走；没涂色的只在原地轻轻呼吸（慢放 idle），等孩子发现。
    func wake(_ isAwake: Bool) {
        awake = isAwake
        playing = nil
        play("idle", speed: isAwake ? 1 : 0.5)
    }

    func cheer() {
        guard let clip = clips["happy"] else { return }
        let target = model.findAnimated() ?? model
        target.playAnimation(clip, transitionDuration: 0.15)
        playing = "happy"
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(clip.definition.duration * 1_000_000_000))
            guard let self, self.playing == "happy" else { return }
            self.playing = nil
            if self.goal == nil { self.play("idle") } else { self.play("move", speed: self.element.moveRate ?? 1) }
        }
    }

    /// 睡着的角色：隔几秒原地轻轻一蹦、转一下头，让孩子注意到「这里有个小家伙」。
    private func fidget(dt: Float) {
        twitch -= dt
        guard twitch <= 0, !UIAccessibility.isReduceMotionEnabled else { return }
        twitch = .random(in: 4...8)
        let rest = entity.transform
        var up = rest
        up.translation.y += 0.05
        up.rotation = rest.rotation * simd_quatf(angle: .random(in: -0.12...0.12), axis: [0, 1, 0])
        entity.move(to: up, relativeTo: entity.parent, duration: 0.16, timingFunction: .easeOut)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !self.awake, !self.inCeremony else { return }
            self.entity.move(to: rest, relativeTo: self.entity.parent, duration: 0.22, timingFunction: .easeIn)
        }
    }

    func walk(to point: SIMD3<Float>) {
        goal = SIMD3(point.x, entity.position.y, point.z)
    }

    private var speed: Float {
        switch element.behavior {
        case "fly": return 0.9
        case "swim": return 0.6
        case "float": return 0.25
        case "hop": return 0.55
        default: return 0.45
        }
    }

    func update(dt: Float) {
        guard !inCeremony else { return }
        guard awake else {
            fidget(dt: dt)
            return
        }
        guard playing != "happy" else { return }
        if let goal {
            let to = goal - entity.position
            let d = simd_length(SIMD2(to.x, to.z))
            if d < 0.05 {
                self.goal = nil
                rest = .random(in: 1.5...4)
                play("idle")
                // 停下来转回平时的朝向（大多是面对镜头）
                var turned = entity.transform
                turned.rotation = Self.facing(element)
                entity.move(to: turned, relativeTo: entity.parent, duration: 0.4, timingFunction: .easeInOut)
                return
            }
            let step = min(d, speed * dt)
            entity.position += SIMD3(to.x, 0, to.z) / d * step
            // 模型面朝 +X：转到前进方向
            entity.orientation = simd_quatf(angle: atan2(-to.z, to.x), axis: [0, 1, 0])
            play("move", speed: element.moveRate ?? 1)
        } else {
            rest -= dt
            guard rest <= 0, let roam = element.roam else { return }
            let a = Float.random(in: 0..<(2 * .pi)), r = sqrt(Float.random(in: 0...1)) * roam.radius
            let c = roam.center.vec3
            walk(to: SIMD3(c.x + cos(a) * r, c.y, c.z + sin(a) * r))
        }
    }
}

extension Entity {
    /// 带动画的那个子实体（USDZ 里骨骼动画常挂在下一层）。
    func findAnimated() -> Entity? {
        if !availableAnimations.isEmpty { return self }
        for child in children { if let found = child.findAnimated() { return found } }
        return nil
    }
}
