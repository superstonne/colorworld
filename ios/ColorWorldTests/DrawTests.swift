import RealityKit
import simd
import XCTest
@testable import ColorWorld

/// 画什么就能玩什么：乱画也连成一整块、一笔不丢，咬得完、坐得住，每个世界都找得到地方，存得住。
@MainActor
final class DrawTests: XCTestCase {
    private var root: URL!
    private var works: ArtStore!
    private let columns = Puff.columns, rows = Puff.rows

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("draw-" + UUID().uuidString, isDirectory: true)
        works = ArtStore(root: root)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func ink(_ isDrawn: (Float, Float) -> Bool) -> [Float] {
        (0..<columns * rows).map { isDrawn(Float($0 % columns), Float($0 / columns)) ? 1 : 0 }
    }

    /// 各种乱画：一团、一条细线、一个圈、散开的点、贴着纸边、很小一点、两样东西。
    private var drawings: [(name: String, ink: [Float])] {
        func disk(_ x: Float, _ y: Float, _ cx: Float, _ cy: Float, _ r: Float) -> Bool { hypot(x - cx, y - cy) <= r }
        return [
            ("一团", ink { x, y in disk(x, y, 100, 75, 40) }),
            ("细横线", ink { x, y in x > 40 && x < 160 && y == 70 }),
            ("细竖线", ink { x, y in x == 100 && y > 25 && y < 125 }),
            ("一个圈", ink { x, y in abs(hypot(x - 100, y - 75) - 45) < 1.2 }),
            ("散开的点", ink { x, y in disk(x, y, 30, 25, 3) || disk(x, y, 170, 30, 3) || disk(x, y, 100, 80, 3) || disk(x, y, 45, 125, 3) }),
            ("贴着纸边", ink { x, y in y < 4 || x < 4 }),
            ("很小一点", ink { x, y in disk(x, y, 100, 75, 1) }),
            ("两样东西", ink { x, y in disk(x, y, 60, 75, 22) || disk(x, y, 140, 75, 22) }),
            ("尖尖的", ink { x, y in y > 30 && y < 120 && abs(x - 100) < (y - 30) * 0.5 }),
        ]
    }

    // MARK: 形状

    /// 连成一块，而且她的每一笔都在里面。
    func testEveryStrokeIsKeptInOnePiece() throws {
        for one in drawings {
            for use in [DrawnShape.Use.eat, .ride] {
                let shape = try XCTUnwrap(DrawnShape(ink: one.ink, use: use), one.name)
                XCTAssertEqual(DrawnShape.pieces(shape.cells).count, 1, "\(one.name) 要是一整块")
                for i in one.ink.indices where one.ink[i] > 0 { XCTAssertTrue(shape.cells[i], "\(one.name) 丢了一笔") }
                let puff = try XCTUnwrap(shape.puff(), one.name)
                XCTAssertTrue(puff.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, one.name)
                XCTAssertTrue(puff.normals.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, one.name)
                XCTAssertGreaterThan(puff.positions.map(\.y).min() ?? -1, -0.04, "\(one.name) 陷到地里了")
                XCTAssertLessThan(puff.height, use == .eat ? 0.75 : 1.1, "\(one.name) 太大")
            }
        }
        XCTAssertNil(DrawnShape(ink: ink { _, _ in false }, use: .eat), "白纸不变")
    }

    /// 很淡的一笔也在。
    func testFaintStrokesCount() throws {
        var faint = ink { x, y in hypot(x - 100, y - 75) < 20 }
        for x in 150..<170 { faint[40 * columns + x] = 0.2 }
        let shape = try XCTUnwrap(DrawnShape(ink: faint, use: .ride))
        for x in 150..<170 { XCTAssertTrue(shape.cells[40 * columns + x]) }
    }

    func testScatteredDotsGetABoard() throws {
        let dots = try XCTUnwrap(drawings.first { $0.name == "散开的点" }), blob = try XCTUnwrap(drawings.first { $0.name == "一团" })
        XCTAssertTrue(try XCTUnwrap(DrawnShape(ink: dots.ink, use: .ride)).isBoard)
        XCTAssertFalse(try XCTUnwrap(DrawnShape(ink: blob.ink, use: .ride)).isBoard)
    }

