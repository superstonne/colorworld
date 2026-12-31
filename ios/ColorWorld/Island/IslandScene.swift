import RealityKit
import UIKit

/// 小岛的 3D 画面。方块按「种类 + 花纹」合成一个个大网格，一千多块也只画几十次。
@MainActor
final class IslandScene {
    /// 同一种、同一张花纹的画在一起。
    struct Look: Hashable {
        let kind: IslandKind
        let skin: String?
    }

    /// 岛分成 8×8 格的几片，各是一个网格：动一块只重做那一片，岛再大也不卡。
    private struct Patch: Hashable {
        static let wide = 8
        let look: Look
        let x: Int, z: Int

        init(_ c: IslandCell, _ piece: IslandPiece) {
            look = Look(kind: piece.kind, skin: piece.skin)
            x = c.x / Self.wide
            z = c.z / Self.wide
        }
    }

    let root = Entity()
    let camera = PerspectiveCamera()
    private(set) var grid: IslandGrid
    private let content: IslandContent
    private(set) var walkers: [IslandWalker] = []
    /// 每一帧之后。
    var onFrame: ((Float) -> Void)?

    var viewSize = CGSize.zero {
        didSet {
            driver.rules.width = Float(viewSize.width)
            driver.rules.height = Float(viewSize.height)
            // 刚打开：屏幕矮的（手机）离近一些，一格不能比手指小
            guard !isPlaced, viewSize.width > 0, viewSize.height > 0 else { return }
            isPlaced = true
            look(at: nearby, seconds: 0)
            placeCamera()
        }
    }
    private(set) var driver: CameraDriver
    private let around = Surroundings(field: nil)
    /// 掀开屋顶看里面。
    var isPeeking = false { didSet { for (patch, entity) in groups where patch.look.kind == .roof { entity.isEnabled = !isPeeking } } }
    /// 机器吃力时去掉云和影子。
    var isBare = false {
        didSet {
            sky.isEnabled = !isBare
            isShadeStale = true
        }
    }
    /// 上一帧我们自己的代码花了多久（秒），包括点一下以后重做网格。
    private(set) var work: Double = 0
    private var extra: Double = 0
    private let sky = Entity()
    /// 盖着别的画面时歇着。
    var isResting = false

    private let board = Entity()
    /// 手指还没松开时，要放的东西半透明地摆在那里。
    private let ghost = Entity()
    private(set) var ghostCells: [IslandCell: IslandPiece] = [:]
    private var groups: [Patch: ModelEntity] = [:]
    private var leaves: [IslandCell: Leaf] = [:]
    private var toys: [IslandCell: Entity] = [:]
    private var pops: [Pop] = []
    private var pictures: [Look: TextureResource] = [:]
    /// 从别的世界带来的，同一样只做一次，摆几个就复制几个。
    private var molds: [String: ModelEntity] = [:]
    private let leafMesh: MeshResource?
    private let ground = ModelEntity(), shade = ModelEntity()
    private var isShadeStale = true

    private struct Leaf {
        let hinge: Entity
        var turn: Int
        let skin: String?
        var open: Float = 0
        var side: Float = 1
        /// 门正在转方向，离转好还差多少弧度。
        var spin: Float = 0
    }
    /// 刚放下的蹦出来，刚拿走的缩回去。
    private struct Pop {
        let cells: Set<IslandCell>
        let entity: Entity
        let isIn: Bool
        /// 转方向的：从转过来以前的角度转到现在，不缩放。
        var spin: Float = 0
        /// 转到哪个角度算转好了。连着点时接着这一份往下转，不重新做。
        var goal: Float = 0
        var angle: Float = 0
        var time: Float = 0
        /// 等几帧再动：新做的东西要过一两帧才画得出来，先和旧的叠着。
        var hold = 0
        /// 动完了，大网格里已经有它了；再留几帧才撤掉。
        var stay: Int?
    }
    /// 新做的东西几帧以后一定画出来了。
    private static let settle = 3
    /// 等新的画出来以后再重做的那几片。
    private var waiting: Set<Patch> = []
    private var wait = 0
    /// 每一片里现在有哪几格。
    private var laid: [Patch: Set<IslandCell>] = [:]

