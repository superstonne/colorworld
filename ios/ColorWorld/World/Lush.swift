import Metal
import Observation
import RealityKit
import UIKit
import os

/// 森林新画面：涂好的草地长草开小花，树冠长叶子，水起波纹映着天，天上有大朵的云。
/// 颜色全部从孩子的画上取，改了颜色马上跟着变；没涂的地方还是干净的奶白色。
/// 只加东西：点选、涂色、镜头、动物走路都不变。关掉时什么都不加载，和以前一模一样。
/// 长在哪在 lush.json / lush.bin（LushMesh.swift），怎么画在 Lush.metal，分档和降档在 LushRules.swift。
@MainActor
final class Lush {
    private enum Look: String {
        case plain = "toonSurface", alive = "lushSurface", ground = "lushGroundSurface", water = "lushWaterSurface", sky = "lushSkySurface", sea = "lushSeaSurface", mist = "lushMistSurface", plant = "lushPlantSurface"
    }

    /// 一个能活过来的元素，t 是活过来几成（按时间走）。
    private struct Part {
        let entity: Entity
        let look: Look
        let countsForSky: Bool
        var t: Float = 0
        var shown: Float = 0
    }

    /// 种好的一块。
    private struct Bed {
        let sprig: LushSprig
        let entity: Entity
        let mesh: LowLevelMesh
        /// 跟着树一起晃：树原来的位置（反过来的矩阵），和上一次跟到哪。
        let follow: (tree: Entity, back: simd_float4x4)?
        var last = matrix_identity_float4x4
    }

    private weak var world: World3D?
    private let plan: LushPlan
    private let built: LushLevel
    private var level: LushLevel
    private var plenty: LushPlenty { LushPlenty.of(level) }
    private var air: LushAir?
    private var parts: [String: Part] = [:]
    private var beds: [Bed] = []
    private let field = Entity()
    private var sea: Entity?
    /// 半透明的云海，盖在原来的上面；慢的机器没有。
    private var mist: Entity?
    private var clock: Float = 0
    /// 颜色从旧画面的亮度换成准的，换了几成。
    private var opened: Float = 0
    private var life: Float = -1
    private var pace = LushPace()
    /// 正在降档：从留几成收到留几成（按种类），收了几成。whole 是全留着，见 Lush.metal 的 staying。
    private var thinning: (from: [LushKind: Float], to: [LushKind: Float], done: Float)?
    private var keep: [LushKind: Float] = [:]
    private static let whole: Float = 1.15, thinTime: Float = 1.5
    private var logged: (average: Float, worst: Float)?
    private var isReady = false, isOver = false
    /// 截图用：风和水停在这一刻。
    var frozen: Float?
    /// 种好了，活过来的也都长完了。
    var isGrown: Bool { isReady && life >= 1 && parts.allSatisfy { world?.awakeIDs.contains($0.key) != true || $0.value.t >= 1 } }
    var walk: LushPlan.View? { plan.walk }
    func view(_ name: String) -> LushPlan.View? { name == "walk" ? plan.walk : plan.demoViews?[name] }

    private static let grow: Float = 1.8, line: SIMD2<Float> = [0.0014, 0.0007]
    private static let log = Logger(subsystem: "com.colorworld.app", category: "lush")
    private static let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary()

    // MARK: 开和关

    /// 这个世界有新画面、家长没关、上次没出事，才有；否则是 nil，一点新东西都不加载。
    static func make(for world: World3D) -> Lush? {
        LushGate.shared.running(false)
        guard LushGate.shared.isOpen, let plan = LushPlan.load(world.pack.folder) else { return nil }
        return Lush(world: world, plan: plan)
    }

