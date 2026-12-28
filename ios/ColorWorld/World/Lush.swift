import Metal
import Observation
import RealityKit
import UIKit
import os

/// 实景：涂好的草地长草开小花，树冠长叶子，水起波纹映着天，天上有大朵的云。
/// 颜色全部从孩子的画上取，改了颜色马上跟着变；没涂的地方还是干净的奶白色。
/// 只加东西：点选、涂色、镜头、动物走路都不变。关掉时什么都不加载，和以前一模一样。
/// 长在哪在 lush.json / lush.bin（LushMesh.swift），怎么画在 Lush.metal，分档和降档在 LushRules.swift。
@MainActor
final class Lush {
    private enum Look: String {
        case plain = "toonSurface", alive = "lushSurface", ground = "lushGroundSurface", water = "lushWaterSurface", sky = "lushSkySurface", sea = "lushSeaSurface", mist = "lushMistSurface", plant = "lushPlantSurface"
        /// 带纹路的、带纹路的沙地、软云、带纹路坐标的模型的描边（网格都换过，见 LushForm.swift）。
        case skin = "lushSkinSurface", soil = "lushSoilSurface", soft = "lushSoftSurface", ink = "inkSurface"
        /// 动物的毛、毛底下的皮肤、眼珠（CoatShared.h），新画面、旧画面各一种。
        case fur = "lushFurSurface", eye = "lushEyeSurface", plainFur = "toonFurSurface", plainEye = "toonEyeSurface", pelt = "lushPeltSurface", plainPelt = "toonPeltSurface"

        /// 平常配哪种顶点着色。
        var geometry: String? {
            switch self {
            case .sea: return "lushSeaGeometry"
            case .mist: return "lushMistGeometry"
            case .skin, .soil: return "lushSkinGeometry"
            case .soft: return "lushSoftGeometry"
            case .ink: return "lushSkinInkGeometry"
            case .pelt, .plainPelt: return Toon.Coat.pelt.geometry
            case .fur, .plainFur: return Toon.Coat.fur.geometry
            case .eye, .plainEye: return Toon.Coat.eye.geometry
            default: return nil
            }
        }
        var isSeeThrough: Bool { self == .mist || self == .soft }

        /// 同一只动物身上，毛和眼珠用自己的画法。
        func on(_ coat: Toon.Coat) -> Look {
            switch coat {
            case .pelt: return self == .plain ? .plainPelt : .pelt
            case .fur: return self == .plain ? .plainFur : .fur
            case .eye: return self == .plain ? .plainEye : .eye
            }
        }
    }

    /// 一个能活过来的元素，t 是活过来几成（按时间走）；line 是描边变细变暖几成，画了一半的也变。
    private struct Part {
        let entity: Entity
        let look: Look
        let countsForSky: Bool
        /// 日月星和云活过来以后没有描边；软云是另外套的一朵。
        let losesLine: Bool
        var soft: Entity?
        var t: Float = 0, shown: Float = 0
        var lineT: Float = 0, line: Float = 0
    }

    /// 不是元素的东西：吃的、乌云、门。用同一套画法。
    private struct Prop {
        weak var entity: Entity?
        var t: Float
        let grain: Float
        /// 旧画面里没有描边的：线从没有慢慢长出来，关掉时再收没。
        let isBare: Bool
        var shown: Float = -1
        var isDyed = false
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
    private var props: [Prop] = []
    /// 刚换过画的：换了几秒，一共换几秒。
    private var fades: [String: (time: Float, span: Float)] = [:]
    /// 完整画法几成：降档时从 1 慢慢到 0。
    private var rich: Float
    /// 家长关掉了：正在一点点收回去，收完才撤。
    private var isLeaving = false
    /// 不透明的云海能不能往里收没。
    private var seaSinks = false
    /// 小动物脚下的影子片现在几成。
    private var shade: [ObjectIdentifier: Float] = [:]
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
    private var thinning: (from: [LushKind: Float], to: [LushKind: Float], rich: (from: Float, to: Float), done: Float)?
    private var keep: [LushKind: Float] = [:]
    private static let whole: Float = 1.15, thinTime: Float = 1.5
    private var logged: (average: Float, worst: Float)?
    private var isReady = false, isOver = false
    /// 画过几帧了，见 rehearse。
    private var frames = 0
    /// 都长好以后：过了几秒，连着几帧不卡。
    private var steady: (time: Double, frames: Int) = (0, 0)
    private let began = Date()
    /// 全换好、长好，绘制程序也编完了：可以给孩子看了。
    var isSettled: Bool { isOver || LushWait.isSettled(time: steady.time, frames: steady.frames, isFirst: !Self.rehearsed.contains(settling)) }
    private var settling: String { "\(world?.pack.id ?? "") \(built) settled" }
    /// 揭开时叫一次：编好的一直留着，下次不用再等那么久；用了多久也记一笔，家长页看得到。
    func revealed() {
        guard isReady, !isOver else { return }
        if isSettled { for part in ["things", "plants", "settled"] { Self.rehearsed.insert("\(world?.pack.id ?? "") \(built) \(part)") } }
        took = Date().timeIntervalSince(began)
        report()
        prepareOld(after: 6)
    }
    private var took: Double?
    /// 截图用：风和水停在这一刻。
    var frozen: Float?
    /// 种好了，活过来的也都长完了。
    var isGrown: Bool { isReady && life >= 1 && fades.isEmpty && ripple == nil && parts.allSatisfy { world?.awakeIDs.contains($0.key) != true || $0.value.t >= 1 } }
    var walk: LushPlan.View? { plan.walk }
    func view(_ name: String) -> LushPlan.View? { name == "walk" ? plan.walk : plan.demoViews?[name] }

