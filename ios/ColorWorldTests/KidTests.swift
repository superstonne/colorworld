import XCTest
@testable import ColorWorld

/// 小人的规则：怎么走、怎么接动作、找路过桥、换发型衣服时画不丢。不加载模型。
@MainActor
final class KidTests: XCTestCase {
    private let seconds: [String: Float] = ["idle": 3, "idle2": 3, "walk": 1, "run": 0.67, "jump": 1.1, "wave": 1.8, "sit": 0.75, "sitting": 3, "stand": 0.67, "happy": 1.7]
    private let eye = SIMD2<Float>(0, 10)

    private func body() -> KidWalk { KidWalk(at: .zero, yaw: 0, seconds: seconds, stride: (0.63, 1.29)) }

    // MARK: 走

    func testWalkIsSmoothAndArrives() {
        var kid = body()
        kid.go([[3, 0, 0], [3, 0, -2]])
        var old = kid, clips: [String] = []
        for _ in 0..<600 {
            kid.step(1 / 60, eye: eye)
            XCTAssertLessThan(abs(kid.speed - old.speed), 0.13, "速度不突然变")
            XCTAssertLessThan(KidWalk.distance(kid.at, old.at), KidWalk.run / 60 + 0.001, "不瞬移")
            XCTAssertLessThan(abs(Geo.difference(old.yaw, kid.yaw)), KidWalk.turn / 60 + 0.001, "不突然转身")
            if clips.last != kid.clip.name { clips.append(kid.clip.name) }
            old = kid
        }
        XCTAssertLessThan(KidWalk.distance(kid.at, [3, 0, -2]), 0.01)
        XCTAssertTrue(kid.isFree)
        XCTAssertEqual(clips.first, "walk", "先走起来再跑")
        XCTAssertTrue(clips.contains("run"))
        XCTAssertTrue(["idle", "idle2"].contains(clips.last ?? ""))
    }

    func testShortWalkNeverRuns() {
        var kid = body()
        kid.go([[1, 0, 0]])
        for _ in 0..<240 {
            kid.step(1 / 60, eye: eye)
            XCTAssertNotEqual(kid.clip.name, "run")
        }
        XCTAssertLessThan(KidWalk.distance(kid.at, [1, 0, 0]), 0.01)
    }

    func testStopsBeforeActing() {
        var kid = body()
        kid.go([[5, 0, 0]])
        for _ in 0..<90 { kid.step(1 / 60, eye: eye) }
        XCTAssertGreaterThan(kid.speed, 1)
        let from = kid.at
        kid.perform([.jump])
        var speedAtJump: Float?
        for _ in 0..<180 {
            kid.step(1 / 60, eye: eye)
            if kid.act == .jump, speedAtJump == nil { speedAtJump = kid.speed }
        }
        XCTAssertLessThan(try XCTUnwrap(speedAtJump), 0.31)
        XCTAssertLessThan(KidWalk.distance(kid.at, from), 1, "刹住，不接着走到头")
    }

    func testSitsDownAndStandsUpBeforeWalking() {
        var kid = body(), clips: [String] = []
        func run(_ seconds: Float) {
            for _ in 0..<Int(seconds * 60) {
                kid.step(1 / 60, eye: SIMD2(10, 0))
                if clips.last != kid.clip.name { clips.append(kid.clip.name) }
            }
        }
        kid.perform([.sit])
        run(2)
        XCTAssertTrue(kid.isSeated)
        kid.go([[1, 0, 0]])
        run(4)
        XCTAssertEqual(Array(clips.prefix(4)), ["sit", "sitting", "stand", "walk"])
        XCTAssertLessThan(KidWalk.distance(kid.at, [1, 0, 0]), 0.01)
        // 正要坐下时又叫她走：坐完再站起来，不跳过去
        clips = []
        kid.perform([.sit])
        run(0.3)
        kid.go([[0, 0, 0]])
        run(4)
        XCTAssertEqual(Array(clips.filter { $0 != "sitting" }.prefix(2)), ["sit", "stand"])
    }

    func testRestsAfterAWhile() {
        var kid = body()
        for _ in 0..<Int(KidWalk.tired * 60 + 120) { kid.step(1 / 60, eye: SIMD2(10, 0)) }
        XCTAssertTrue(kid.isSeated)
    }

    func testTurnsToTheChildAfterStopping() {
        var kid = body()
        for _ in 0..<240 { kid.step(1 / 60, eye: SIMD2(-10, 0)) }
        XCTAssertLessThan(abs(Geo.difference(kid.yaw, .pi)), 0.02)
    }

    // MARK: 找路