    private init(world: World3D, plan: LushPlan) {
        self.world = world
        self.plan = plan
        built = LushGate.shared.level
        level = built
        NotificationCenter.default.addObserver(self, selector: #selector(memoryIsLow), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        LushGate.shared.current = self
        RefreshRate.shared.start()
        LushGate.shared.running(true)
        Task { [weak self] in await self?.open() }
    }

    /// 离开这个世界也算正常离开，除非又打开了一个。
    deinit {
        Task { @MainActor in
            guard LushGate.shared.current == nil else { return }
            LushGate.shared.running(false)
            RefreshRate.shared.stop()
        }
    }

    /// 内存不够：马上撤掉，退回旧画面；这次打开 App 期间不再用。
    @objc private func memoryIsLow() {
        LushGate.shared.giveUp("系统说内存不够，已经换回旧画面")
        close()
    }

    /// 全部撤掉，变回原来的样子。
    func close() {
        guard !isOver else { return }
        isOver = true
        isReady = false
        thinning = nil
        RefreshRate.shared.stop()
        world?.lushWatch.canWalk = false
        for bed in beds { bed.entity.removeFromParent() }
        beds = []
        field.removeFromParent()
        for (id, part) in parts {
            dye(part.entity, look: .plain)
            ink(part.entity, alive: 0, isAwake: world?.awakeIDs.contains(id) == true)
        }
        mist?.removeFromParent()
        mist = nil
        if let sea {
            sea.isEnabled = true
            dye(sea, look: .plain)
        }
        showRings(true)
        parts = [:]
        air = nil
        LushGate.shared.running(false)
    }

    /// 在后台读文件、种好，再一块一块放进画面，打开世界不用等它。
    private func open() async {
        guard let world else { return }
        let folder = world.pack.folder, plan = self.plan, level = built, wide = LushPlenty.of(built).clouds
        let kit = await Task.detached(priority: .utility) { () -> (raw: LushAir.Raw, sprigs: [LushSprig])? in
            guard let bin = try? Data(contentsOf: folder.appendingPathComponent("lush.bin")), bin.count > plan.shorePixels * plan.shorePixels,
                  let clouds = LushAir.clouds(folder.appendingPathComponent("lush-clouds.jpg"), wide: wide) else { return nil }
            let shore = [UInt8](bin.prefix(plan.shorePixels * plan.shorePixels))
            guard let ground = LushAir.ground(folder.appendingPathComponent("lush-ground.png"), shore: shore, side: plan.shorePixels) else { return nil }
            return (LushAir.Raw(clouds: clouds, wide: wide, shore: ground.bytes, side: ground.side), LushSprig.grow(plan, bin: bin, level: level))
        }.value
        guard !isOver, let kit, let air = LushAir(kit.raw) else {
            Self.log.error("新画面的文件读不出来，用旧画面")
            close()
            return
        }
        await Self.warmUp()
        guard !isOver else { return }
        self.air = air
        readSky()
        tell()
        for element in world.pack.elements {
            guard let entity = world.entities[element.id] else { continue }
            let look: Look = element.id == plan.sky ? .sky : plan.water.contains(element.id) ? .water : plan.isGround(element.id) ? .ground : .alive
            guard dye(entity, look: look, grain: plan.grain(of: element.id, isActor: element.kind == .actor)) else { continue }
            parts[element.id] = Part(entity: entity, look: look, countsForSky: element.kind != .actor)
        }
        if let name = plan.sea, let found = world.root.findEntity(named: name) {
            if plenty.isRich, !Demo.isSolidSea, let parent = found.parent {
                let copy = found.clone(recursive: true)
                copy.isEnabled = false
                parent.addChild(copy)
                if Self.smooth(copy, in: world.root), dye(copy, look: .mist) {
                    Self.loosen(copy)
                    mist = copy
                    sea = found
                } else {
                    copy.removeFromParent()
                }
            }
            if mist == nil, dye(found, look: .sea) {
                Self.loosen(found)
                sea = found
            }
        }
        world.root.addChild(field)
        for sprig in kit.sprigs {
            guard !isOver else { return }
            if let bed = await plant(sprig) {
                guard !isOver else { return }
                beds.append(bed)
                field.addChild(bed.entity)
            }
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
        guard !isOver else { return }
        isReady = true
        world.lushWatch.canWalk = plan.walk != nil
        report()
    }

    /// 鼓起来以后会超出原来的外框。
    private static func loosen(_ entity: Entity) {
        models(entity) { model in
            guard var component = model.components[ModelComponent.self] else { return }
            component.boundsMargin = 1
            model.components.set(component)
        }
    }

    /// 读出一个模型的网，换成 root 里的坐标。读不出就是 nil。
    static func net(of model: Entity, in root: Entity) -> LushNet? {
        guard let contents = model.components[ModelComponent.self]?.mesh.contents else { return nil }
        var known: [String: MeshResource.Model] = [:]
        for one in contents.models { known[one.id] = one }
        let turn = model.transformMatrix(relativeTo: root)
        var net = LushNet()
        for place in contents.instances {
            guard let one = known[place.model] else { return nil }
            for part in one.parts {
                guard let normals = part.normals?.elements, let corners = part.triangleIndices?.elements else { return nil }
                let points = part.positions.elements, from = UInt32(net.points.count)
                guard points.count == normals.count else { return nil }
                let here = LushNet(points: points, normals: normals, corners: []).moved(by: turn * place.transform)
                net.points += here.points
                net.normals += here.normals
                net.corners += corners.map { $0 + from }
            }
        }
        return net.corners.isEmpty ? nil : net
    }

    /// 云海分细一次，中间的点顺着弧度鼓出去；同时把点换成 root 里的坐标（文件里是 Z 朝上，靠外层节点转正）。
    /// 每团云是没有底的半球，朝上几成记在贴图坐标里，lushMistSurface 靠它把底边化开。entity 要已经在场景里。
    private static func smooth(_ entity: Entity, in root: Entity) -> Bool {
        var all: [Entity] = []
        models(entity) { all.append($0) }
        guard all.count == 1, let model = all.first, var component = model.components[ModelComponent.self], component.materials.count == 1,
              let fine = net(of: model, in: root)?.rounder() else { return false }
        var plan = MeshDescriptor(name: "cloudsea")
        plan.positions = MeshBuffers.Positions(fine.points)
        plan.normals = MeshBuffers.Normals(fine.normals)
        plan.textureCoordinates = MeshBuffers.TextureCoordinates(fine.normals.map { SIMD2<Float>($0.y, 0) })
        plan.primitives = .triangles(fine.corners)
        guard let mesh = try? MeshResource.generate(from: [plan]) else { return false }
        component.mesh = mesh
        model.components.set(component)
        model.setTransformMatrix(matrix_identity_float4x4, relativeTo: root)
        return true
    }

    /// 水里的动物脚下原来有一张画着水波的薄片；新画面里由水面自己画，薄片先收起来。
    private func showRings(_ on: Bool) {
        func visit(_ entity: Entity) {
            if entity.name.hasPrefix("shadow_") {
                entity.isEnabled = on
                return
            }
            for child in entity.children { visit(child) }
        }
        for actor in world?.actors.values.filter({ $0.medium == .water }) ?? [] { visit(actor.entity) }
    }

    // MARK: 种下去

    private func plant(_ sprig: LushSprig) async -> Bed? {
        guard let air, let world, let paper = world.entities[sprig.paper].flatMap(Self.paper), let look = Self.template(.plant, geometry: Self.shaders[sprig.kind]) else { return nil }
        var plan = LowLevelMesh.Descriptor()
        plan.vertexCapacity = sprig.vertices.count
        plan.indexCapacity = sprig.indices.count
        plan.indexType = .uint32
        plan.vertexAttributes = [
            .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
            .init(semantic: .normal, format: .char4Normalized, layoutIndex: 0, offset: 12),
            .init(semantic: .color, format: .uchar4Normalized, layoutIndex: 0, offset: 16),
            .init(semantic: .uv0, format: .float2, layoutIndex: 0, offset: 20),
            .init(semantic: .uv1, format: .float2, layoutIndex: 0, offset: 28),
        ]
        plan.vertexLayouts = [.init(bufferIndex: 0, bufferOffset: 0, bufferStride: MemoryLayout<LushVertex>.stride)]
        guard let mesh = try? LowLevelMesh(descriptor: plan) else { return nil }
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { to in sprig.vertices.withUnsafeBytes { to.copyMemory(from: $0) } }
        mesh.withUnsafeMutableIndices { to in sprig.indices.withUnsafeBytes { to.copyMemory(from: $0) } }
        Self.show(sprig, on: mesh, share: LushPlenty.shown(sprig.kind, built: built, now: level))
        guard let resource = try? await MeshResource(from: mesh) else { return nil }
        var material = look
        material.baseColor = paper
        material.emissiveColor = CustomMaterial.EmissiveColor(color: .white, texture: LightVolume.current.map { CustomMaterial.Texture($0) })
        material.specular = CustomMaterial.Specular(scale: 0, texture: CustomMaterial.Texture(air.news))
        material.metallic = CustomMaterial.Metallic(scale: 0, texture: CustomMaterial.Texture(air.shore))
        material.custom.value = [0, plenty.isRich ? 1 : 0, LushPlenty.of(built).thick, Self.whole]
        material.faceCulling = .none
        var component = ModelComponent(mesh: resource, materials: [material])
        component.boundsMargin = 0.4                          // 点都在根上，画的时候才伸出去
        let entity = Entity()
        entity.name = "lush_\(sprig.kind.rawValue)_\(sprig.paper)"
        entity.components.set(component)
        entity.components.set(DynamicLightShadowComponent(castsShadow: false))   // 影子都是算好的，不再为它们多画一遍
        entity.isEnabled = false
        let tree = sprig.follow.flatMap { world.entities[$0] }
        // 叶子的位置是按树不晃时算的
        return Bed(sprig: sprig.bare, entity: entity, mesh: mesh, follow: tree.map { (tree: $0, back: world.still($0).inverse) })
    }

    private static let shaders: [LushKind: String] = [.grass: "lushGrassGeometry", .bloom: "lushBloomGeometry", .leaf: "lushLeafGeometry"]

    private static func show(_ sprig: LushSprig, on mesh: LowLevelMesh, share: Float) {
        mesh.parts.replaceAll([LowLevelMesh.Part(indexOffset: 0, indexCount: sprig.indexCount(share: share), topology: .triangle, materialIndex: 0,
                                                 bounds: BoundingBox(min: sprig.low, max: sprig.high))])
    }

    // MARK: 材质

    private static var templates: [String: CustomMaterial] = [:]

    /// 先在后台把每种画法编译好，画面不会顿一下。退回旧画面用的那种也备着，内存不够时不用再编译。
    private static func warmUp() async {
        guard let library else { return }
        let all: [(Look, String?)] = [(.plain, nil), (.alive, nil), (.ground, nil), (.water, nil), (.sky, nil), (.sea, "lushSeaGeometry"), (.mist, "lushMistGeometry")] + shaders.values.map { (.plant, $0) }
        for (look, geometry) in all where templates[look.rawValue + (geometry ?? "")] == nil {
            var plan = CustomMaterial.Program.Descriptor()
            plan.lightingModel = .unlit
            if look == .mist { plan.blendMode = .alpha }
            let modifier = geometry.map { CustomMaterial.GeometryModifier(named: $0, in: library) }
            guard let program = try? await CustomMaterial.Program(surfaceShader: .init(named: look.rawValue, in: library), geometryModifier: modifier, descriptor: plan) else { continue }
            templates[look.rawValue + (geometry ?? "")] = look == .mist ? seeThrough(CustomMaterial(program: program)) : CustomMaterial(program: program)
        }
    }

    /// 半透明，不挡后面的。
    private static func seeThrough(_ material: CustomMaterial) -> CustomMaterial {
        var m = material
        m.blending = .transparent(opacity: .init(scale: 1, texture: nil))
        m.writesDepth = false
        return m
    }

    /// 每种画法只编译一次，之后都是复制。
    private static func template(_ look: Look, geometry: String? = nil) -> CustomMaterial? {
        let key = look.rawValue + (geometry ?? "")
        if let known = templates[key] { return known }
        guard let library else { return nil }
        let modifier = geometry.map { CustomMaterial.GeometryModifier(named: $0, in: library) }
        guard let made = try? CustomMaterial(surfaceShader: .init(named: look.rawValue, in: library), geometryModifier: modifier, lightingModel: .unlit) else { return nil }
        let ready = look == .mist ? seeThrough(made) : made
        templates[key] = ready
        return ready
    }

    private static func models(_ entity: Entity, _ body: (Entity) -> Void) {
        if entity.name.hasPrefix("shadow_") { return }
        if entity.components.has(ModelComponent.self) { body(entity) }
        for child in entity.children { models(child, body) }
    }

    private static func change(_ entity: Entity, _ body: (inout CustomMaterial) -> Void) {
        models(entity) { model in
            guard var component = model.components[ModelComponent.self] else { return }
            component.materials = component.materials.map { old in
                guard var m = old as? CustomMaterial else { return old }
                body(&m)
                return m
            }
            model.components.set(component)
        }
    }

    /// 孩子那张纸：这个元素身上第一个可涂材质的贴图。
    private static func paper(of entity: Entity) -> CustomMaterial.BaseColor? {
        var found: CustomMaterial.BaseColor?
        models(entity) { model in
            for case let m as CustomMaterial in model.components[ModelComponent.self]?.materials ?? [] where found == nil && !Toon.isInk(m) && m.baseColor.texture != nil {
                found = m.baseColor
            }
        }
        return found
    }

    /// 换一种画法，颜色、贴图、安静的程度都照旧。返回有没有能换的。
    @discardableResult
    private func dye(_ entity: Entity, look: Look, grain: Float = 0) -> Bool {
        guard let fresh = Self.template(look, geometry: look == .sea ? "lushSeaGeometry" : look == .mist ? "lushMistGeometry" : nil) else { return false }
        var any = false
        Self.change(entity) { m in
            guard !Toon.isInk(m) else { return }
            var n = fresh
            n.baseColor = m.baseColor
            n.emissiveColor = m.emissiveColor
            n.custom = m.custom
            n.faceCulling = m.faceCulling
            if look != .plain, let air {
                n.roughness = CustomMaterial.Roughness(scale: 0, texture: CustomMaterial.Texture(air.clouds))
                n.metallic = CustomMaterial.Metallic(scale: grain, texture: CustomMaterial.Texture(look == .sky ? air.ink : air.shore))
                n.specular = CustomMaterial.Specular(scale: 0, texture: CustomMaterial.Texture(air.news))
                n.clearcoat = CustomMaterial.Clearcoat(scale: plenty.isRich ? 1 : 0, texture: nil)
            }
            m = n
            any = true
        }
        return any
    }

    /// 描边：活过来以后细一点、暖一点。没活的不动，由 World3D.hush 管。
    private func ink(_ entity: Entity, alive: Float, isAwake: Bool) {
        guard isAwake else { return }
        Self.change(entity) { m in
            guard Toon.isInk(m), m.custom.value.y == 0 else { return }
            m.custom.value.x = Self.line.x + (Self.line.y - Self.line.x) * alive
            m.custom.value.z = alive
        }
    }

    // MARK: World3D 里发生了什么

    /// 她在天空上涂了哪里。没涂过、擦干净了就是没有。
    private func readSky() {
        guard let air, let world, let sky = plan.sky, let painted = world.skyCells, let folder = world.pack.element(sky)?.sheet,
              let image = UIImage(contentsOfFile: world.pack.url(folder + "/base.png").path)?.cgImage, let base = SoftPaint.cells(of: image) else { return }
        air.dye(LushSkyInk(painted: painted, base: base))
    }

    /// 换了贴图：草、花、叶跟着换。
    func repaint(_ id: String) {
        if id == plan.sky { readSky() }
        guard let paper = world?.entities[id].flatMap(Self.paper) else { return }
        for bed in beds where bed.sprig.paper == id { Self.change(bed.entity) { $0.baseColor = paper } }
    }

    /// 安静、醒目变了：描边被重新设过，再细一次。
    func dress(_ id: String) {
        guard let part = parts[id] else { return }
        ink(part.entity, alive: part.shown, isAwake: world?.awakeIDs.contains(id) == true)
    }

    // MARK: 每帧

    func update(dt: Float) {
        guard !isOver, let world, air != nil else { return }
        // 减弱动态效果：草和水都停着，也不慢慢长，直接是长好的样子
        let isCalm = UIAccessibility.isReduceMotionEnabled
        if let frozen { clock = frozen } else if !isCalm { clock += min(dt, 0.1) }
        opened = isCalm ? 1 : min(1, opened + dt / 1.5)
        tell()
        var done: Float = 0, all: Float = 0, isGrowing = opened < 1
        for id in Array(parts.keys) {
            guard var part = parts[id] else { continue }
            let isAwake = world.awakeIDs.contains(id)
            // 种好了再一起长出来
            if isReady { part.t = min(1, max(0, part.t + (isCalm ? 1 : dt) * (isAwake ? 1 : -3) / Self.grow)) }
            let v = part.t * part.t * (3 - 2 * part.t)
            if v != part.shown { isGrowing = true }
            if part.countsForSky {
                all += 1
                done += v
            }
            if v != part.shown {
                part.shown = v
                if part.look != .sky { Self.change(part.entity) { if !Toon.isInk($0) { $0.roughness.scale = v } } }
                ink(part.entity, alive: v, isAwake: isAwake)
                for bed in beds where bed.sprig.paper == id {
                    bed.entity.isEnabled = v > 0
                    Self.change(bed.entity) { $0.custom.value.x = v }
                }
            }
            let changed = part.look == .water && part.shown != parts[id]?.shown
            parts[id] = part
            if changed { showRings(parts.values.contains { $0.look == .water && $0.shown < 0.5 }) }
        }
        // 天空跟着涂好的多少慢慢亮起来：涂到六成就全活了
        let life = min(1, done / max(all, 1) / 0.6)
        if life != self.life {
            self.life = life
            let sky = plan.sky.flatMap { parts[$0]?.entity }
            for entity in [sky, mist ?? sea].compactMap({ $0 }) {
                Self.change(entity) { $0.roughness.scale = life }
            }
            if let mist {
                mist.isEnabled = life > 0
                sea?.isEnabled = life < 0.98
            }
        }
        for i in beds.indices {
            guard let follow = beds[i].follow, beds[i].entity.isEnabled else { continue }
            let now = follow.tree.transformMatrix(relativeTo: nil) * follow.back
            if now != beds[i].last {
                beds[i].last = now
                beds[i].entity.setTransformMatrix(now, relativeTo: nil)
            }
        }
        guard isReady else { return }
        thin(dt)
        // 云端的模拟器很慢，截图和录像不降档，不然录到一半草就没了；真机照常
        if isGrowing || thinning != nil || world.isBusy { pace.unsettle() }
        if pace.tick(dt, target: RefreshRate.shared.target, level: level), Demo.screen == nil { slowDown() }
        if let recent = pace.recent, logged.map({ $0 != recent }) ?? true {
            logged = recent
            report()
        }
    }

    private func tell() {
        guard let world, let air else { return }
        let animals = world.actors.keys.sorted().prefix(LushAir.animals).compactMap { world.actors[$0] }
        air.tell(animals: animals.map { (at: $0.entity.position, radius: max($0.wide / 2, 0.06), height: $0.height, swims: $0.medium == .water) },
                 eye: world.camera.position(relativeTo: nil), clock: clock, opened: opened * opened * (3 - 2 * opened))
    }

    /// 现在慢不算数，重新等平稳了再量。
    func unsettle() { pace.unsettle() }

    /// 太卡：降一档。要少画的先慢慢缩短，缩没了才真的不画；半透明的云也慢慢换回不透明的。
    private func slowDown() {
        guard let next = level.lower else { return }
        let wasRich = plenty.isRich
        level = next
        var from: [LushKind: Float] = [:], to: [LushKind: Float] = [:]
        for kind in [LushKind.grass, .bloom, .leaf] {
            let share = LushPlenty.shown(kind, built: built, now: next)
            from[kind] = keep[kind] ?? Self.whole
            to[kind] = share >= 1 ? Self.whole : share
        }
        thinning = (from, to, 0)
        if wasRich, !plenty.isRich, mist != nil, let sea {
            // 先在底下铺好不透明的
            sea.isEnabled = true
            if dye(sea, look: .sea) {
                Self.loosen(sea)
                Self.change(sea) { $0.roughness.scale = life }
            }
        }
        report()
    }

    private func thin(_ dt: Float) {
        guard var now = thinning else { return }
        now.done = min(1, now.done + dt / Self.thinTime)
        thinning = now
        for kind in now.to.keys { keep[kind] = now.from[kind]! + (now.to[kind]! - now.from[kind]!) * now.done }
        for bed in beds {
            let left = keep[bed.sprig.kind] ?? Self.whole
            Self.change(bed.entity) { $0.custom.value.w = left }
        }
        let isRich = plenty.isRich
        if !isRich, let mist { Self.change(mist) { $0.roughness.scale = life * (1 - now.done) } }
        guard now.done >= 1 else { return }
        // 收完了：真的少画
        thinning = nil
        if level == .skyOnly {
            for bed in beds { bed.entity.removeFromParent() }
            beds = []
        }
        for bed in beds {
            Self.show(bed.sprig, on: bed.mesh, share: LushPlenty.shown(bed.sprig.kind, built: built, now: level))
            Self.change(bed.entity) { $0.custom.value.y = isRich ? 1 : 0 }
        }
        if !isRich, let mist {
            mist.removeFromParent()
            self.mist = nil
        }
        for part in parts.values { Self.change(part.entity) { if !Toon.isInk($0) { $0.clearcoat.scale = isRich ? 1 : 0 } } }
        report()
    }

    /// 记一笔：机型、档位、帧率、内存。家长页看得到；加启动参数 -lushLog YES 时每 5 秒写进日志。
    private func report() {
        let share = beds.reduce(0) { $0 + $1.sprig.indexCount(share: LushPlenty.shown($1.sprig.kind, built: built, now: level)) / 3 }
        let speed = pace.recent.map { String(format: "平均每秒 %.0f 帧，最慢 %.0f 帧", $0.average, $0.worst) } ?? "刚打开"
        let line = "\(LushGate.machine)，\(level.name)档，\(speed)，内存 \(LushGate.megabytes()) MB，草花叶 \(share / 1000) 千个三角形"
        LushGate.shared.report = line
        if UserDefaults.standard.bool(forKey: "lushLog") { Self.log.notice("\(line, privacy: .public)") }
    }
}

/// 现在屏幕该有每秒几帧。省电、太热时系统会调低，拿它当标准，才不会把「上限变低」当成「画得慢」。
@MainActor
final class RefreshRate: NSObject {
    static let shared = RefreshRate()
    private var link: CADisplayLink?
    private var system: Float = 60

    /// 最高按 60 算；低电量模式按 30 算。
    var target: Float { min(system, ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60) }

    func start() {
        guard link == nil else { return }
        let new = CADisplayLink(target: self, selector: #selector(step))
        new.add(to: .main, forMode: .common)
        link = new
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let gap = link.targetTimestamp - link.timestamp
        if gap > 0.004, gap < 0.2 { system = Float(1 / gap) }
    }
}

/// 界面要知道的：能不能走进草里看。
@MainActor
@Observable
final class LushWatch { var canWalk = false }

/// 整个 App 共用一个：新画面这次能不能开、这台机器是哪一档。
@MainActor
final class LushGate {
    static let shared = LushGate()
    private let store = LushSwitch(defaults: .standard)
    private var isBlocked: Bool
    private var isRunning = false
    /// 正在用新画面的那个世界。
    weak var current: Lush?
    /// 最近一次的情况，给家长页看。
    var report: String?
    let level: LushLevel

    private init() {
        // 演示和测试会被直接关掉，不算出事
        let crashed = store.crashedLastTime() && !Demo.isOn
        isBlocked = crashed
        if crashed { report = "上次没有正常退出，这次先用旧画面；下次打开会再试" }
        // 启动参数 -lushLevel 0~4 可以指定一档，对比用；云端截图总是最高档，模拟器再慢也不降
        if Demo.isShot {
            level = .top
        } else if let forced = UserDefaults.standard.string(forKey: "lushLevel").flatMap({ Int($0) }).flatMap(LushLevel.init(rawValue:)) {
            level = forced
        } else {
            level = LushLevel.fit(memory: ProcessInfo.processInfo.physicalMemory, chip: Self.chip)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leave), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(leave), name: UIApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(comeBack), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    var isOpen: Bool { store.isWanted && !isBlocked && !Demo.isTesting }

    func giveUp(_ why: String) {
        isBlocked = true
        report = why
    }

    func running(_ on: Bool) {
        isRunning = on
        store.running(on)
    }

    @objc private func leave() {
        store.running(false)
        current?.unsettle()
    }
    @objc private func comeBack() {
        if isRunning { store.running(true) }
        current?.unsettle()
    }

    /// 苹果显卡第几代；认不出来当最老的。
    private static var chip: Int {
        guard let device = MTLCreateSystemDefaultDevice() else { return 0 }
        let all: [(MTLGPUFamily, Int)] = [(.apple9, 9), (.apple8, 8), (.apple7, 7), (.apple6, 6), (.apple5, 5)]
        return all.first { device.supportsFamily($0.0) }?.1 ?? 4
    }

    /// 机型代号，例如 iPad16,8。
    static let machine: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    /// 这个 App 现在占多少内存。
    static func megabytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let size = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: size) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}

extension World3D {
    /// 家长开关了「森林新画面」：马上换。
    func refreshLush() {
        if LushGate.shared.isOpen {
            if lush == nil { lush = Lush.make(for: self) }
        } else {
            lush?.close()
            lush = nil
        }
    }

    /// 走进草里看：镜头放低，前面是草，中间是小动物，后面是房子和天。点「看整个世界」回来。
    func walkIn() {
        guard let view = lush?.walk else { return }
        wander(to: view.pose)
    }
}