    /// 你一口我一口：每口都变少，一直是一块，咬得完，剩下的不挪地方。
    func testItCanBeEatenUp() throws {
        for one in drawings {
            var shape = try XCTUnwrap(DrawnShape(ink: one.ink, use: .eat), one.name)
            let frame = shape.frame
            var turn = 0
            while shape.left > 0.2, turn < 16 {
                let side: Float = turn % 2 == 0 ? -1 : 1, next = shape.bitten(from: side, near: 0.2)
                XCTAssertLessThan(next.left, shape.left, one.name)
                for i in next.cells.indices where next.cells[i] { XCTAssertTrue(shape.cells[i]) }
                shape = next
                XCTAssertLessThanOrEqual(DrawnShape.pieces(shape.cells).count, 1, one.name)
                XCTAssertEqual(shape.frame, frame)
                if shape.left > 0.2 {
                    XCTAssertNotNil(shape.puff(), one.name)
                    XCTAssertNotNil(shape.edge(side, near: 0.2), one.name)
                }
                turn += 1
            }
            XCTAssertGreaterThan(turn, 1, "\(one.name) 一口就没了")
        }
    }

    /// 坐在画上面，压平的地方不高过坐垫。
    func testThereIsASeat() throws {
        for one in drawings {
            let form = try XCTUnwrap(DrawnForm.make(one.ink, .ride), one.name), span = form.shape.span
            XCTAssertTrue(form.isRide)
            XCTAssertTrue(span.x.contains(form.seat.x), "\(one.name) 坐到外面去了")
            XCTAssertGreaterThan(form.seat.y, 0, one.name)
            XCTAssertLessThanOrEqual(form.seat.y, span.y.upperBound + 0.02, one.name)
            let bumps = form.puff.positions.filter { abs($0.x - form.seat.x) < 0.1 }.map(\.y).max() ?? 0
            XCTAssertLessThan(bumps, form.seat.y + 0.05, "\(one.name) 戳到小动物了")
        }
    }

    func testDistanceToTheNearestCell() {
        let away = DrawnShape.away(ink { x, y in x == 10 && y == 10 }.map { $0 > 0 }, from: true)
        XCTAssertEqual(away[10 * columns + 10], 0)
        XCTAssertEqual(away[14 * columns + 13], 5, accuracy: 0.001)
    }

    // MARK: 从纸上读

    /// 真的画笔画出来的几种，都读得出、鼓得起来。
    func testRealStrokesBecomeToys() throws {
        for k in Demo.scribbles.indices {
            let engine = PaperEngine(artID: "t", sheet: try XCTUnwrap(Food.sheet(nil)))
            XCTAssertNil(DrawnInk(engine), "白纸")
            Demo.scribble(k, on: engine)
            let name = Demo.scribbles[k].name, ink = try XCTUnwrap(DrawnInk(engine), name)
            XCTAssertFalse(ink.colors.isEmpty, name)
            XCTAssertEqual(ink.picture.width * 3, ink.picture.height * 4, "\(name)：贴图要和格子对得上")
            for use in [DrawnShape.Use.eat, .ride] {
                let form = try XCTUnwrap(DrawnForm.make(ink.ink, use), name)
                XCTAssertNotNil(DrawnToy(id: name, ink: ink, form: form, at: .zero, yaw: 0, isLush: false), name)
            }
        }
    }

    // MARK: 看得见

    /// 从镜头最低到最高的角度看，她画的每一处都朝着镜头，下半边不会被肚子挡住。
    func testEveryStrokeCanBeSeenFromAbove() throws {
        for k in Demo.scribbles.indices {
            let engine = PaperEngine(artID: "t", sheet: try XCTUnwrap(Food.sheet(nil)))
            Demo.scribble(k, on: engine)
            let name = Demo.scribbles[k].name, ink = try XCTUnwrap(DrawnInk(engine))
            for use in [DrawnShape.Use.eat, .ride] {
                let puff = try XCTUnwrap(DrawnShape(ink: ink.ink, use: use)?.puff())
                let drawn = puff.positions.indices.filter { i in
                    let column = Int(puff.uvs[i].x * Float(columns)), row = Int((1 - puff.uvs[i].y) * Float(rows))
                    return puff.positions[i].z > 0 && ink.ink[min(row, rows - 1) * columns + min(column, columns - 1)] > 0.3
                }
                XCTAssertGreaterThan(drawn.count, 50, name)
                for height in [0.14, 0.45, 0.6, 0.8, 1.309] as [Float] {
                    let left = height - DrawnToy.back(under: height), eye = SIMD3<Float>(0, sin(left), cos(left))
                    let least = drawn.map { simd_dot(puff.normals[$0], eye) }.min() ?? 0
                    XCTAssertGreaterThan(least, 0.2, "\(name)：从 \(height) 看下来有一笔看不见")
                }
            }
        }
    }