    /// 中间一条河，左右两块地，桥横过去。
    private func island() throws -> KidRoute {
        let row = String(repeating: "9", count: 20) + String(repeating: "0", count: 10) + String(repeating: "9", count: 20)
        let grid = try XCTUnwrap(NavGrid(origin: [0, 0], cell: 0.1, unit: 0.05, rows: Array(repeating: row, count: 30)))
        return KidRoute(land: grid, bridge: [[1.9, 0, 1.5], [2.2, 0.3, 1.5], [2.5, 0.4, 1.5], [2.8, 0.3, 1.5], [3.1, 0, 1.5]], ground: 0)
    }

    func testCrossesTheBridge() throws {
        let route = try island(), path = route.plan(from: [0.5, 0, 0.5], to: [4.5, 2.5])
        XCTAssertLessThan(KidWalk.distance(try XCTUnwrap(path.last), [4.5, 0, 2.5]), 0.01)
        XCTAssertEqual(path.map(\.y).max(), 0.4)
        for p in path where p.x > 2.05 && p.x < 2.95 { XCTAssertGreaterThan(p.y, 0.2, "不从水里走") }
        // 回来走同一座桥
        XCTAssertEqual(route.plan(from: [4.5, 0, 2.5], to: [0.5, 0.5]).map(\.y).max(), 0.4)
        // 同一边不过桥
        XCTAssertEqual(route.plan(from: [0.5, 0, 0.5], to: [1.5, 2.5]).map(\.y).max(), 0)
    }

    func testStandsOnTheBridgeAndLeavesEitherWay() throws {
        let route = try island()
        XCTAssertEqual(route.plan(from: [0.5, 0, 0.5], to: [2.5, 1.5]).last, [2.5, 0.4, 1.5])
        let left = route.plan(from: [2.5, 0.4, 1.5], to: [0.5, 0.5]), right = route.plan(from: [2.5, 0.4, 1.5], to: [4.5, 0.5])
        XCTAssertLessThan(KidWalk.distance(try XCTUnwrap(left.last), [0.5, 0, 0.5]), 0.01)
        XCTAssertLessThan(left.map(\.x).max() ?? 9, 2.51)
        XCTAssertLessThan(KidWalk.distance(try XCTUnwrap(right.last), [4.5, 0, 0.5]), 0.01)
        XCTAssertGreaterThan(right.map(\.x).min() ?? 0, 2.49)
    }

    func testTapInTheRiverGoesToTheBank() throws {
        let end = try XCTUnwrap(try island().plan(from: [0.5, 0, 0.5], to: [2.3, 0.2]).last)
        XCTAssertLessThan(end.x, 2.01)
        XCTAssertEqual(end.y, 0)
    }

    // MARK: 要用真的内容和存档