    /// 缩到头：整座岛都在画面里。
    private static func home(_ size: Int) -> CameraPose { CameraPose(target: SIMD3(0, 0.35, 0), distance: Float(size) * 2.42, pitch: -0.72, yaw: 0.5) }
    /// 刚打开时离多近；矮的屏幕再近一些，一格至少这么多点。
    private static let close: Float = 15
    private static let cellAtLeast: Float = 57
    private var isPlaced = false
    /// 一格在画面上小于这么多点就点不准了：点一下是走近，不是放东西。
    static let tooSmall: Float = 30

    /// 离 1 米时，1 米高的东西在画面上有多少点。
    private var points: Float { driver.rules.height / (2 * tan(driver.rules.halfView)) }
    /// 现在一格大概多少点。
    var cellPoints: Float { points / max(driver.pose.distance, 0.1) }
    /// 平常搭东西离多远。
    private var workingDistance: Float { min(Self.close, points / Self.cellAtLeast) }

    /// 在她盖的东西跟前。
    var nearby: CameraPose {
        let built = grid.pieces.keys.map { grid.floor($0) }
        let middle: SIMD3<Float> = built.isEmpty ? .zero : built.reduce(SIMD3<Float>.zero, +) / Float(built.count)
        return closeUp(on: middle)
    }

    /// 走近看这个地方。
    func closeUp(on at: SIMD3<Float>) -> CameraPose {
        let far = workingDistance
        return CameraPose(target: SIMD3(at.x, 0.35, at.z), distance: far, pitch: driver.rules.rig.pitch(at: far), yaw: driver.pose.yaw)
    }

    /// 是不是在看整座岛（飞过去的路上也算）。
    var isWide: Bool { driver.destination.distance > driver.rules.home.distance * 0.55 }

    init(content: IslandContent, grid: IslandGrid) {
        self.content = content
        self.grid = grid
        var rules = CameraRules(home: Self.home(grid.size), halfView: 20 * .pi / 180)
        rules.scope = CameraRules.Scope(farthest: rules.home.distance * 1.2, reach: Float(grid.size) / 2 + 1, top: Float(grid.height) + 0.5, roam: Float(grid.size) / 2, sink: Float(grid.size) * 0.4)
        driver = CameraDriver(rules: rules)
        // 这里没有提前算好的光：到处都晒得到太阳，永远是白天
        LightVolume.use(URL(fileURLWithPath: "/island-has-no-light.png"))
        LightVolume.shine(night: 0, glow: 0)
        leafMesh = Self.mesh(IslandShape.leaf)
        camera.camera.fieldOfViewInDegrees = 40
        root.addChild(camera)
        root.addChild(board)
        root.addChild(ghost)
        let key = DirectionalLight()
        key.light.color = UIColor(hex: "#fff2df")
        key.light.intensity = 3200
        key.look(at: .zero, from: [-6, 12, 8], relativeTo: nil)
        root.addChild(key)
        makeLand()
        // 一打开就在她盖的东西跟前
        driver.fly(to: nearby, duration: 0, slack: 100, around: around)
        placeCamera()
    }

    private func placeCamera() { camera.look(at: driver.pose.target, from: driver.pose.eye, relativeTo: nil) }

    // MARK: 岛

    private static func mesh(_ s: IslandShape) -> MeshResource? { mesh(s.positions, s.normals, s.uvs, s.indices) }