    /// 正对着、背对着镜头，都是顶上往远处仰，脚不离地。
    func testItLeansAwayFromTheCamera() throws {
        let engine = PaperEngine(artID: "t", sheet: try XCTUnwrap(Food.sheet(nil)))
        Demo.scribble(0, on: engine)
        let ink = try XCTUnwrap(DrawnInk(engine)), form = try XCTUnwrap(DrawnForm.make(ink.ink, .ride))
        for yaw in [0, Float.pi] {
            let toy = try XCTUnwrap(DrawnToy(id: "lean", ink: ink, form: form, at: .zero, yaw: yaw, isLush: false))
            toy.grow(to: 1)
            for _ in 0..<120 { toy.update(dt: 1.0 / 60, time: 0, eye: [0, 3, 4]) }
            XCTAssertGreaterThan(toy.back, 0.2)
            XCTAssertLessThan(toy.saddle.z, -0.05, "朝 \(yaw)")
            XCTAssertGreaterThan(toy.saddle.y, 0.2)
        }
    }

    // MARK: 地方

    func testTheLapIsARing() {
        let lap = Lap(center: [1, 2], half: [1.9, 1], turn: 0), start = lap.at(0), later = lap.at(lap.length)
        XCTAssertEqual(start.spot.x, 1, accuracy: 0.01)
        XCTAssertEqual(start.spot.y, 3, accuracy: 0.01)
        XCTAssertEqual(Geo.distance(start.spot, later.spot), 0, accuracy: 0.01)
        XCTAssertEqual(start.heading, 0, accuracy: 0.05, "先往画面右边走，正面朝着她")
        for k in 0..<100 {
            let step = Geo.distance(lap.at(Float(k) * 0.05).spot, lap.at(Float(k + 1) * 0.05).spot)
            XCTAssertEqual(step, 0.05, accuracy: 0.01)
        }
    }

    /// 有小动物走路的每个世界，每一只都绕得开一圈。
    func testEveryWorldHasRoomForALap() throws {
        var worlds = 0
        for pack in WorldPack.bundled() {
            guard let land = pack.nav?.land else { continue }
            let walkers = pack.elements.filter { $0.kind == .actor && $0.behavior == "walk" }
            if !walkers.isEmpty { worlds += 1 }
            for one in walkers {
                let home = try XCTUnwrap(one.home), at = SIMD2<Float>(home[0], home[2])
                let cells = land.reachable(from: at, radius: min(0.35, land.clearance(at)))
                let lap = try XCTUnwrap(Lap.find(in: land, cells: cells, near: .zero, turn: 0, avoiding: []), "\(pack.id) \(one.id)")
                for p in lap.points { XCTAssertGreaterThan(land.clearance(p), 0.25, "\(pack.id) 绕到外面去了") }
            }
        }
        XCTAssertGreaterThanOrEqual(worlds, 6)
    }