    /// 森林里真的地图：从小屋门口走得到两边，过桥时在桥上。
    func testForestRoutes() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }), land = try XCTUnwrap(pack.nav?.land)
        let way = try XCTUnwrap(StoryPlan.load(folder: pack.folder)?.bridge?.way.map(\.vec3))
        let place = try XCTUnwrap(KidContent.bundled?.worlds["forest"]), route = KidRoute(land: land, bridge: way, ground: 0.011)
        let start = SIMD3<Float>(place.door.vec2.x, 0.011, place.door.vec2.y)
        XCTAssertLessThan(Geo.distance(try XCTUnwrap(route.plan(from: start, to: place.spot.vec2).last).flat, place.spot.vec2), 0.15)
        let over = route.plan(from: start, to: SIMD2(4.6, 0.2))
        XCTAssertGreaterThan(over.map(\.y).max() ?? 0, 0.8)
        XCTAssertGreaterThan(over.last?.x ?? 0, 4)
        for goal in place.goals { XCTAssertNotNil(pack.element(try XCTUnwrap(goal.to)), goal.id) }
    }

    // MARK: 内容

    func testEveryLookIsBundled() throws {
        let content = try XCTUnwrap(KidContent.bundled), folder = try XCTUnwrap(KidContent.folder)
        XCTAssertEqual(content.hairs.count, 4)
        XCTAssertEqual(content.outfits.count, 3)
        for hair in content.hairs {
            for outfit in content.outfits {
                let name = hair.id + "-" + outfit.id
                XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("models/\(name).usdz").path), name)
                let sheet = try XCTUnwrap(Sheet.load(id: name, folder: folder.appendingPathComponent("sheets/\(name)")), name)
                XCTAssertEqual(sheet.inside, Set([content.skin] + hair.regions + outfit.regions), name)
            }
        }
        for name in content.hairs.map({ "hair-" + $0.id }) + content.outfits.map({ "outfit-" + $0.id }) + Kids.Trick.allCases.map({ "act-" + $0.rawValue }) {
            XCTAssertNotNil(KidArt.image(name), name)
        }
        for move in ["idle", "idle2", "walk", "run", "jump", "wave", "sit", "sitting", "stand", "happy"] { XCTAssertGreaterThan(content.seconds[move] ?? 0, 0.3, move) }
        let commands = try XCTUnwrap(TalkContent.bundled).commands
        for trick in Kids.Trick.allCases { XCTAssertNotNil(commands.first { $0.id == trick.command }, trick.command) }
    }

    func testCommandsForTheKid() throws {
        let content = try XCTUnwrap(KidContent.bundled), able = content.commands(from: try XCTUnwrap(TalkContent.bundled).commands, in: "forest")
        XCTAssertEqual(able.map(\.id), ["hello", "jump", "run", "dance", "spin", "sit", "go-tree", "go-house"])
        let sayings = able.map { ($0.id, $0.hears) }
        XCTAssertEqual(TalkPlan.match(["Go to the tree"], among: sayings, wanted: "jump"), "go-tree")
        XCTAssertEqual(TalkPlan.match(["go to the house"], among: sayings, wanted: "jump"), "go-house")
        XCTAssertEqual(TalkPlan.match(["jump"], among: sayings, wanted: "hello"), "jump")
        // 小动物不会坐下，也不会被叫去树那儿
        for behavior in ["walk", "hop", "fly", "swim", "float", "dive"] { XCTAssertFalse(able.filter { ["sit", "go-tree"].contains($0.id) }.contains { $0.fits(behavior) }) }
    }

    // MARK: 换发型和衣服，画过的一笔不丢

    private func shelf() -> ArtStore { ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("kid-" + UUID().uuidString)) }

    /// 一块笔迹里不透明的像素数。
    private func ink(_ image: CGImage?) -> Int {
        guard let image, let context = Paper.makeContext(width: image.width, height: image.height), let data = context.data else { return 0 }
        context.draw(image, in: Paper.bounds(context))
        var count = 0
        for y in 0..<image.height {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<image.width where row[x] >> 24 > 128 { count += 1 }
        }
        return count
    }

    func testPaintSurvivesChangingClothes() throws {
        let content = try XCTUnwrap(KidContent.bundled), works = shelf(), store = KidStore(works: works, content: content)
        let first = store.look, hair = try XCTUnwrap(content.hairs.first { $0.id != first.hair }), outfit = try XCTUnwrap(content.outfits.first { $0.id != first.outfit })
        let engine = try XCTUnwrap(store.open())
        // 每一块都填色，再从头到脚画一笔，头发、脸、衣服、腿上都有
        for (region, p) in engine.sheet.points() where engine.sheet.inside.contains(region) {
            engine.color = "#ff8fa3"
            engine.fill(at: p)
        }
        engine.tool = .pen
        engine.color = "#0a84ff"
        engine.stayInside = false
        let f = engine.sheet.frame
        engine.begin(at: CGPoint(x: f.midX, y: f.minY + 4))
        for k in 1...30 { engine.move(to: CGPoint(x: f.midX + 10, y: f.minY + f.height * CGFloat(k) / 30)) }
        engine.end()
        let fills = engine.fills, before = ink(engine.brushImage())
        XCTAssertGreaterThan(before, 10_000)

        let changed = try XCTUnwrap(store.change(engine, hair: hair.id))
        XCTAssertEqual(changed.fills[String(content.skin)], "#ff8fa3", "皮肤的颜色跟着走")
        XCTAssertNil(changed.fills[String(hair.regions[0])], "新发型还没涂")
        let again = try XCTUnwrap(store.change(changed, outfit: outfit.id)), back = try XCTUnwrap(store.change(again, hair: first.hair, outfit: first.outfit))
        XCTAssertEqual(back.fills, fills)
        XCTAssertEqual(Double(ink(back.brushImage())), Double(before), accuracy: Double(before) * 0.02, "笔迹换回来还在")

        // 关掉 App 再打开也在
        store.save(back, isReady: true)
        _ = store.open()
        let next = KidStore(works: works, content: content)
        XCTAssertTrue(next.look.isReady)
        XCTAssertEqual(next.look.name, first.name)
        XCTAssertEqual(next.open()?.fills, fills)
        XCTAssertEqual(ink(next.open()?.brushImage()), ink(back.brushImage()))
    }

    func testSkinToneIsJustAFill() throws {
        let content = try XCTUnwrap(KidContent.bundled), engine = try XCTUnwrap(KidStore(works: shelf(), content: content).open())
        engine.color = content.tones[2]
        XCTAssertTrue(engine.fill(at: try XCTUnwrap(engine.sheet.points()[content.skin])))
        XCTAssertEqual(engine.fills, [String(content.skin): content.tones[2]])
        engine.undo()
        XCTAssertTrue(engine.isBlank)
    }
}

private extension SIMD3<Float> { var flat: SIMD2<Float> { SIMD2(x, z) } }