    private static func mesh(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>], _ uvs: [SIMD2<Float>], _ indices: [UInt32]) -> MeshResource? {
        guard !indices.isEmpty else { return nil }
        var shape = MeshDescriptor(name: "island")
        shape.positions = MeshBuffer(positions)
        shape.normals = MeshBuffer(normals)
        shape.textureCoordinates = MeshBuffer(uvs)
        shape.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [shape])
    }

    private static func plain(_ hex: String) -> any Material { Toon.convert(SimpleMaterial(color: UIColor(hex: hex), isMetallic: false)) }

    private func makeLand() {
        let half = Float(grid.size) / 2, up = SIMD3<Float>(0, 1, 0)
        // 草地一格一张画
        var tiles = IslandShape()
        for z in 0..<grid.size {
            for x in 0..<grid.size {
                let at = grid.corner(IslandCell(x, 0, z))
                tiles.quad([at + SIMD3(0, 0, 1), at + SIMD3(1, 0, 1), at + SIMD3(1, 0, 0), at], [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], out: up)
            }
        }
        ground.model = Self.mesh(tiles).map { ModelComponent(mesh: $0, materials: [Self.plain(content.ground.color)]) }
        root.addChild(ground)

        // 影子铺在草地上面一点点
        var sheet = IslandShape()
        let wide = half + Self.rim
        sheet.quad([SIMD3(-wide, 0.006, wide), SIMD3(wide, 0.006, wide), SIMD3(wide, 0.006, -wide), SIMD3(-wide, 0.006, -wide)],
                   [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], out: up)
        shade.model = Self.mesh(sheet).map { ModelComponent(mesh: $0, materials: []) }
        shade.name = "shadow_island"
        shade.isEnabled = false
        root.addChild(shade)

        // 岛边和底下的石头：一圈圈圆角方块叠起来，越往下越小
        func ring(_ r: Float, _ y: Float) -> [SIMD3<Float>] {
            (0..<48).map { k in
                let a = Float(k) / 48 * 2 * .pi, c = cos(a), s = sin(a), p: Float = 0.2
                return SIMD3((c < 0 ? -1 : 1) * pow(abs(c), p) * r, y, (s < 0 ? -1 : 1) * pow(abs(s), p) * r)
            }
        }
        func band(_ levels: [(Float, Float)], _ color: String) {
            var s = IslandShape()
            for i in 0..<(levels.count - 1) {
                let a = ring(levels[i].0, levels[i].1), b = ring(levels[i + 1].0, levels[i + 1].1)
                for k in 0..<48 {
                    let j = (k + 1) % 48, slant = levels[i].0 - levels[i + 1].0, drop = levels[i].1 - levels[i + 1].1
                    // 往下收的朝下，往下放的朝上
                    func out(_ p: SIMD3<Float>) -> SIMD3<Float> { simd_normalize(SIMD3(p.x, 0, p.z) / max(simd_length(SIMD2(p.x, p.z)), 0.01) * drop + SIMD3(0, -slant, 0)) }
                    s.quad([a[k], a[j], b[j], b[k]], [SIMD2(0, 0), SIMD2(0, 0), SIMD2(0, 0), SIMD2(0, 0)], out: out(a[k]) + out(b[j]),
                           smooth: [out(a[k]), out(a[j]), out(b[j]), out(b[k])])
                }
            }
            if let mesh = Self.mesh(s) { root.addChild(ModelEntity(mesh: mesh, materials: [Self.plain(color)])) }
        }
        let edge = half + Self.rim
        band([(half * 0.98, -0.012), (edge, -0.02), (edge + 0.1, -0.16), (edge - 0.02, -0.42)], "#a9d67c")
        // 岛大了，底下的石头跟着厚
        let k = half / 5, deep = 1 + (k - 1) * 0.6
        band([(edge - 0.06, -0.36), (edge - 0.5 * k, -1.0 * deep), (edge - 1.7 * k, -1.9 * deep), (edge - 3.4 * k, -2.7 * deep), (0.4, -3.2 * deep)], "#dcc3a1")

        let cloud = 1 + (k - 1) * 0.5
        // 几朵云，摆在旁边和下面
        for (x, y, z, s) in [(-9.5, -1.8, -4.0, 1.0), (8.8, -2.6, -6.5, 1.3), (-7.5, -3.6, 6.0, 0.9), (9.5, -3.2, 4.5, 1.1)] as [(Float, Float, Float, Float)] {
            for (dx, r) in [(-0.95, 0.65), (0, 1.0), (1.0, 0.7)] as [(Float, Float)] {
                let puff = ModelEntity(mesh: .generateSphere(radius: r * s * cloud), materials: [Self.plain("#ffffff")])
                puff.scale = SIMD3(1, 0.72, 1)
                puff.position = SIMD3(x * k + dx * s * cloud, y * deep, z * k)
                sky.addChild(puff)
            }
        }
        root.addChild(sky)
    }
    /// 草地外面留一圈边。
    private static let rim: Float = 0.45

    // MARK: 花纹

    /// 这种花纹长什么样；换了画也走这里，用着它的一起变。
    func dress(_ look: Look, with image: CGImage) {
        guard let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        pictures[look] = texture
        let material = [Toon.material(replacing: PhysicallyBasedMaterial(), texture: texture)]
        for (patch, entity) in groups where patch.look == look { entity.model?.materials = material }
        guard look.kind == .door else { return }
        for leaf in leaves.values where leaf.skin == look.skin { (leaf.hinge.children.first as? ModelEntity)?.model?.materials = material }
    }

    func dressGround(with image: CGImage) {
        guard let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        ground.model?.materials = [Toon.material(replacing: PhysicallyBasedMaterial(), texture: texture)]
    }

    func isDressed(_ look: Look) -> Bool { pictures[look] != nil }

    /// 不再用的花纹放掉。
    func undress(besides kept: Set<Look>) { pictures = pictures.filter { kept.contains($0.key) } }

    private func material(_ look: Look) -> any Material {
        guard let texture = pictures[look] ?? pictures[Look(kind: look.kind, skin: nil)] else { return Self.plain("#fbf6ec") }
        return Toon.material(replacing: PhysicallyBasedMaterial(), texture: texture)
    }

    func addMold(_ thing: String, _ toy: ModelEntity) { molds[thing] = toy }
    func hasMold(_ thing: String) -> Bool { molds[thing] != nil }

    // MARK: 放、拿走

    /// 先看看放在那里是什么样：半透明的，不算放下。空的就是收起来。
    func preview(_ cells: [IslandCell: IslandPiece]) {
        guard cells != ghostCells else { return }
        ghostCells = cells
        for old in Array(ghost.children) { old.removeFromParent() }
        guard !cells.isEmpty else { return }
        // 和旁边已经有的一起算，栅栏、屋顶才连得上
        var all = grid
        for (c, piece) in cells { all.put(piece, at: c) }
        for (look, list) in Dictionary(grouping: cells.keys.filter { cells[$0]?.kind != .thing }, by: { Look(kind: cells[$0]?.kind ?? .block, skin: cells[$0]?.skin) }) {
            guard let mesh = Self.mesh(IslandShape.make(list, in: all)) else { continue }
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            if let texture = pictures[look] ?? pictures[Look(kind: look.kind, skin: nil)] {
                material.color = UnlitMaterial.BaseColor(tint: .white, texture: UnlitMaterial.Texture(texture))
            }
            material.blending = .transparent(opacity: 0.7)
            ghost.addChild(ModelEntity(mesh: mesh, materials: [material]))
        }
        for (c, piece) in cells where piece.kind == .thing {
            guard let thing = piece.thing, let mold = molds[thing] else { continue }
            let toy = mold.clone(recursive: true)
            toy.position = grid.floor(c)
            toy.orientation = Self.front(piece.turn)
            toy.components.set(OpacityComponent(opacity: 0.6))
            ghost.addChild(toy)
        }
    }

    /// 换成新的样子。只重做变了的那几组。isQuick：手指划着连着敲，不等停下来就换。
    func show(_ new: IslandGrid, isQuiet: Bool = false, isQuick: Bool = false) {
        let old = grid
        guard new != old || isQuiet else { return }
        let start = CACurrentMediaTime()
        defer { extra += CACurrentMediaTime() - start }
        grid = new
        let changed = Set(old.pieces.keys).union(new.pieces.keys).filter { old[$0] != new[$0] }
        let added = changed.filter { new[$0] != nil && (old[$0]?.kind != new[$0]?.kind || old[$0]?.thing != new[$0]?.thing) }
        let gone = changed.filter { old[$0] != nil && new[$0] == nil }
        if !isQuiet {
            if !gone.isEmpty { pop(gone, in: old, isIn: false) }
            if !added.isEmpty { pop(added, in: new, isIn: true) }
            for c in changed where !added.contains(c) && !gone.contains(c) {
                guard let a = old[c]?.turn, let b = new[c]?.turn, a != b else { continue }
                let step = ((b - a) % 4 + 4) % 4
                pop([c], in: new, isIn: true, spin: Float(step == 3 ? -1 : step) * .pi / 2)
            }
        }
        var patches: Set<Patch> = []
        for c in isQuiet ? Set(new.pieces.keys) : changed {
            for piece in [old[c], new[c]].compactMap({ $0 }) { patches.insert(Patch(c, piece)) }
            guard !isQuiet else { continue }
            // 旁边的屋顶、栅栏、墙的样子也跟着变；屋顶隔一格也看
            for dx in -2...2 {
                for dy in -1...1 {
                    for dz in -2...2 {
                        let n = IslandCell(c.x + dx, c.y + dy, c.z + dz)
                        if let p = new[n] { patches.insert(Patch(n, p)) }
                    }
                }
            }
        }
        let isFresh = waiting.isEmpty
        waiting.formUnion(patches)
        // 第一次摆出来马上做；平时先留着旧的，等会动的那份画出来再换，中间不会空一下
        if isQuiet { flush() } else if !isQuick || isFresh { wait = Self.settle }
        hang()
        placeToys()
        isShadeStale = true
        let claims = walkers.map(\.claims)
        for (i, walker) in walkers.enumerated() {
            walker.rethink(new, taken: Set(claims.indices.filter { $0 != i }.flatMap { claims[$0] }))
        }
    }

    private var popping: Set<IslandCell> { pops.reduce(into: []) { if $1.isIn, $1.stay == nil { $0.formUnion($1.cells) } } }

    private func flush() {
        // 正在动的那些只找一遍
        let hidden = popping, patches = waiting
        waiting = []
        for patch in patches { rebuild(patch, hidden) }
    }

    /// 这一格现在画在哪几处，测试用：动着的那份、大网格里的那份。
    func copies(of c: IslandCell) -> Set<String> {
        var out: Set<String> = []
        if pops.contains(where: { $0.cells.contains(c) }) { out.insert("pop") }
        if laid.values.contains(where: { $0.contains(c) }) { out.insert("patch") }
        return out
    }

    private func rebuild(_ patch: Patch, _ hidden: Set<IslandCell>) {
        let look = patch.look, wide = Patch.wide
        guard look.kind != .thing else { return }
        var cells: [IslandCell] = []
        for y in 0..<grid.height {
            for z in (patch.z * wide)..<((patch.z + 1) * wide) {
                for x in (patch.x * wide)..<((patch.x + 1) * wide) {
                    let c = IslandCell(x, y, z)
                    if let p = grid[c], p.kind == look.kind, p.skin == look.skin, !hidden.contains(c) { cells.append(c) }
                }
            }
        }
        guard !cells.isEmpty, let mesh = Self.mesh(IslandShape.make(cells, in: grid)) else {
            groups.removeValue(forKey: patch)?.removeFromParent()
            laid[patch] = nil
            return
        }
        laid[patch] = Set(cells)
        if let entity = groups[patch] {
            entity.model?.mesh = mesh
        } else {
            let entity = ModelEntity(mesh: mesh, materials: [material(look)])
            entity.isEnabled = !(isPeeking && look.kind == .roof)
            groups[patch] = entity
            board.addChild(entity)
        }
    }

    /// 门扇：每扇门一个，走近了自己开。
    private func hang() {
        let doors = grid.pieces.filter { $0.value.kind == .door }
        for (c, leaf) in leaves where doors[c] == nil || doors[c]?.skin != leaf.skin {
            leaf.hinge.removeFromParent()
            leaves[c] = nil
        }
        // 转了方向的还用这一扇，跟着门框转
        for (c, piece) in doors {
            guard var leaf = leaves[c], leaf.turn != piece.turn else { continue }
            leaf.turn = piece.turn
            leaf.spin = spin(at: c)
            place(leaf, at: c)
            leaves[c] = leaf
        }
        guard let leafMesh else { return }
        for (c, piece) in doors where leaves[c] == nil {
            let hinge = Entity()
            hinge.addChild(ModelEntity(mesh: leafMesh, materials: [material(Look(kind: .door, skin: piece.skin))]))
            let leaf = Leaf(hinge: hinge, turn: piece.turn, skin: piece.skin)
            place(leaf, at: c)
            leaves[c] = leaf
            board.addChild(hinge)
        }
    }

    private func place(_ leaf: Leaf, at c: IslandCell) {
        let way = IslandCell.ways[leaf.turn % 4], side = IslandShape.post + 0.005 - 0.5
        let more = simd_quatf(angle: leaf.spin, axis: [0, 1, 0])
        // 合页在门洞的一边：朝 +x 时在 -z 那边，跟着门一起转
        let off = SIMD3<Float>(-Float(way.z), 0, Float(way.x)) * side
        leaf.hinge.position = grid.floor(c) + more.act(off)
        leaf.hinge.orientation = more * Self.swing(leaf.turn, leaf.side * leaf.open * 1.6)
    }

    /// 这一格离转好还差多少。
    private func spin(at c: IslandCell) -> Float {
        pops.first { $0.isIn && $0.cells.contains(c) }.map { $0.angle - $0.goal } ?? 0
    }

    private static func swing(_ turn: Int, _ open: Float) -> simd_quatf {
        simd_quatf(angle: -Float(turn) * .pi / 2 + open, axis: [0, 1, 0])
    }

    private func placeToys() {
        for (c, toy) in toys where grid[c]?.thing != toy.name {
            toy.removeFromParent()
            toys[c] = nil
        }
        // 转了方向的转过去
        for (c, toy) in toys {
            guard let piece = grid[c] else { continue }
            let want = Self.front(piece.turn)
            guard abs(simd_dot(toy.orientation.vector, want.vector)) < 0.9999 else { continue }
            toy.move(to: Transform(scale: toy.scale, rotation: want, translation: grid.floor(c)), relativeTo: board, duration: 0.25, timingFunction: .easeOut)
        }
        for (c, piece) in grid.pieces where piece.kind == .thing && toys[c] == nil {
            guard let thing = piece.thing, let mold = molds[thing] else { continue }
            let toy = mold.clone(recursive: true)
            toy.name = thing
            toy.position = grid.floor(c)
            toy.orientation = Self.front(piece.turn)
            toys[c] = toy
            board.addChild(toy)
        }
    }

    /// 带来的东西正面朝着放下它时孩子站的那边。
    private static func front(_ turn: Int) -> simd_quatf {
        let away = IslandCell.ways[turn % 4]
        return simd_quatf(angle: atan2(-Float(away.x), -Float(away.z)), axis: [0, 1, 0])
    }

    /// 单独做一份会动的，动完了再并进大网格。
    private func pop(_ cells: Set<IslandCell>, in grid: IslandGrid, isIn: Bool, spin: Float = 0) {
        let solid = cells.filter { grid[$0]?.kind != .thing }
        guard !solid.isEmpty else { return }
        // 连着点：那一份还在，接着往下转
        if spin != 0, let i = pops.firstIndex(where: { $0.isIn && $0.cells == solid }) {
            if pops[i].stay != nil { pops[i].hold = Self.settle }
            pops[i].stay = nil
            pops[i].entity.scale = .one
            pops[i].goal -= spin
            pops[i].spin = pops[i].angle - pops[i].goal
            pops[i].time = 0
            return
        }
        let middle = solid.reduce(SIMD3<Float>.zero) { $0 + grid.floor($1) } / Float(solid.count)
        let holder = Entity()
        holder.position = middle
        for (look, list) in Dictionary(grouping: solid, by: { Look(kind: grid[$0]?.kind ?? .block, skin: grid[$0]?.skin) }) {
            guard let mesh = Self.mesh(IslandShape.make(list, in: grid)) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material(look)])
            entity.position = -middle
            holder.addChild(entity)
        }
        if spin != 0 {
            holder.orientation = simd_quatf(angle: spin, axis: [0, 1, 0])
        } else if isIn { holder.scale = SIMD3(repeating: 0.3) }
        board.addChild(holder)
        pops.append(Pop(cells: solid, entity: holder, isIn: isIn, spin: spin, angle: spin, hold: isIn && spin == 0 ? 0 : Self.settle))
    }

    private func stepPops(_ dt: Float) {
        if !waiting.isEmpty {
            wait -= 1
            if wait <= 0 { flush() }
        }
        guard !pops.isEmpty else { return }
        // 别处还有旧的等着换：并进大网格的先等一等，免得把旧的提前撤了
        let isBusy = !waiting.isEmpty
        var landed = false
        for i in pops.indices {
            if let left = pops[i].stay {
                pops[i].stay = left - 1
                continue
            }
            guard pops[i].hold <= 0 else {
                pops[i].hold -= 1
                continue
            }
            pops[i].time += dt / (pops[i].isIn ? 0.28 : 0.18)
            let t = min(pops[i].time, 1)
            // 冲过头一点再弹回来
            let s = pops[i].isIn ? 1 + 2.7 * pow(t - 1, 3) + 1.7 * pow(t - 1, 2) : 1 - t * t
            if pops[i].spin != 0 {
                pops[i].angle = pops[i].goal + pops[i].spin * (1 - s)
                pops[i].entity.orientation = simd_quatf(angle: pops[i].angle, axis: [0, 1, 0])
            } else { pops[i].entity.scale = SIMD3(repeating: max(s, 0.02)) }
            guard t >= 1, !pops[i].isIn || !isBusy else { continue }
            // 缩没了的马上撤；放好的先并进大网格，过几帧再撤
            pops[i].stay = pops[i].isIn ? Self.settle : 0
            guard pops[i].isIn else { continue }
            landed = true
            for c in pops[i].cells { if let p = grid[c] { waiting.insert(Patch(c, p)) } }
        }
        if landed { flush() }
        for pop in pops where pop.stay.map({ $0 <= 0 }) == true { pop.entity.removeFromParent() }
        pops.removeAll { $0.stay.map { $0 <= 0 } == true }
    }

    // MARK: 影子

    /// 每块东西顺着太阳在草地上投一片，叠在一起也是一样深。
    private func castShade() {
        isShadeStale = false
        shade.isEnabled = !grid.pieces.isEmpty && !isBare
        guard !isBare else { return }
        let side = grid.size > 12 ? 1024 : 512, wide = CGFloat(grid.size) + CGFloat(Self.rim) * 2, k = CGFloat(side) / wide
        guard !grid.pieces.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setShouldAntialias(false)
        context.setBlendMode(.copy)
        context.setFillColor(red: 0.27, green: 0.24, blue: 0.42, alpha: 0.2)
        func at(_ x: Float, _ z: Float) -> CGPoint { CGPoint(x: (CGFloat(x) + wide / 2) * k, y: CGFloat(side) - (CGFloat(z) + wide / 2) * k) }
        for (c, piece) in grid.pieces {
            let box = IslandGrid.box(piece.kind), p = grid.corner(c), low = p + box.low, high = p + box.high
            // 太阳从 (-0.62, 0.8, 0.42) 照过来，和 Toon.metal 一样
            func slid(_ y: Float) -> [CGPoint] {
                let x = 0.775 * y, z = -0.525 * y
                return [at(low.x + x, low.z + z), at(high.x + x, low.z + z), at(high.x + x, high.z + z), at(low.x + x, high.z + z)]
            }
            let a = slid(low.y), b = slid(high.y)
            // 底和顶都是正方形，顶往 +x、-z 挪：外面一圈正好是六个角，画一笔就够
            context.addLines(between: [a[0], b[0], b[1], b[2], a[2], a[3]])
            context.closePath()
            context.fillPath()
        }
        guard let image = context.makeImage(), let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: .white, texture: UnlitMaterial.Texture(texture))
        material.blending = .transparent(opacity: 1.0)
        shade.model?.materials = [material]
    }

    // MARK: 小动物

    func welcome(_ walker: IslandWalker) {
        walkers.append(walker)
        board.addChild(walker.holder)
    }

    // MARK: 手指

    func grab() { driver.grab(around: around) }
    /// 单指拖天空：左右转着看。
    func spin(dx: Float) { driver.turn(by: -dx * Hand.turnRate / max(driver.rules.width, 1)) }
    func pinch(by factor: Float, from: SIMD2<Float>, to: SIMD2<Float>) { driver.pinch(by: factor, from: from, to: to, level: 0.5) }
    func twist(by angle: Float) { driver.turn(by: angle) }
    /// 绕到另一边看：每点一下转四分之一圈。
    func walkAround() {
        var pose = driver.destination
        pose.yaw += .pi / 2
        driver.fly(to: pose, duration: 0.7, slack: 100, around: around)
    }
    func release(still: Bool) { driver.release(still: still) }

    /// 从孩子这边往里看，最接近哪个方向（IslandCell.ways）。
    var away: Int {
        let x = -sin(driver.pose.yaw), z = -cos(driver.pose.yaw)
        return abs(x) > abs(z) ? (x > 0 ? 0 : 2) : (z > 0 ? 1 : 3)
    }

    /// old：照那时候的岛算，连着敲时不会一下一下往里钻。
    func hit(at point: SIMD2<Float>, in old: IslandGrid? = nil) -> IslandHit? {
        (old ?? grid).hit(from: driver.pose.eye, along: driver.rules.ray(through: point, from: driver.pose), skipping: isPeeking ? [.roof] : [])
    }

    /// 手指指着第 y 层的哪一格，指到岛外面也算；指着天空是 nil。
    func column(at point: SIMD2<Float>, level y: Int) -> (x: Int, z: Int)? {
        guard let p = driver.rules.point(under: point, height: Float(y), from: driver.pose) else { return nil }
        let half = Float(grid.size) / 2
        return (Int((p.x + half).rounded(.down)), Int((p.z + half).rounded(.down)))
    }

    /// 点中了哪只小动物；被墙挡着的不算。
    func walker(at point: SIMD2<Float>) -> IslandWalker? {
        let far = hit(at: point)?.far ?? .infinity, eye = driver.pose.eye
        return walkers.compactMap { w -> (IslandWalker, Float)? in
            let middle = w.holder.position + SIMD3(0, w.height / 2, 0)
            guard let p = screen(middle), let top = screen(middle + SIMD3(0, w.height / 2, 0)), simd_distance(eye, middle) < far + 0.6 else { return nil }
            let gap = simd_distance(p, point)
            return gap < max(simd_distance(p, top) * 1.1, 30) ? (w, gap) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    /// 世界里的一点在画面的哪里（点）。
    func screen(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        guard viewSize.height > 0 else { return nil }
        let pose = driver.pose, v = p - pose.eye
        let forward = SIMD3<Float>(-cos(pose.pitch) * sin(pose.yaw), sin(pose.pitch), -cos(pose.pitch) * cos(pose.yaw))
        let right = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw))
        let up = SIMD3<Float>(sin(pose.pitch) * sin(pose.yaw), cos(pose.pitch), sin(pose.pitch) * cos(pose.yaw))
        let deep = simd_dot(v, forward)
        guard deep > 0.1 else { return nil }
        let k = Float(viewSize.height) / 2 / tan(driver.rules.halfView) / deep
        return SIMD2(Float(viewSize.width) / 2 + simd_dot(v, right) * k, Float(viewSize.height) / 2 - simd_dot(v, up) * k)
    }

    /// 整座岛都看得见的地方。
    var overview: CameraPose {
        var pose = driver.rules.home
        pose.target.y -= driver.rules.sink(at: pose.distance)
        return pose
    }

    /// 演示录像用：镜头飞过去。
    func look(at pose: CameraPose, seconds: Float) { driver.fly(to: pose, duration: seconds, slack: 100, around: around) }

    // MARK: 每一帧

    func update(dt: Float) {
        guard !isResting else { return }
        let start = CACurrentMediaTime()
        if driver.step(dt: min(dt, 0.1), still: false, around: around) { placeCamera() }
        stepPops(dt)
        if isShadeStale, pops.isEmpty { castShade() }
        let claims = walkers.map(\.claims), eye = driver.pose.eye, step = min(dt, 0.1)
        for (i, walker) in walkers.enumerated() {
            var taken: Set<IslandCell> = []
            for (j, list) in claims.enumerated() where j != i { taken.formUnion(list) }
            // 这一帧里先走的刚占上的也算
            for j in 0..<i { taken.formUnion(walkers[j].claims) }
            walker.update(dt: step, grid: grid, taken: taken, eye: eye)
        }
        stepLeaves(step)
        work = CACurrentMediaTime() - start + extra
        extra = 0
        onFrame?(dt)
    }

    private func stepLeaves(_ dt: Float) {
        for c in Array(leaves.keys) {
            guard var leaf = leaves[c] else { continue }
            let guest = walkers.first { $0.claims.contains(c) }
            if let guest, leaf.open < 0.02 {
                // 顺着它走的方向推开
                let way = IslandCell.ways[leaf.turn % 4], v = guest.holder.position - grid.floor(c)
                leaf.side = v.x * Float(way.x) + v.z * Float(way.z) < 0 ? 1 : -1
            }
            let want: Float = guest == nil ? 0 : 1, left = spin(at: c)
            guard abs(want - leaf.open) > 0.001 || left != leaf.spin else { continue }
            leaf.spin = left
            leaf.open += min(max(want - leaf.open, -dt * 2), dt * 4)
            place(leaf, at: c)
            leaves[c] = leaf
        }
    }
}