    func testTheLapKeepsAwayFromParkedToys() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }), land = try XCTUnwrap(pack.nav).land
        let home = try XCTUnwrap(pack.element("rabbit")?.home), cells = land.reachable(from: [home[0], home[2]], radius: 0.3)
        let free = try XCTUnwrap(Lap.find(in: land, cells: cells, near: .zero, turn: 0, avoiding: [])), toy = Crowd(at: free.points[10], radius: 0.4)
        if let other = Lap.find(in: land, cells: cells, near: .zero, turn: 0, avoiding: [toy]) {
            for p in other.points { XCTAssertGreaterThanOrEqual(Geo.distance(p, toy.at), 0.7) }
        }
    }

    // MARK: 真的在世界里

    private func toy(in world: World3D, _ use: DrawnShape.Use, at: SIMD3<Float>) throws -> DrawnToy {
        let engine = PaperEngine(artID: "t", sheet: try XCTUnwrap(Food.sheet(nil)))
        Demo.scribble(0, on: engine)
        let ink = try XCTUnwrap(DrawnInk(engine)), form = try XCTUnwrap(DrawnForm.make(ink.ink, use))
        return try XCTUnwrap(DrawnToy(id: "test", ink: ink, form: form, at: at, yaw: 0, isLush: false))
    }

    private func load(_ pack: WorldPack) async throws -> World3D {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let world = World3D(pack: pack, store: works)
        try await world.load()
        return world
    }

    /// 每个世界：任何两只都找得到面对面吃的地方，也有地方停。
    func testEveryWorldHasATable() async throws {
        for pack in WorldPack.bundled() where pack.elements.contains(where: { $0.kind == .actor && $0.behavior == "walk" }) {
            let world = try await load(pack), scene = DrawScene(world: world)
            let ids = pack.elements.filter { $0.kind == .actor && $0.behavior == "walk" }.map(\.id).filter { world.actors[$0] != nil }
            for pair in zip(ids, ids.dropFirst()).map({ [$0.0, $0.1] }) + ids.map({ [$0] }) {
                let table = try XCTUnwrap(scene.table(for: pair, wide: DrawnShape.bite), "\(pack.id) \(pair)")
                XCTAssertEqual(table.eaters.map(\.id), pair)
                for eater in table.eaters { XCTAssertGreaterThan(eater.reach, 0.05, "\(pack.id) \(eater.id)") }
            }
            let one = try toy(in: world, .ride, at: scene.floor(try XCTUnwrap(scene.center)))
            XCTAssertNotNil(scene.lot(for: one), "\(pack.id) 没地方停")
        }
    }

    /// 坐上去，绕完一圈，站回能走的地方；半路散场也会先回到地上。
    func testARideComesBackToTheGround() async throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }), world = try await load(pack)
        let scene = DrawScene(world: world), actor = try XCTUnwrap(world.actors["rabbit"]), lap = try XCTUnwrap(scene.lap(for: "rabbit"))
        world.draws = scene
        for isCutShort in [false, true] {
            let made = try toy(in: world, .ride, at: scene.floor(lap.at(0).spot))
            scene.add(made)
            made.grow(to: 1)
            made.line(up: lap)
            let riding = Riding(made, actor: actor, eye: scene.eye), role = Role(actor: actor, stories: world.stories, haste: 2)
            actor.enterStage(role)
            role.then(riding.step)
            var high: Float = 0, k = 0
            while !riding.isBack.isGiven, k < 1500 {
                world.update(dt: 1.0 / 30)
                high = max(high, actor.entity.position.y)
                if isCutShort, k == 60 { role.dismiss() }
                k += 1
            }
            XCTAssertTrue(riding.isBack.isGiven, "没有走完")
            XCTAssertGreaterThan(high, actor.home.y + 0.1, "没有坐上去")
            XCTAssertEqual(actor.entity.position.y, actor.home.y, accuracy: 0.03, "停在半空了")
            XCTAssertGreaterThan(try XCTUnwrap(pack.nav).land.clearance(actor.spot), 0)
            XCTAssertFalse(role.isLeaping)
            if isCutShort { XCTAssertLessThan(k, 120, "散场了还在绕") }
            made.leave()
        }
    }

    // MARK: 存档

    func testDrawingsSurviveARestart() throws {
        let store = DrawStore(works: works), sheet = try XCTUnwrap(Food.sheet(nil))
        var one = store.draft(in: "forest")
        let engine = store.open(one, sheet: sheet)
        Demo.scribble(0, on: engine)
        store.save(one, engine: engine)
        XCTAssertEqual(store.draft(in: "forest").id, one.id, "没画完的接着画")
        XCTAssertTrue(store.gallery(in: "forest").isEmpty)
        one.done = Date()
        store.save(one, engine: engine, done: true)
        store.keep(one)
        store.park(one.id, in: "forest", at: [1.5, -2])
        XCTAssertNotNil(store.picture(of: one))

        let later = DrawStore(works: works), back = try XCTUnwrap(later.parked(in: "forest").first)
        XCTAssertEqual(back.id, one.id)
        XCTAssertEqual(back.parked, [1.5, -2])
        XCTAssertNotNil(DrawnInk(later.open(back, sheet: sheet)), "她的画还在")
        XCTAssertNotEqual(later.draft(in: "forest").id, one.id, "画好的不再改，下次是新的一张")
        later.park(one.id, in: "forest", at: nil)
        XCTAssertTrue(later.parked(in: "forest").isEmpty)
        XCTAssertEqual(later.gallery(in: "forest").map(\.id), [one.id], "吃掉了，画还在")
        works.clearAll()
        later.forget()
        XCTAssertTrue(later.all(in: "forest").isEmpty, "家长清空作品时一起清掉")
    }

    func testOnlyAFewStayInTheWorld() {
        let store = DrawStore(works: works)
        for k in 0..<5 { store.keep(Drawn(world: "farm", made: Date(timeIntervalSince1970: Double(k)), done: Date(), parked: [Float(k), 0])) }
        XCTAssertEqual(store.parked(in: "farm").count, Drawn.most)
        XCTAssertEqual(store.gallery(in: "farm").count, 5)
    }

    /// 以后加了新的一栏，现在存的照样读得出来。
    func testOldFilesStillOpen() throws {
        let one = try JSONDecoder().decode(Drawn.self, from: Data(#"{"id":"a","world":"farm","made":0}"#.utf8))
        XCTAssertNil(one.done)
        XCTAssertNil(one.parked)
    }
}