    private static let grow: Float = 1.8
    /// 描边变细、道具换画法用几秒；关掉整个新画面用几秒；减弱动态效果时什么都不长，只用这么久淡过去。
    private static let brief: Float = 0.5, leave: Float = 1.5, calm: Float = 0.4
    /// 新画面里小动物脚下的影子淡一点。
    private static let paleShade: Float = 0.6
    private static let log = Logger(subsystem: "com.colorworld.app", category: "lush")
    private static let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary()

    // MARK: 开和关

    /// 这个世界有新画面、家长没关、上次没出事，才有；否则是 nil，一点新东西都不加载。
    static func make(for world: World3D) -> Lush? {
        LushGate.shared.running(false)
        LushGate.shared.memory.enter()
        guard LushGate.shared.isOpen, let plan = LushPlan.load(world.pack.model("lush.json", isFine: world.isFine)) else { return nil }
        return Lush(world: world, plan: plan)
    }

    private init(world: World3D, plan: LushPlan) {
        self.world = world
        self.plan = plan
        built = LushGate.shared.level
        level = built
        rich = LushPlenty.of(built).isRich ? 1 : 0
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

    /// 内存不够：马上撤掉，退回旧画面。以后还用不用，见 LushMemory。
    @objc private func memoryIsLow() {
        guard !isOver else { return }
        LushGate.shared.memory.warn()
        LushGate.shared.report = LushGate.shared.memory.isDone ? "系统两次说内存不够，这次先用旧画面；下次打开 App 会再试" : "系统说内存不够，先换回旧画面；重新进世界会再试"
        close()
    }

    /// 家长关掉了：草收回去、颜色慢慢变回来，都收完再撤。还没打开好就直接撤。
    func retire() {
        guard !isOver, isReady else { return close() }
        isLeaving = true
        prepareOld(after: 0)
        world?.lushWatch.canWalk = false
    }

    /// 还没收完又打开了：从现在的样子长回来。
    func stay() {
        guard isLeaving else { return }
        isLeaving = false
        world?.lushWatch.canWalk = plan.walk != nil
    }

    /// 全部撤掉，变回原来的样子。内存不够时直接叫它，来不及慢慢收。
    func close() {
        guard !isOver else { return }
        isOver = true
        isReady = false
        // 正在化的马上化完；正在晕开的带着旧画一起换回旧画面，接着晕
        for id in fades.keys { if let entity = parts[id]?.entity { Self.blend(entity, old: 0) } }
        thinning = nil
        RefreshRate.shared.stop()
        world?.lushWatch.canWalk = false
        for bed in beds { bed.entity.removeFromParent() }
        beds = []
        field.removeFromParent()
        for (id, part) in parts {
            part.soft?.removeFromParent()
            dye(part.entity, look: .plain)
            var bare = part
            (bare.shown, bare.line) = (0, 0)
            sink(bare)
            ink(bare, soft: world?.softness(of: id) ?? 0)
        }
        for prop in props {
            guard let entity = prop.entity else { continue }
            dye(entity, look: .plain)
            Self.line(entity, LushMix.line(soft: 0, warm: 0, gone: prop.isBare ? 1 : 0))
        }
        props = []
        fades = [:]
        mist?.removeFromParent()
        mist = nil
        if let sea {
            sea.isEnabled = true
            dye(sea, look: .plain)
        }
        showShade(to: 1)
        parts = [:]
        air = nil
        if world?.lush === self { world?.lush = nil }
        world?.showRipple()
        LushGate.shared.running(false)
    }

    /// 在后台读文件、种好，再一块一块放进画面，打开世界不用等它。
    private func open() async {
        guard let world else { return }
        let folder = world.pack.folder, seeds = world.pack.model("lush.bin", isFine: world.isFine), marks = world.pack.model("lush-form.bin", isFine: world.isFine), plan = self.plan, garden = world.pack.garden, level = built, wide = LushPlenty.of(built).clouds
        let kit = await Task.detached(priority: .utility) { () -> (raw: LushAir.Raw, sprigs: [LushSprig], form: Data?)? in
            guard let bin = try? Data(contentsOf: seeds), bin.count > plan.shorePixels * plan.shorePixels,
                  let clouds = LushAir.clouds(folder.appendingPathComponent("lush-clouds.jpg"), wide: wide) else { return nil }
            let shore = [UInt8](bin.prefix(plan.shorePixels * plan.shorePixels))
            guard let ground = LushAir.ground(folder.appendingPathComponent("lush-ground.png"), shore: shore, side: plan.shorePixels) else { return nil }
            return (LushAir.Raw(clouds: clouds, wide: wide, shore: ground.bytes, side: ground.side), LushSprig.grow(plan, bin: bin, level: level, around: garden),
                    try? Data(contentsOf: marks))
        }.value
        guard !isOver, let kit, let air = LushAir(kit.raw) else {
            Self.log.error("新画面的文件读不出来，用旧画面")
            close()
            return
        }
        await Self.warmUp()
        guard !isOver else { return }
        // 云海半透明的那份要从原来的网格分细，得赶在换网格前面
        let copy = makeMist()
        var softs: [String: Entity] = [:]
        if let form = kit.form { softs = await reform(with: form) }
        guard !isOver else { return }
        // 摆样子要用到 air，但还不能让每帧的 update 看见它：颜色得等真的换了材质才开始变
        self.air = air
        let stand = self.stand(softs: softs, mist: copy)
        self.air = nil
        await rehearse(stand, as: "things")
        guard !isOver else { return }
        self.air = air
        readSky()
        tell()
        for element in world.pack.elements {
            guard let entity = world.entities[element.id] else { continue }
            let isFormed = world.lushKept.formed.contains(element.id), grain = plan.grain(of: element.id, isActor: element.kind == .actor)
            let look = self.look(of: element.id)
            guard dye(entity, look: look, grain: grain) else { continue }
            var part = Part(entity: entity, look: look, countsForSky: element.kind != .actor, losesLine: isFormed && (plan.nets?[element.id] != nil || softs[element.id] != nil))
            if let soft = softs[element.id] {
                dyeInk(entity)
                wrap(entity, with: soft)
                part.soft = soft
            }
            parts[element.id] = part
        }
        if let name = plan.sea, let found = world.root.findEntity(named: name) {
            if let copy, let parent = found.parent {
                parent.addChild(copy)
                copy.setTransformMatrix(matrix_identity_float4x4, relativeTo: world.root)
                if dye(copy, look: .mist) {
                    Self.loosen(copy)
                    mist = copy
                } else {
                    copy.removeFromParent()
                }
            }
            seaSinks = mist != nil && world.lushKept.formed.contains(name)
            if dye(found, look: .sea, geometry: seaSinks ? "lushSeaSinkGeometry" : nil) {
                Self.loosen(found)
                sea = found
            }
        }
        dressProps()
        world.root.addChild(field)
        for sprig in kit.sprigs {
            guard !isOver else { return }
            if let bed = await plant(sprig) {
                guard !isOver else { return }
                beds.append(bed)
                // 做网格的这一会儿，她可能换了颜色：再取一次
                if let paper = world.entities[sprig.paper].flatMap(Self.paper) { Self.change(bed.entity) { $0.baseColor = paper } }
                field.addChild(bed.entity)
            }
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
        guard !isOver else { return }
        let plants = Entity()
        for bed in beds { Self.double(bed.entity, into: plants) }
        await rehearse(plants, as: "plants")
        guard !isOver else { return }
        isReady = true
        world.lushWatch.canWalk = plan.walk != nil
        report()
    }

    private func look(of id: String) -> Look {
        let isFormed = world?.lushKept.formed.contains(id) == true
        if id == plan.sky { return .sky }
        if plan.water.contains(id) { return .water }
        if plan.isGround(id) { return isFormed ? .soil : .ground }
        return isFormed ? .skin : .alive
    }

    // MARK: 换材质以前先预演

    /// 一种材质第一次画某种网格时，系统要现编译绘制程序，编好以前干脆不画：满屏一起换，就会闪一下只剩描边的棕色影子。
    /// 所以先把同样的网格和材质缩到不足一个像素，在镜头前画一会儿，编好了再真的换。
    /// 编好的一直留到 App 关掉，同一个世界同一档只预演一次。
    private func rehearse(_ stand: Entity, as part: String) async {
        // 还盖着加载画面，孩子看不到：直接换上，编好了再揭开（isSettled）
        guard let world, world.isShown, !stand.children.isEmpty else { return }
        let key = "\(world.pack.id) \(built) \(part)"
        guard !Self.rehearsed.contains(key) else { return }
        stand.name = "shadow_rehearsal"
        stand.scale = SIMD3(repeating: 0.0001)
        stand.position = [0, 0, -4]
        world.camera.addChild(stand)
        let start = Date(), from = frames
        while !isOver {
            let past = Date().timeIntervalSince(start)
            if past >= Self.rehearsal.least, frames - from >= Self.rehearsal.frames {
                Self.rehearsed.insert(key)
                break
            }
            if past >= Self.rehearsal.most { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        stand.removeFromParent()
    }
    private static var rehearsed: Set<String> = []
    /// 至少画这么多秒、这么多帧；画面停着时也不会一直等。
    private static let rehearsal: (least: Double, frames: Int, most: Double) = (1.5, 24, 5)

    /// 把 entity 里的每个模型照样子摆一份到 stand 里，只有网格和材质。without 里的不摆。
    private static func double(_ entity: Entity, into stand: Entity, without: [Entity] = []) {
        models(entity) { model in
            guard !without.contains(where: { $0 === model }), let component = model.components[ModelComponent.self] else { return }
            let copy = Entity()
            copy.components.set(component)
            stand.addChild(copy)
        }
    }

    /// 换回旧画面也要先预演：这次进来没用旧画面画过，直接换会满屏闪成棕色影子。
    /// 揭开几秒后在后台做好备着，家长关掉、内存不够时都不用现编。
    private func readyOld() async {
        guard let world, !isOver else { return }
        let stand = Entity()
        // 软云和水雾挂在元素身上，旧画面里没有它们，close 会先摘掉；软云的材质没设过 faceCulling，一读就闪退
        var extra = parts.values.compactMap(\.soft)
        if let mist { extra.append(mist) }
        func add(_ entity: Entity) {
            let one = Entity()
            Self.double(entity, into: one, without: extra)
            dye(one, look: .plain)
            stand.addChild(one)
        }
        for element in world.pack.elements { if let part = parts[element.id] { add(part.entity) } }
        for prop in props { if let entity = prop.entity { add(entity) } }
        if let sea { add(sea) }
        await rehearse(stand, as: "old")
    }
    private var oldTask: Task<Void, Never>?
    /// 旧画面预演完了没有；没做完先不撤。
    private var hasOld = false

    private func prepareOld(after seconds: Double) {
        guard oldTask == nil else { return }
        oldTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await self?.readyOld()
            self?.hasOld = true
        }
    }

    /// 接下来要换材质的每一样，都换好了摆一份。
    private func stand(softs: [String: Entity], mist: Entity?) -> Entity {
        let stand = Entity()
        guard let world else { return stand }
        func add(_ entity: Entity, _ change: (Entity) -> Void) {
            let one = Entity()
            Self.double(entity, into: one)
            change(one)
            stand.addChild(one)
        }
        for element in world.pack.elements {
            guard let entity = world.entities[element.id] else { continue }
            add(entity) { one in
                dye(one, look: self.look(of: element.id))
                if softs[element.id] != nil { dyeInk(one) }
            }
            if let soft = softs[element.id] { add(soft) { _ in } }
        }
        if let mist { add(mist) { dye($0, look: .mist) } }
        if let name = plan.sea, let sea = world.root.findEntity(named: name) {
            let sinks = mist != nil && world.lushKept.formed.contains(name)
            add(sea) { dye($0, look: .sea, geometry: sinks ? "lushSeaSinkGeometry" : nil) }
        }
        return stand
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
    private static func smooth(_ entity: Entity, in root: Entity) -> MeshResource? {
        var all: [Entity] = []
        models(entity) { all.append($0) }
        guard all.count == 1, let model = all.first, model.components[ModelComponent.self]?.materials.count == 1,
              let fine = net(of: model, in: root)?.rounder() else { return nil }
        var plan = MeshDescriptor(name: "cloudsea")
        plan.positions = MeshBuffers.Positions(fine.points)
        plan.normals = MeshBuffers.Normals(fine.normals)
        plan.textureCoordinates = MeshBuffers.TextureCoordinates(fine.normals.map { SIMD2<Float>($0.y, 0) })
        plan.primitives = .triangles(fine.corners)
        return try? MeshResource.generate(from: [plan])
    }

    /// 半透明的那份云海，还没放进画面。慢的机器没有。
    private func makeMist() -> Entity? {
        guard plenty.isRich, !Demo.isSolidSea, let world, let name = plan.sea, let found = world.root.findEntity(named: name) else { return nil }
        if world.lushKept.mist == nil { world.lushKept.mist = Self.smooth(found, in: world.root) }
        guard let mesh = world.lushKept.mist else { return nil }
        var old: ModelComponent?
        Self.models(found) { old = old ?? $0.components[ModelComponent.self] }
        guard var component = old else { return nil }
        component.mesh = mesh
        let copy = Entity()
        copy.name = "lush_mist"
        copy.components.set(component)
        copy.isEnabled = false
        return copy
    }

    /// 把带纹路的、磨圆的网格换上去，做好软云。一个一个来，拼网格都在后台，换上去的样子和原来一样。
    private func reform(with bin: Data) async -> [String: Entity] {
        guard let world else { return [:] }
        var softs: [String: Entity] = [:]
        for id in Set((plan.skins ?? [:]).keys).union((plan.nets ?? [:]).keys).sorted() {
            if isOver { return [:] }
            if id.hasPrefix("soft_") {
                let name = String(id.dropFirst(5))
                if let entity = world.entities[name], let soft = await makeSoft(id, for: entity, bin: bin) { softs[name] = soft }
                continue
            }
            // 云海不是元素；不会往里收的机器不用换
            guard let entity = world.entities[id] ?? (id == plan.sea && plenty.isRich ? world.root.findEntity(named: id) : nil),
                  !world.lushKept.formed.contains(id) else { continue }
            _ = world.box(of: entity)      // 趁还是原来的网格先量好大小
            var all: [Entity] = []
            Self.models(entity) { all.append($0) }
            guard all.count == 1, let model = all.first, let old = model.components[ModelComponent.self] else { continue }
            let turn = world.still(entity) * model.transformMatrix(relativeTo: entity), inks = old.materials.indices.filter { (old.materials[$0] as? CustomMaterial).map(Toon.isInk) == true }
            let paint = old.materials.indices.first { !inks.contains($0) } ?? 0, net = plan.nets?[id], span = plan.skins?[id], pieces = net == nil ? Self.pieces(of: model) : nil
            let shape = await Task.detached(priority: .utility) { () -> LushForm.Shape? in
                if let net {
                    guard let all = LushForm.pieces(net, in: bin, paint: paint, ink: inks.first) else { return nil }
                    let back = turn.inverse
                    return LushForm.shape(all.map { $0.moved(by: back, isInk: $0.material == inks.first) }, turn: turn) { _ in LushForm.Mark(kind: LushForm.open, spot: .zero) }
                }
                guard let pieces, let marks = span.flatMap({ LushForm.marks($0, in: bin) }) else { return nil }
                return LushForm.shape(pieces, turn: turn) { LushForm.find($0, in: marks) }
            }.value
            guard let shape, shape.found > 0, let mesh = await Self.resource(shape), !isOver,
                  var component = model.components[ModelComponent.self] else { continue }
            component.mesh = mesh
            model.components.set(component)
            world.lushKept.formed.insert(id)
        }
        return softs
    }

    /// 套在硬云外面的软云，点是世界坐标（云不飘时）。
    private func makeSoft(_ name: String, for entity: Entity, bin: Data) async -> Entity? {
        guard let span = plan.nets?[name] else { return nil }
        let shape = await Task.detached(priority: .utility) { LushForm.pieces(span, in: bin, paint: 0, ink: nil).map { LushForm.shape($0, turn: matrix_identity_float4x4) { _ in nil } } }.value
        guard let shape, let mesh = await Self.resource(shape), let material = Self.template(.soft, geometry: Look.soft.geometry) else { return nil }
        let soft = Entity()
        soft.name = Self.softName
        var component = ModelComponent(mesh: mesh, materials: [material])
        component.boundsMargin = 0.6
        soft.components.set(component)
        soft.components.set(DynamicLightShadowComponent(castsShadow: false))
        soft.isEnabled = false
        return soft
    }
    private static let softName = "lush_soft"

    /// 软云跟着硬云飘，纸和安静的程度也和它一样。
    private func wrap(_ entity: Entity, with soft: Entity) {
        guard let world, let air else { return }
        var old: CustomMaterial?
        Self.models(entity) { model in
            for case let m as CustomMaterial in model.components[ModelComponent.self]?.materials ?? [] where old == nil && !Toon.isInk(m) { old = m }
        }
        guard let old else { return }
        Self.change(soft) { m in
            m.baseColor = old.baseColor
            m.emissiveColor = old.emissiveColor
            m.custom = old.custom
            m.roughness = CustomMaterial.Roughness(scale: 0, texture: CustomMaterial.Texture(air.clouds))
            m.metallic = old.metallic
            m.specular = old.specular
            m.clearcoat = old.clearcoat
        }
        entity.addChild(soft)
        soft.transform = Transform(matrix: world.still(entity).inverse)
    }

    private static func pale(_ open: Float) -> Float { 1 + (paleShade - 1) * open }
    /// 惊喜脚下的影子现在该几成浓，和小动物的一样。
    var footShade: Float { isOver ? 1 : Self.pale(Ease.smooth(opened)) }

    /// 小动物脚下的影子片：新画面里淡一点；水里的动物脚下画着水波的那张，水活过来以后由水面自己画，慢慢淡掉。
    private func showShade(to open: Float) {
        guard let world else { return }
        let dry = parts.values.filter { $0.look == .water }.map { 1 - $0.shown }.max() ?? 1
        let pale = isOver ? 1 : Self.pale(open)
        for actor in world.actors.values {
            let much = isOver ? 1 : actor.medium == .water ? pale * dry : pale, key = ObjectIdentifier(actor.entity)
            guard shade[key] != much || isOver else { continue }
            shade[key] = much
            func visit(_ entity: Entity) {
                if entity.name.hasPrefix("shadow_") {
                    entity.isEnabled = much > 0
                    if much < 1 { entity.components.set(OpacityComponent(opacity: much)) } else { entity.components.remove(OpacityComponent.self) }
                    return
                }
                for child in entity.children { visit(child) }
            }
            visit(actor.entity)
        }
    }

    // MARK: 吃的、乌云、门

    /// 现做的东西也用新画法。出现时自己会变大，所以直接是涂好的样子。
    func adopt(_ entity: Entity) { adopt(entity, grain: 0.3, isBare: false) }

    /// 会动的朋友、惊喜：纹路和花园里的小动物一样淡，看起来是一家的。
    func adoptFriend(_ entity: Entity, isBare: Bool = false) { adopt(entity, grain: plan.grain(of: "", isActor: true), isBare: isBare) }

    private func adopt(_ entity: Entity, grain: Float, isBare: Bool) {
        guard !isOver else { return }
        props.removeAll { $0.entity == nil || $0.entity === entity }
        props.append(Prop(entity: entity, t: air == nil || isBare ? 0 : 1, grain: grain, isBare: isBare))
        dressProps()
    }

    private func dressProps() {
        guard air != nil else { return }
        for i in props.indices where !props[i].isDyed {
            guard let entity = props[i].entity else { continue }
            dye(entity, look: .alive, grain: props[i].grain)
            props[i].isDyed = true
            show(&props[i])
        }
    }

    private func show(_ prop: inout Prop) {
        let v = Ease.smooth(prop.t)
        guard let entity = prop.entity, prop.isDyed, v != prop.shown else { return }
        prop.shown = v
        Self.change(entity) { if !Toon.isInk($0) { $0.roughness.scale = v } }
        let line = LushMix.line(soft: 0, warm: v, gone: prop.isBare ? 1 - v : 0)
        Self.line(entity, line)
    }

    /// 门的外框、星星、藤蔓换成卡通画法；门里的光（glow）保留原来会发光的材质。
    static func dressDoor(_ model: Entity) {
        for child in model.children {
            if child.name == "glow" { continue }
            if child.children.contains(where: { $0.name == "glow" }) || child.findEntity(named: "glow") != nil { dressDoor(child) } else { Toon.apply(to: child) }
        }
    }

    // MARK: 种下去

    private func plant(_ sprig: LushSprig) async -> Bed? {
        guard let air, let world, let paper = world.entities[sprig.paper].flatMap(Self.paper), let look = Self.template(.plant, geometry: Self.shaders[sprig.kind]) else { return nil }
        guard let mesh = Self.lowLevel(sprig.vertices, sprig.indices) else { return nil }
        Self.show(sprig, on: mesh, share: LushPlenty.shown(sprig.kind, built: built, now: level))
        guard let resource = try? await MeshResource(from: mesh) else { return nil }
        var material = look
        material.baseColor = paper
        material.emissiveColor = CustomMaterial.EmissiveColor(color: .white, texture: LightVolume.current.map { CustomMaterial.Texture($0) })
        material.specular = CustomMaterial.Specular(scale: 0, texture: CustomMaterial.Texture(air.news))
        material.metallic = CustomMaterial.Metallic(scale: 0, texture: CustomMaterial.Texture(air.shore))
        material.custom.value = [0, rich, LushPlenty.of(built).thick, Self.whole]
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
    /// 选小岛时就先编好；进世界时接着等同一次，不编两遍。
    static func warmUp() async {
        if warming == nil { warming = Task { await compile() } }
        await warming?.value
    }
    private static var warming: Task<Void, Never>?

    private static func compile() async {
        guard let library else { return }
        let usual: [Look] = [.plain, .alive, .ground, .water, .sky, .sea, .mist, .skin, .soil, .soft, .ink, .fur, .eye, .plainFur, .plainEye, .pelt, .plainPelt]
        var all: [(Look, String?)] = usual.map { ($0, $0.geometry) }
        all.append((.sea, "lushSeaSinkGeometry"))
        for name in shaders.values { all.append((.plant, name)) }
        for (look, geometry) in all where templates[look.rawValue + (geometry ?? "")] == nil {
            var plan = CustomMaterial.Program.Descriptor()
            plan.lightingModel = .unlit
            if look.isSeeThrough { plan.blendMode = .alpha }
            let modifier = geometry.map { CustomMaterial.GeometryModifier(named: $0, in: library) }
            guard let program = try? await CustomMaterial.Program(surfaceShader: .init(named: look.rawValue, in: library), geometryModifier: modifier, descriptor: plan) else { continue }
            templates[look.rawValue + (geometry ?? "")] = look.isSeeThrough ? seeThrough(CustomMaterial(program: program)) : CustomMaterial(program: program)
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
        let ready = look.isSeeThrough ? seeThrough(made) : made
        templates[key] = ready
        return ready
    }

    static func models(_ entity: Entity, _ body: (Entity) -> Void) {
        if entity.name.hasPrefix("shadow_") { return }
        if entity.components.has(ModelComponent.self) { body(entity) }
        for child in entity.children { models(child, body) }
    }

    static func change(_ entity: Entity, _ body: (inout CustomMaterial) -> Void) {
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
    static func paper(of entity: Entity) -> CustomMaterial.BaseColor? {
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
    private func dye(_ entity: Entity, look: Look, grain: Float = 0, geometry: String? = nil) -> Bool {
        guard let fresh = Self.template(look, geometry: geometry ?? look.geometry) else { return false }
        var any = false
        Self.change(entity) { m in
            guard !Toon.isInk(m) else { return }
            let coat = Toon.coat(of: m)
            guard var n = coat.map({ Self.template(look.on($0), geometry: look.on($0).geometry) }) ?? fresh else { return }
            n.clearcoatRoughness = CustomMaterial.ClearcoatRoughness(scale: coat?.rawValue ?? 0, texture: nil)
            n.baseColor = m.baseColor
            n.emissiveColor = m.emissiveColor
            n.custom = m.custom
            n.faceCulling = m.faceCulling
            if coat == .fur { n.opacityThreshold = m.opacityThreshold }      // 镂空，和身上穿着哪几类衣服
            if look != .plain, let air {
                n.roughness = CustomMaterial.Roughness(scale: 0, texture: CustomMaterial.Texture(air.clouds))
                n.metallic = CustomMaterial.Metallic(scale: grain, texture: CustomMaterial.Texture(look == .sky ? air.ink : air.shore))
                n.specular = CustomMaterial.Specular(scale: 0, texture: CustomMaterial.Texture(air.news))
                n.clearcoat = CustomMaterial.Clearcoat(scale: rich, texture: nil)
            } else {
                n.specular = CustomMaterial.Specular(scale: 0, texture: nil)
            }
            // 正在换画：旧的那张带过去，接着换
            if let old = m.clearcoat.texture {
                n.clearcoat.texture = old
                n.specular.scale = m.specular.scale
            }
            m = n
            any = true
        }
        return any
    }

    /// 云的描边要跟着硬云一起往里收，换一种顶点着色。
    private func dyeInk(_ entity: Entity) {
        guard let fresh = Self.template(.ink, geometry: Look.ink.geometry) else { return }
        Self.change(entity) { m in
            guard Toon.isInk(m) else { return }
            var n = fresh
            n.custom = m.custom
            n.emissiveColor = m.emissiveColor      // 几点了存在里面，夜里线也跟着暗
            n.faceCulling = m.faceCulling
            n.roughness = CustomMaterial.Roughness(scale: 0, texture: nil)
            n.clearcoat = CustomMaterial.Clearcoat(scale: rich, texture: nil)
            m = n
        }
    }

    static func line(_ entity: Entity, _ line: SIMD3<Float>) {
        change(entity) { m in
            guard Toon.isInk(m) else { return }
            m.custom.value = SIMD4<Float>(line, m.custom.value.w)
        }
    }

    /// 描边：活过来、画了几笔以后细一点、暖一点，日月星和云的收没。soft 是没涂时退到后面几成。
    private func ink(_ part: Part, soft: Float) {
        Self.line(part.entity, LushMix.line(soft: soft, warm: part.line, gone: part.losesLine ? part.shown : 0))
    }

    /// 活过来几成告诉每个材质。云的描边也要，它和硬云一起收。
    private func sink(_ part: Part) {
        Self.change(part.entity) { m in
            if part.look != .sky, part.soft != nil || !Toon.isInk(m) { m.roughness.scale = part.shown }
        }
        part.soft?.isEnabled = part.shown * rich > 0
    }

    // MARK: 旧画慢慢化成新画（画板的小预览也用）

    /// 换贴图前先把旧的留下来。isSpreading：新的从她下笔的地方晕开，不是整张一起化。
    static func keepOld(_ entity: Entity, paper: CustomMaterial.BaseColor?, isSpreading: Bool = false) {
        guard let old = paper?.texture else { return }
        change(entity) { m in
            guard !Toon.isInk(m) else { return }
            m.clearcoat.texture = old
            m.specular.scale = isSpreading ? 1 : 0.5
        }
    }

    /// 旧的还剩几成；0 是换完了，旧的那张也放掉。
    static func blend(_ entity: Entity, old: Float) {
        change(entity) { m in
            guard !Toon.isInk(m) else { return }
            m.specular.scale = old * 0.5      // 记号，见 ToonShared.h 的 toonMelt
            if old <= 0 { m.clearcoat.texture = nil }
        }
    }

    /// 复制一份给画板的小预览：硬云不收、没有软云，别的由着色器自己认出来（Lush.metal 的 onStage）。
    static func undress(_ entity: Entity) {
        for child in Array(entity.children) {
            if child.name == softName { child.removeFromParent() } else { undress(child) }
        }
        guard var component = entity.components[ModelComponent.self] else { return }
        component.materials = component.materials.map { old in
            guard var m = old as? CustomMaterial else { return old }
            m.roughness.scale = 0
            m.specular.scale = 0
            return m
        }
        entity.components.set(component)
    }

    // MARK: World3D 里发生了什么

    /// 她在天空上涂了哪里。没涂过、擦干净了就是没有。
    private func readSky(as ripple: Ripple? = nil) {
        guard let air, let world, let sky = plan.sky, let painted = world.skyCells, let folder = world.pack.element(sky)?.sheet,
              let image = UIImage(contentsOfFile: world.pack.url(folder + "/base.png").path)?.cgImage, let base = SoftPaint.cells(of: image) else { return }
        air.dye(LushSkyInk(painted: painted, base: base), as: ripple)
    }

    func paper(_ id: String) -> CustomMaterial.BaseColor? { parts[id].flatMap { Self.paper(of: $0.entity) } }

    /// 换了贴图：草、花、叶跟着换。old 是刚才那张，在 over 秒里慢慢化成新的。
    func repaint(_ id: String, from old: CustomMaterial.BaseColor?, over span: Float) {
        if id == plan.sky { readSky() }
        guard let entity = world?.entities[id], let paper = Self.paper(of: entity) else { return }
        if parts[id] != nil, old?.texture != nil {
            Self.keepOld(entity, paper: old)
            fades[id] = (0, span)
        }
        for bed in beds where bed.sprig.paper == id {
            if fades[id] != nil { Self.keepOld(bed.entity, paper: old) }
            Self.change(bed.entity) { $0.baseColor = paper }
        }
    }

    // MARK: 颜色从她下笔的地方晕开（World3D 的 reveal）

    /// 走到哪了，每帧由 World3D 告诉；nil 是没有。
    var ripple: Ripple?
    /// 这一样已经是新画面的材质了，中心和第几步从消息里读。
    func paints(_ id: String) -> Bool { parts[id] != nil }
    /// 上一次换的画还没化完。
    func isMelting(_ id: String) -> Bool { fades[id] != nil }

    /// 开始：新旧两张都贴好，草、花、叶、天空一起。之后只改走到第几步。
    func spread(_ id: String, from old: CustomMaterial.BaseColor, as ripple: Ripple) {
        self.ripple = ripple
        fades[id] = nil
        if id == plan.sky { readSky(as: ripple) }
        if let paper = world?.entities[id].flatMap(Self.paper) {
            for bed in beds where bed.sprig.paper == id {
                Self.keepOld(bed.entity, paper: old, isSpreading: true)
                Self.change(bed.entity) { $0.baseColor = paper }
            }
        }
        if air != nil { tell() }
    }

    /// 晕完了：旧的那张放掉。
    func gather(_ id: String) {
        for bed in beds where bed.sprig.paper == id { Self.blend(bed.entity, old: 0) }
    }

    /// 安静、醒目变了：描边被重新设过，再细一次。
    func dress(_ id: String) {
        guard let part = parts[id] else { return }
        ink(part, soft: world?.softness(of: id) ?? 0)
    }

    // MARK: 每帧

    func update(dt: Float) {
        frames += 1
        guard !isOver, let world, air != nil else { return }
        // 减弱动态效果：草和水都停着
        let isCalm = UIAccessibility.isReduceMotionEnabled
        if let frozen { clock = frozen } else if !isCalm { clock += min(dt, 0.1) }
        // 减弱动态效果时也淡过去，只是不慢慢长
        // 还没揭开时不用慢慢长，一步到位
        func part(of seconds: Float) -> Float { world.isShown ? dt / (isCalm ? Self.calm : seconds) : 1 }
        opened = min(1, max(0, opened + part(of: Self.leave) * (isLeaving ? -1 : 1)))
        air?.step(dt)
        tell()
        var done: Float = 0, all: Float = 0, isGrowing = opened < 1 || !fades.isEmpty || ripple != nil, isGone = opened <= 0
        for id in Array(parts.keys) {
            guard var one = parts[id] else { continue }
            let was = one, isAwake = world.awakeIDs.contains(id) && !isLeaving, isDrawn = isAwake || world.drafts.contains(id) && !isLeaving
            // 种好了再一起长出来
            if isReady { one.t = min(1, max(0, one.t + part(of: Self.grow) * (isAwake ? 1 : isLeaving ? -1.4 : -2))) }
            one.lineT = min(1, max(0, one.lineT + part(of: isAwake ? Self.grow : Self.brief) * (isDrawn ? 1 : -1)))
            one.shown = Ease.smooth(one.t)
            one.line = Ease.smooth(one.lineT)
            if one.countsForSky {
                all += 1
                done += one.shown
            }
            if one.shown > 0 || one.line > 0 { isGone = false }
            guard one.shown != was.shown || one.line != was.line else { continue }
            isGrowing = true
            parts[id] = one
            if one.shown != was.shown {
                sink(one)
                for bed in beds where bed.sprig.paper == id {
                    bed.entity.isEnabled = one.shown > 0
                    Self.change(bed.entity) { $0.custom.value.x = one.shown }
                }
            }
            ink(one, soft: world.softness(of: id))
        }
        for (id, one) in fades {
            let time = one.time + dt, old = LushMix.old(time, of: one.span)
            fades[id] = old > 0 ? (time, one.span) : nil
            if let entity = parts[id]?.entity { Self.blend(entity, old: old) }
            for bed in beds where bed.sprig.paper == id { Self.blend(bed.entity, old: old) }
        }
        props.removeAll { $0.entity == nil }
        for i in props.indices {
            props[i].t = min(1, max(0, props[i].t + part(of: Self.leave) * (isLeaving ? -1 : 1)))
            show(&props[i])
        }
        showShade(to: Ease.smooth(opened))
        // 天空跟着涂好的多少慢慢亮起来：涂到六成就全活了
        let life = min(1, done / max(all, 1) / 0.6)
        if life != self.life {
            self.life = life
            if let sky = plan.sky.flatMap({ parts[$0]?.entity }) { Self.change(sky) { $0.roughness.scale = life } }
            showSea()
        }
        if isLeaving, isGone, hasOld { return close() }
        if isReady, !world.isShown, !isGrowing { steady = (steady.time + Double(dt), dt < 0.1 ? steady.frames + 1 : 0) }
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
                 eye: world.camera.position(relativeTo: nil), clock: clock, opened: Ease.smooth(opened), ripple: ripple)
    }

    /// 现在慢不算数，重新等平稳了再量。
    func unsettle() { pace.unsettle() }

    /// 太卡：降一档。要少画的先慢慢缩短，缩没了才真的不画；半透明的云也慢慢换回不透明的。
    private func slowDown() {
        guard let next = level.lower else { return }
        level = next
        var from: [LushKind: Float] = [:], to: [LushKind: Float] = [:]
        for kind in [LushKind.grass, .bloom, .leaf] {
            let share = LushPlenty.shown(kind, built: built, now: next)
            from[kind] = keep[kind] ?? Self.whole
            to[kind] = share >= 1 ? Self.whole : share
        }
        thinning = (from, to, (rich, plenty.isRich ? 1 : 0), 0)
        report()
    }

    private func thin(_ dt: Float) {
        guard var now = thinning else { return }
        now.done = min(1, now.done + dt / Self.thinTime)
        thinning = now
        let k = Ease.smooth(now.done)
        for kind in now.to.keys { keep[kind] = now.from[kind]! + (now.to[kind]! - now.from[kind]!) * k }
        if now.rich.from != now.rich.to {
            // 纹路、软云、水里的倒影、草上的影子一起慢慢淡掉
            rich = now.rich.from + (now.rich.to - now.rich.from) * k
            for part in parts.values {
                Self.change(part.entity) { if part.soft != nil || !Toon.isInk($0) { $0.clearcoat.scale = rich } }
                part.soft?.isEnabled = part.shown * rich > 0
            }
            for prop in props { if let entity = prop.entity { Self.change(entity) { if !Toon.isInk($0) { $0.clearcoat.scale = rich } } } }
            showSea()
        }
        for bed in beds {
            let left = keep[bed.sprig.kind] ?? Self.whole
            Self.change(bed.entity) {
                $0.custom.value.w = left
                $0.custom.value.y = rich
            }
        }
        guard now.done >= 1 else { return }
        // 收完了：真的少画
        thinning = nil
        if level == .skyOnly {
            for bed in beds { bed.entity.removeFromParent() }
            beds = []
        }
        for bed in beds { Self.show(bed.sprig, on: bed.mesh, share: LushPlenty.shown(bed.sprig.kind, built: built, now: level)) }
        if rich <= 0, let mist {
            mist.removeFromParent()
            self.mist = nil
            showSea()
        }
        report()
    }

    /// 岛底下的云海：半透明的先显出来，过了一半不透明的才一团团往里缩，缩完才不画。降档时反过来走。
    private func showSea() {
        let cover = mist == nil ? 0 : life * rich, sunk = LushMix.sink(cover)
        if let mist {
            mist.isEnabled = cover > 0
            Self.change(mist) { $0.roughness.scale = cover }
        }
        guard let sea else { return }
        sea.isEnabled = seaSinks ? sunk < 1 : cover < 0.98
        Self.change(sea) {
            $0.roughness.scale = life - cover
            $0.specular.scale = seaSinks ? sunk : 0
        }
    }

    /// 记一笔：机型、档位、帧率、内存。家长页看得到；加启动参数 -lushLog YES 时每 5 秒写进日志。
    private func report() {
        let share = beds.reduce(0) { $0 + $1.sprig.indexCount(share: LushPlenty.shown($1.sprig.kind, built: built, now: level)) / 3 }
        let speed = pace.recent.map { String(format: "平均每秒 %.0f 帧，最慢 %.0f 帧", $0.average, $0.worst) } ?? "刚打开"
        let line = "\(LushGate.machine)，\(LushGate.pixels)，\(level.name)档，\(speed)，内存 \(LushGate.megabytes()) MB，草花叶 \(share / 1000) 千个三角形" + (took.map { String(format: "，准备了 %.1f 秒", $0) } ?? "")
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
    private let isBlocked: Bool
    var memory = LushMemory()
    private var isRunning = false
    /// 正在用新画面的那个世界。
    weak var current: Lush?
    /// 最近一次的情况，给家长页看。
    var report: String?
    private let usual: LushLevel
    var level: LushLevel { memory.level(usual) }

    private init() {
        // 演示和测试会被直接关掉，不算出事
        let crashed = store.crashedLastTime() && !Demo.isOn
        isBlocked = crashed
        if crashed { report = "上次没有正常退出，这次先用旧画面；下次打开会再试" }
        // 启动参数 -lushLevel 0~4 可以指定一档，对比用；云端截图总是最高档，模拟器再慢也不降
        if Demo.isShot {
            usual = .top
        } else if let forced = UserDefaults.standard.string(forKey: "lushLevel").flatMap({ Int($0) }).flatMap(LushLevel.init(rawValue:)) {
            usual = forced
        } else {
            usual = LushLevel.fit(memory: ProcessInfo.processInfo.physicalMemory, chip: Self.chip)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leave), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(leave), name: UIApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(comeBack), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    var isOpen: Bool { store.isWanted && !isBlocked && !memory.isResting && !Demo.isTesting }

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

    /// 3D 画面实际画了多少像素，和屏幕有多少像素：前一个小，就是画小了再放大。
    static var pixels: String {
        func drawn(_ layer: CALayer) -> [CGSize] {
            ((layer as? CAMetalLayer).map { [$0.drawableSize] } ?? []) + (layer.sublayers ?? []).flatMap(drawn)
        }
        func text(_ size: CGSize) -> String { "\(Int(size.width))×\(Int(size.height))" }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let screen = windows.first?.screen.nativeBounds.size else { return "没有窗口" }
        let most = windows.flatMap { drawn($0.layer) }.max { $0.width * $0.height < $1.width * $1.height }
        return "3D 画了 \(most.map(text) ?? "未知") 像素，屏幕 \(text(CGSize(width: max(screen.width, screen.height), height: min(screen.width, screen.height))))"
    }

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
    /// 家长开关了「实景画面」：慢慢换过去。
    func refreshLush() {
        if LushGate.shared.isOpen {
            if let lush { lush.stay() } else { lush = Lush.make(for: self) }
        } else {
            lush?.retire()
        }
    }

    /// 走进草里看：镜头放低，前面是草，中间是小动物，后面是房子和天。点「看整个世界」回来。
    func walkIn() {
        guard let view = lush?.walk else { return }
        wander(to: view.pose)
    }
}
