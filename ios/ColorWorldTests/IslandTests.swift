import RealityKit
import XCTest
@testable import ColorWorld

@MainActor
final class IslandTests: XCTestCase {
    private var content: IslandContent!

    override func setUp() async throws { content = try XCTUnwrap(IslandContent.bundled) }

    private var empty: IslandGrid { content.grid }
    private var house: IslandGrid { .sample(content.grid) }

    private func temporary() -> ArtStore { ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    // MARK: 内容

    func testEveryPieceHasARuleAndAPaper() throws {
        XCTAssertEqual(Set(content.kinds), Set(IslandKind.allCases).subtracting([.thing]))
        for name in content.pieces.map(\.kind) + ["ground"] {
            let food = try XCTUnwrap(content.food(name)), sheet = try XCTUnwrap(Food.sheet(food), name)
            XCTAssertFalse(sheet.inside.isEmpty, "\(name) 没有能涂的地方")
        }
        let packs = WorldPack.bundled()
        for key in content.animals {
            let parts = key.split(separator: "/").map(String.init)
            let element = packs.first { $0.id == parts[0] }?.element(parts[1])
            XCTAssertNotNil(element?.file, "没有这只小动物：\(key)")
            XCTAssertNotNil(element?.spoken, key)
        }
    }

    func testEveryNoiseIsInTheApp() {
        let sound = Sound()
        for name in IslandPlay.noises { XCTAssertTrue(sound.has(name), "没有声音 \(name)") }
    }

    // MARK: 放和拿

    func testPutAndTake() {
        var g = empty
        let c = IslandCell(4, 0, 4)
        XCTAssertTrue(g.put(IslandPiece(kind: .block), at: c))
        XCTAssertFalse(g.put(IslandPiece(kind: .block), at: c), "同一格放了两块")
        XCTAssertFalse(g.put(IslandPiece(kind: .block), at: IslandCell(-1, 0, 0)))
        XCTAssertFalse(g.put(IslandPiece(kind: .block), at: IslandCell(0, g.height, 0)))
        XCTAssertNotNil(g.take(c))
        XCTAssertEqual(g, empty)
    }

    func testTheIslandFillsUpAndStops() {
        let g = IslandGrid.full(empty)
        XCTAssertEqual(g.pieces.count, content.most, "演示用的满岛没有放满")
        var more = g
        for y in 0..<g.height { for x in 0..<g.size { for z in 0..<g.size { XCTAssertFalse(more.put(IslandPiece(kind: .block), at: IslandCell(x, y, z))) } } }
        XCTAssertEqual(more, g)
    }

    /// 门装在墙上，自己转到能穿过墙的方向。
    func testDoorsTurnToGoThroughTheWall() {
        var g = empty
        g.put(IslandPiece(kind: .door, turn: 0), at: IslandCell(4, 0, 4))
        g.put(IslandPiece(kind: .block), at: IslandCell(3, 0, 4))
        XCTAssertEqual(g[IslandCell(4, 0, 4)]?.turn, 1)
        XCTAssertEqual(g.turn(for: .door, at: IslandCell(2, 0, 4), away: 0), 1)
    }

    /// 楼梯靠着平台，朝平台上去。
    func testStairsClimbOntoWhatIsBesideThem() {
        var g = empty
        g.put(IslandPiece(kind: .block), at: IslandCell(4, 0, 4))
        XCTAssertEqual(g.turn(for: .stairs, at: IslandCell(5, 0, 4), away: 0), 2)
        XCTAssertEqual(g.turn(for: .stairs, at: IslandCell(4, 0, 3), away: 0), 1)
    }

    /// 楼梯接着往上、并排，都朝着同一边。
    func testStairsFollowTheStairsBeforeThem() {
        var g = empty
        g.put(IslandPiece(kind: .stairs, turn: 0), at: IslandCell(3, 0, 4))
        g.put(IslandPiece(kind: .block), at: IslandCell(4, 0, 4))
        XCTAssertEqual(g.turn(for: .stairs, at: IslandCell(4, 1, 4), away: 3), 0, "没接着往上")
        XCTAssertEqual(g.turn(for: .stairs, at: IslandCell(3, 0, 5), away: 3), 0, "没并排")
    }

    /// 有方向的都转得动，转一圈回到原来；没有方向的点了照样往上放。
    func testThingsWithADirectionTurn() {
        let c = IslandCell(4, 0, 4)
        for kind in [IslandKind.stairs, .door, .fence, .thing] {
            var g = empty
            g.put(IslandPiece(kind: kind, turn: 2, thing: kind == .thing ? "a/b" : nil), at: c)
            var seen: Set<Int> = []
            for _ in 0..<4 {
                guard let to = g.turned(c) else { return XCTFail("\(kind) 转不动") }
                g.turn(c, to: to)
                seen.insert(to)
            }
            XCTAssertEqual(seen.count, 4)
            XCTAssertEqual(g[c]?.turn, 2)
        }
        for kind in [IslandKind.block, .window, .roof] {
            var g = empty
            g.put(IslandPiece(kind: kind), at: c)
            XCTAssertNil(g.turned(c))
        }
    }

    /// 墙上的门只换一边开，不会横过来堵住；旁边再放东西也不转回去。
    func testADoorInAWallKeepsItsWayThrough() throws {
        var g = house
        let door = IslandCell(3, 0, 5)
        let old = try XCTUnwrap(g[door]?.turn), to = try XCTUnwrap(g.turned(door))
        XCTAssertNotEqual(to, old)
        g.turn(door, to: to)
        XCTAssertNotNil(g.path(from: IslandCell(3, 0, 7), to: IslandCell(3, 0, 3)), "门堵住了")
        g.take(IslandCell(2, 0, 5))
        g.put(IslandPiece(kind: .block), at: IslandCell(2, 0, 5))
        XCTAssertEqual(g[door]?.turn, to)
    }

    /// 四面墙围好，点一下就盖好整片屋顶；拿走也是一整片。
    func testOneTapRoofsTheWholeRoom() {
        let g = house, roofs = g.pieces.filter { $0.value.kind == .roof }
        XCTAssertEqual(roofs.count, 25)
        XCTAssertEqual(g.whole(IslandCell(3, 1, 3)).count, 25)
        XCTAssertEqual(g.rooms().count, 1)
        XCTAssertEqual(g.rooms().first?.inside.count, 9)
        var open = g
        open.take(IslandCell(2, 0, 1))
        XCTAssertTrue(open.rooms().isEmpty, "墙破了个洞还算屋子")
    }

    // MARK: 手指

    func testTappingTheGroundAndTheTopOfABlock() throws {
        var g = empty
        let c = IslandCell(4, 0, 6), eye = SIMD3<Float>(3, 9, 12)
        func tap(_ p: SIMD3<Float>) throws -> IslandHit { try XCTUnwrap(g.hit(from: eye, along: p - eye)) }
        XCTAssertEqual(try tap(g.floor(c)).beside, c)
        g.put(IslandPiece(kind: .block), at: c)
        let top = try tap(g.floor(c) + SIMD3(0, 1, 0))
        XCTAssertEqual(top.cell, c)
        XCTAssertEqual(top.beside, c.above)
        XCTAssertTrue(top.isTop)
        XCTAssertNil(g.hit(from: eye, along: SIMD3(0, 1, 0)))
    }

    /// 画面上的位置和手指的方向是一对反着的算法，对不上就会点歪。
    func testTheScreenAndTheFingerAgree() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let scene = IslandScene(content: content, grid: empty)
        scene.viewSize = CGSize(width: 1180, height: 820)
        for c in [IslandCell(0, 0, 0), IslandCell(9, 0, 9), IslandCell(4, 0, 5), IslandCell(0, 0, 9)] {
            let p = try XCTUnwrap(scene.screen(scene.grid.floor(c)))
            XCTAssertEqual(scene.hit(at: p)?.beside, c)
        }
    }

    // MARK: 走路

    /// 走到哪一步都不在墙里，门只能顺着穿，楼梯只能顺着上下。
    func testAnimalsNeverWalkThroughWalls() {
        for g in [house, IslandGrid.full(empty)] {
            for start in [IslandCell(3, 0, 6), IslandCell(9, 0, 9)] where g.canStand(start) {
                for c in g.reach(from: start).keys {
                    let kind = g[c]?.kind
                    XCTAssertTrue(kind == nil || kind == .door || kind == .stairs, "站在 \(String(describing: kind)) 里")
                    for n in g.steps(from: c) {
                        XCTAssertTrue(g.steps(from: n).contains(c), "过得去回不来：\(c) → \(n)")
                        XCTAssertEqual(abs(c.x - n.x) + abs(c.z - n.z), 1, "斜着走会穿墙角")
                        for t in stride(from: Float(0), through: 1, by: 0.1) {
                            let p = IslandPlan.spot(from: c, to: n, t, in: g) + SIMD3(Float(g.size) / 2, 0.3, Float(g.size) / 2)
                            let on = IslandCell(Int(p.x), Int(p.y), Int(p.z))
                            XCTAssertFalse(g[on]?.kind.isFull == true, "从 \(c) 到 \(n) 时身子在墙里")
                        }
                    }
                }
            }
        }
    }

    func testAnimalsEnterTheHouseAndClimbTheStairs() throws {
        let g = house, start = IslandCell(3, 0, 7), bed = IslandCell(3, 0, 3)
        let way = try XCTUnwrap(g.path(from: start, to: bed))
        XCTAssertTrue(way.contains(IslandCell(3, 0, 5)), "没从门进")
        XCTAssertNotNil(g.path(from: start, to: IslandCell(8, 2, 3)), "上不了两层楼")
        XCTAssertEqual(IslandPlan.make(in: g, from: start, taken: [], dice: (0, 0.5))?.aim, .sleep)
        XCTAssertEqual(IslandPlan.make(in: g, from: start, taken: [], dice: (0.6, 0))?.goal.y, 2)
    }

    /// 她把方块放在小动物站的地方：有别处可以站。
    func testAnimalsHopAwayWhenTheirSpotIsTaken() throws {
        var g = empty
        let c = IslandCell(4, 0, 4)
        g.put(IslandPiece(kind: .block), at: c)
        let to = try XCTUnwrap(g.refuge(near: c, besides: [c.next(0)]))
        XCTAssertTrue(g.canStand(to))
        XCTAssertNotEqual(to, c.next(0))
    }

    // MARK: 形状

    /// 每样东西都至少有一处把整张画露全：她画的一笔不少。
    func testEveryPieceShowsTheWholePicture() {
        for kind in IslandKind.allCases where kind != .thing {
            var g = empty
            let c = IslandCell(4, 0, 4)
            g.put(IslandPiece(kind: kind), at: c)
            let shape = kind == .door ? IslandShape.leaf : IslandShape.make([c], in: g)
            XCTAssertFalse(shape.isEmpty)
            // 把每个三角形铺到画上，数哪些格子盖得到
            let n = 40
            var seen = Set<Int>()
            for t in stride(from: 0, to: shape.indices.count, by: 3) {
                let p = (0..<3).map { shape.uvs[Int(shape.indices[t + $0])] }
                func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ q: SIMD2<Float>) -> Float { (b.x - a.x) * (q.y - a.y) - (b.y - a.y) * (q.x - a.x) }
                guard abs(side(p[0], p[1], p[2])) > 1e-6 else { continue }
                for i in 0..<(n * n) where !seen.contains(i) {
                    let q = SIMD2((Float(i % n) + 0.5) / Float(n), (Float(i / n) + 0.5) / Float(n))
                    let s = [side(p[0], p[1], q), side(p[1], p[2], q), side(p[2], p[0], q)]
                    if s.allSatisfy({ $0 >= -1e-5 }) || s.allSatisfy({ $0 <= 1e-5 }) { seen.insert(i) }
                }
            }
            XCTAssertEqual(seen.count, n * n, "\(kind.rawValue) 只露出了画的一部分")
        }
    }

    /// 托盘里的小图：每种都画得出来、互相不一样，她涂的颜色看得见。
    func testTrayIconsShowTheRealThing() throws {
        var seen: [Data] = []
        for kind in content.kinds {
            let picture = try XCTUnwrap(engine(kind.rawValue, "#ff3b30").textureImage(scale: 1, ink: Toy.warm).flatMap { IslandStore.cut($0, square: content.square, side: 256) })
            let icon = try XCTUnwrap(IslandIcon.draw(kind, picture: picture), kind.rawValue)
            let data = try XCTUnwrap(icon.dataProvider?.data) as Data
            var filled = 0, red = 0
            for i in stride(from: 0, to: data.count, by: 4) where data[i + 3] > 200 {
                filled += 1
                if Int(data[i]) > Int(data[i + 1]) * 2 { red += 1 }
            }
            XCTAssertGreaterThan(filled, icon.width * icon.height / 5, "\(kind) 太小")
            XCTAssertLessThan(filled, icon.width * icon.height * 9 / 10, "\(kind) 看不出形状")
            if ["block", "door", "window", "roof", "stairs", "fence"].contains(kind.rawValue) { XCTAssertGreaterThan(red, filled / 40, "\(kind) 没有她涂的颜色") }
            XCTAssertFalse(seen.contains(data))
            if kind == .fence {
                // 正面看：宽的比高的长，不是一根细棍
                let on = (0..<icon.width * icon.height).filter { data[$0 * 4 + 3] > 200 }
                let xs = on.map { $0 % icon.width }, ys = on.map { $0 / icon.width }
                XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0), "栅栏侧过去了")
            }
            seen.append(data)
        }
        XCTAssertNil(IslandIcon.draw(.thing, picture: try XCTUnwrap(IslandStore.cut(try XCTUnwrap(engine("block", "#ff3b30").textureImage(scale: 1)), square: content.square, side: 64))))
    }

    func testShapesAreSound() {
        let g = IslandGrid.full(empty), all = IslandShape.make(Array(g.pieces.keys), in: g)
        XCTAssertLessThan(all.indices.count / 3, 150_000, "放满时面太多")
        XCTAssertEqual(all.positions.count, all.uvs.count)
        XCTAssertEqual(all.positions.count, all.normals.count)
        XCTAssertTrue(all.indices.allSatisfy { Int($0) < all.positions.count })
        for i in all.positions.indices {
            let p = all.positions[i], n = all.normals[i]
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite && p.y >= -0.001)
            XCTAssertEqual((n * n).sum(), 1, accuracy: 0.02)
        }
    }

    // MARK: 存档

    func testTheIslandIsSavedAsItWas() throws {
        let works = temporary(), store = IslandStore(works: works), skin = IslandSkin(id: "a1", kind: "door", color: "#0a84ff")
        let g = IslandGrid.sample(empty, skins: [.door: "a1"])
        let strange = [IslandSave.Item(at: IslandCell(0, 4, 0), kind: "rocket")]
        store.keep(IslandSave(grid: g, skins: [skin], ground: "g1", strange: strange))
        store.flush()
        let back = IslandStore(works: works).load(), found = back.unpack(into: empty)
        XCTAssertEqual(found.grid, g)
        XCTAssertEqual(found.strange, strange, "不认得的东西弄丢了")
        XCTAssertEqual(back.skins, [skin])
        XCTAssertEqual(back.ground, "g1")
    }

    /// 岛从 10 格变大以后：旧存档里的东西一样不少，都还在原来的地方、原来的方向，花纹也在。
    func testABiggerIslandKeepsEverythingWhereItWas() throws {
        let small = IslandGrid(size: 10, height: 5, most: 300, mostThings: 16)
        XCTAssertGreaterThan(empty.size, small.size)
        XCTAssertEqual((empty.size - small.size) % 2, 0, "多出来的要两边一样多，不然会挪半格")
        XCTAssertGreaterThanOrEqual(empty.height, small.height)
        XCTAssertGreaterThanOrEqual(empty.most, small.most)
        XCTAssertGreaterThanOrEqual(empty.mostThings, small.mostThings)
        let skins = [IslandSkin(id: "a", kind: "block"), IslandSkin(id: "d", kind: "door")]
        var things = IslandGrid.sample(small, skins: [.block: "a", .door: "d"])
        for x in 0..<10 { XCTAssertTrue(things.put(IslandPiece(kind: .thing, turn: x % 4, thing: "forest/tree1"), at: IslandCell(x, 0, 9))) }
        for old in [things, IslandGrid.full(small, skins: [.block: "a", .door: "d"])] {
            // 旧版本写的就是格子自己的坐标
            var save = IslandSave()
            save.skins = skins
            save.pieces = old.pieces.map { IslandSave.Item(at: $0.key, kind: $0.value.kind.rawValue, turn: $0.value.turn, skin: $0.value.skin, thing: $0.value.thing) }
            let read = try JSONDecoder().decode(IslandSave.self, from: JSONEncoder().encode(save)), found = read.unpack(into: empty)
            XCTAssertTrue(found.strange.isEmpty)
            XCTAssertEqual(found.grid.pieces.count, old.pieces.count)
            let m = empty.margin
            for (c, piece) in old.pieces {
                let now = IslandCell(c.x + m, c.y, c.z + m)
                XCTAssertEqual(found.grid[now], piece)
                XCTAssertEqual(found.grid.floor(now), old.floor(c), "挪了地方")
            }
            // 再存、再读还是一样，坐标没有越存越偏
            let again = IslandSave(grid: found.grid, skins: skins, ground: nil, strange: found.strange)
            XCTAssertEqual(Set(again.pieces.map(\.at)), Set(save.pieces.map(\.at)))
            XCTAssertEqual(again.unpack(into: empty).grid, found.grid)
        }
    }

    /// 新多出来的地方也放得了、存得下。
    func testTheNewLandIsSavedToo() throws {
        var g = empty
        for c in [IslandCell(0, 0, 0), IslandCell(g.size - 1, 0, g.size - 1), IslandCell(0, 0, g.size - 1)] { XCTAssertTrue(g.put(IslandPiece(kind: .stairs, turn: 3), at: c)) }
        let save = IslandSave(grid: g, skins: [], ground: nil, strange: [])
        XCTAssertEqual(try JSONDecoder().decode(IslandSave.self, from: JSONEncoder().encode(save)).unpack(into: empty).grid, g)
    }

    /// 缩到头看得见整座岛，也凑得近；四个角都走得到。
    func testTheWholeIslandFitsAndEveryCornerIsReachable() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let scene = IslandScene(content: content, grid: empty)
        scene.viewSize = CGSize(width: 1180, height: 820)
        let middle = SIMD2<Float>(590, 410)
        func pinch(_ factor: Float, _ times: Int) {
            scene.grab()
            for _ in 0..<times { scene.pinch(by: factor, from: middle, to: middle) }
            scene.release(still: true)
            for _ in 0..<120 { scene.update(dt: 1 / 60) }
        }
        pinch(0.8, 20)
        let n = empty.size - 1
        // 托盘从 585 往下，上面一排按钮到 82；转到哪一面都不能挡住岛角
        func check(_ name: String) throws {
            for c in [IslandCell(0, 0, 0), IslandCell(n, 0, 0), IslandCell(0, 0, n), IslandCell(n, 0, n)] {
                let p = try XCTUnwrap(scene.screen(empty.floor(c)))
                XCTAssertTrue(p.x > 80 && p.x < 1100 && p.y > 82 && p.y < 575, "\(name) \(c) 被挡住了：\(p)")
            }
        }
        for k in 0..<8 {
            try check("缩到头，转了 \(k) 次")
            scene.grab()
            scene.twist(by: .pi / 4)
            scene.release(still: true)
            for _ in 0..<60 { scene.update(dt: 1 / 60) }
        }
        scene.look(at: scene.overview, seconds: 0)
        try check("飞到全景")
        let before = scene.driver.pose
        scene.grab()
        scene.release(still: true)
        scene.update(dt: 1 / 60)
        XCTAssertEqual(scene.driver.pose.target.y, before.target.y, accuracy: 0.05, "一碰就跳")
        pinch(1.3, 20)
        XCTAssertLessThan(scene.driver.pose.distance, 1.5)
        for corner in [SIMD3<Float>(-11, 0, -11), SIMD3<Float>(11, 0, 11)] {
            scene.look(at: CameraPose(target: corner * (Float(empty.size) / 24), distance: 8, pitch: -0.6, yaw: 0.5), seconds: 0)
            XCTAssertEqual(scene.driver.pose.target.x, corner.x * (Float(empty.size) / 24), accuracy: 0.01)
        }
    }

    /// 转方向、放下时，旧的等新的画出来了才撤：哪一刻都至少有一份已经在那儿两帧了。连着点也一样。
    func testTurningNeverBlinks() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        for kind in [IslandKind.stairs, .door] {
            let c = IslandCell(5, 0, 5)
            var grid = empty
            XCTAssertTrue(grid.put(IslandPiece(kind: kind), at: c))
            let scene = IslandScene(content: content, grid: empty)
            scene.show(grid)
            var last: [Set<String>] = []
            func run(_ frames: Int) {
                for _ in 0..<frames {
                    scene.update(dt: 1 / 30)
                    last.append(scene.copies(of: c))
                    guard last.count > 2 else { continue }
                    XCTAssertFalse(last[last.count - 1].intersection(last[last.count - 2]).intersection(last[last.count - 3]).isEmpty, "\(kind) 第 \(last.count) 帧空了一下")
                }
            }
            run(30)
            XCTAssertEqual(last.last, ["patch"])
            for pause in [30, 4, 1, 12, 30] {
                grid.turn(c, to: ((grid[c]?.turn ?? 0) + 1) % 4)
                scene.show(grid)
                run(pause)
            }
            XCTAssertEqual(last.last, ["patch"], "动完了没收好")
        }
    }

    func testAnOldOrEmptySaveStillOpens() throws {
        let old = try JSONDecoder().decode(IslandSave.self, from: Data(#"{"pieces": [{"at": [1, 0, 2], "kind": "block"}]}"#.utf8))
        XCTAssertEqual(old.unpack(into: empty).grid.pieces.count, 1)
        XCTAssertTrue(IslandStore(works: temporary()).load().pieces.isEmpty)
    }

    /// 画过的花纹存得下、读得回，每一笔都在。
    func testASkinKeepsHerPainting() throws {
        let store = IslandStore(works: temporary()), food = try XCTUnwrap(content.food("block")), sheet = try XCTUnwrap(Food.sheet(food))
        let engine = store.open("s1", sheet: sheet)
        Demo.paint(engine, colors: ["#0a84ff"], scribble: true)
        store.save("s1", engine: engine)
        XCTAssertNotNil(store.picture("s1", square: content.square, side: 128))
        XCTAssertFalse(store.open("s1", sheet: sheet).isBlank)
        XCTAssertEqual(engine.mainColor(), "#0a84ff")
    }

    // MARK: 请她放东西

    private let nouns = [IslandWish.Noun(word: "door", zh: "门"), IslandWish.Noun(word: "stairs", zh: "楼梯", isMany: true),
                         IslandWish.Noun(word: "tree", zh: "树", hasColor: false)]

    func testAnimalsOnlyAskWithWordsSheHasHeard() {
        XCTAssertNil(IslandWish.make(nouns, heard: { _ in 0 }, dice: (0.5, 0.5, 0.5)))
        let known: Set<String> = ["door", "color:blue"]
        for a in stride(from: Float(0), to: 1, by: 0.1) {
            for b in stride(from: Float(0), to: 1, by: 0.1) {
                let wish = IslandWish.make(nouns, heard: { known.contains($0) ? 1 : 0 }, dice: (a, b, a))
                XCTAssertEqual(wish?.word, "door")
                XCTAssertEqual(wish?.count, 1)
                if b >= 0.35 { XCTAssertEqual(wish?.color, "blue") }
            }
        }
    }

    func testWhatTheySay() {
        XCTAssertEqual(IslandWish.phrase("door", isMany: false, color: "blue"), "a blue door")
        XCTAssertEqual(IslandWish.phrase("stairs", isMany: true, color: "red"), "red stairs")
        XCTAssertEqual(IslandWish.phrase("house", isMany: false, color: "orange"), "an orange house")
        XCTAssertEqual(IslandWish.phrase("window", isMany: false, color: nil, count: 3), "three windows")
        XCTAssertEqual(content.lines.ask.filled("a blue door", "蓝色的门", who: "兔子").en, "I want a blue door, please!")
    }

    /// 别的东西、别的颜色不算数，也不算错；够数了才谢谢她。
    func testAWishIsGrantedByWhatItAskedFor() {
        let c = IslandCell(4, 0, 4)
        var wish = IslandWish(word: "door", zh: "门", isMany: false, color: "blue")
        XCTAssertFalse(wish.got("window", color: "blue", at: c))
        XCTAssertFalse(wish.got("door", color: "red", at: c))
        XCTAssertTrue(wish.got("door", color: "blue", at: c))
        XCTAssertTrue(wish.isGranted)
        var many = IslandWish(word: "tree", zh: "树", isMany: false, count: 2)
        XCTAssertTrue(many.got("tree", color: "green", at: c))
        XCTAssertFalse(many.isGranted, "要两棵只放了一棵")
        XCTAssertEqual(many.morePhrase, "one more tree")
        XCTAssertEqual(many.moreChinese, "一棵树")
        many.keep { $0 != c }
        XCTAssertEqual(many.left, 2, "拿走了还算数")
        XCTAssertEqual(many.morePhrase, "two more trees")
        XCTAssertTrue(many.got("tree", color: "green", at: c))
        XCTAssertTrue(many.got("tree", color: nil, at: c.next(0)))
        XCTAssertTrue(many.isGranted)
    }

    // MARK: 再打开、吃力的时候

    /// 重开以后手里还拿着最近画的那张；旧存档没记，拿最后加的。
    func testTheLatestSkinIsInHandAfterReopening() throws {
        let skins = [IslandSkin(id: "a", kind: "door"), IslandSkin(id: "b", kind: "door"), IslandSkin(id: "r", kind: "roof")]
        var save = IslandSave(grid: empty, skins: skins, ground: nil, strange: [], latest: ["door": "a", "fence": "lost"])
        save = try JSONDecoder().decode(IslandSave.self, from: JSONEncoder().encode(save))
        XCTAssertEqual(save.hands, [.door: "a", .roof: "r"])
        save.latest = nil
        XCTAssertEqual(save.hands, [.door: "b", .roof: "r"])
    }

    func testDetailDropsOnlyWhenItStaysSlow() {
        func run(_ ease: inout IslandEase, _ fps: Float, _ seconds: Float) { for _ in 0..<Int(fps * seconds) { _ = ease.add(1 / fps) } }
        var ease = IslandEase()
        run(&ease, 60, 30)
        XCTAssertEqual(ease.level, .full)
        run(&ease, 15, 4)
        run(&ease, 60, 10)
        XCTAssertEqual(ease.level, .full, "只慢了一下就降了")
        XCTAssertFalse(ease.add(4), "停了一会儿不算慢")
        run(&ease, 15, 8)
        XCTAssertEqual(ease.level, .plain)
        run(&ease, 15, 30)
        XCTAssertEqual(ease.level, .bare)
        run(&ease, 60, 30)
        XCTAssertEqual(ease.level, .bare, "来回变")
    }

    // MARK: 手指搭东西

    func testDraggingMakesAStraightRow() {
        var g = empty
        let a = IslandCell(4, 0, 6)
        XCTAssertEqual(g.row(from: a, toX: 7, z: 7).map(\.x), [4, 5, 6, 7])
        XCTAssertEqual(g.row(from: a, toX: 3, z: 3).map(\.z), [6, 5, 4, 3], "往回拖也行")
        XCTAssertEqual(g.row(from: a, toX: 4, z: 6), [a])
        XCTAssertEqual(g.row(from: a, toX: 999, z: 6).count, g.size - 4, "到岛边就停")
        g.put(IslandPiece(kind: .block), at: IslandCell(6, 0, 6))
        XCTAssertEqual(g.row(from: a, toX: 9, z: 6).count, 2, "碰到东西就停")
        XCTAssertEqual(g.row(from: IslandCell(6, 0, 6), toX: 9, z: 6), [])
    }

    func testMovingKeepsTheWayItFacesAndItsPicture() throws {
        var g = empty
        let a = IslandCell(4, 0, 6), b = IslandCell(8, 0, 6)
        g.put(IslandPiece(kind: .stairs, turn: 3, skin: "mine"), at: a)
        let moved = try XCTUnwrap(g.moving(a, to: b))
        XCTAssertNil(moved[a])
        XCTAssertEqual(moved[b], IslandPiece(kind: .stairs, turn: 3, skin: "mine"))
        XCTAssertNil(g.moving(a, to: a))
        g.put(IslandPiece(kind: .block), at: b)
        XCTAssertNil(g.moving(a, to: b), "有东西的地方挪不过去")
    }

    /// 拖一排、挪走、划着敲，每样都是一步；半路来了第二根手指，什么也没变。
    func testOneFingerBuildsMovesAndSmashes() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let (play, model) = island(temporary())
        play.scene.viewSize = CGSize(width: 1180, height: 820)
        func at(_ c: IslandCell, up: Float = 0) throws -> SIMD2<Float> { try XCTUnwrap(play.scene.screen(play.scene.grid.floor(c) + SIMD3(0, up, 0))) }
        let a = IslandCell(10, 0, 12), b = IslandCell(13, 0, 12), far = IslandCell(11, 0, 9)
        play.choose(.block)
        play.press(at: try at(a))
        XCTAssertTrue(play.scene.grid.pieces.isEmpty, "按着的时候还不算放下")
        XCTAssertEqual(Array(play.scene.ghostCells.keys), [a])
        play.letGo()
        XCTAssertTrue(play.scene.grid.pieces.isEmpty)
        XCTAssertFalse(play.canUndo)

        play.dragged(from: try at(a), to: try at(b))
        XCTAssertEqual(Set(play.scene.grid.pieces.keys), Set((10...13).map { IslandCell($0, 0, 12) }))
        XCTAssertTrue(play.scene.ghostCells.isEmpty)

        let row = play.scene.grid
        play.press(at: try at(b, up: 0.9))
        play.hold()
        XCTAssertNil(play.scene.grid[b], "拿起来了")
        play.letGo()
        XCTAssertEqual(play.scene.grid, row, "放回原处")
        play.dragged(from: try at(b, up: 0.9), to: try at(far) + SIMD2(0, 44), holding: true)
        XCTAssertNotNil(play.scene.grid[far])
        XCTAssertNil(play.scene.grid[b])
        XCTAssertEqual(play.ring, far)
        play.undo()
        XCTAssertEqual(play.scene.grid, row)

        play.toggle(.take)
        play.dragged(from: try at(a, up: 0.5), to: try at(b, up: 0.5))
        XCTAssertLessThan(play.scene.grid.pieces.count, 2)
        play.undo()
        XCTAssertEqual(play.scene.grid, row, "划一下敲掉的，撤销一次全回来")
        play.undo()
        XCTAssertTrue(play.scene.grid.pieces.isEmpty)
        play.close()
        withExtendedLifetime(model) {}
    }

    /// 离得远时点一下是走近，不会放歪；手机上一打开格子就比手指大。
    func testFarTapsComeCloserAndPhonesOpenCloser() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        for size in [CGSize(width: 1180, height: 820), CGSize(width: 852, height: 393), CGSize(width: 667, height: 375)] {
            let (play, model) = island(temporary()), scene = play.scene
            scene.viewSize = size
            XCTAssertGreaterThan(scene.cellPoints, 55, "\(size)")
            scene.look(at: scene.overview, seconds: 0)
            XCTAssertTrue(scene.isWide)
            play.tapped(at: SIMD2(Float(size.width) / 2, Float(size.height) / 2))
            XCTAssertTrue(scene.grid.pieces.isEmpty)
            XCTAssertFalse(scene.isWide)
            for _ in 0..<60 { scene.update(dt: 1 / 60) }
            XCTAssertGreaterThan(scene.cellPoints, 55, "\(size)")
            play.close()
            withExtendedLifetime(model) {}
        }
    }

    /// 给放好的东西画完花纹，手里还是在搭；草地也有地方画。
    func testPaintingAlwaysComesBackToBuilding() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let (play, model) = island(temporary())
        let c = IslandCell(4, 0, 4)
        var grid = empty
        grid.put(IslandPiece(kind: .block), at: c)
        play.demo(grid)
        play.toggle(.take)
        play.painted(IslandPaint(kind: "block", skin: "red", cells: [c]), engine: try engine("block", "#ff3b30"))
        XCTAssertEqual(play.tool, .build)
        XCTAssertEqual(play.scene.grid[c]?.skin, "red")
        XCTAssertTrue(play.canPaint(c))
        XCTAssertFalse(play.canPaint(c.above))
        play.painted(IslandPaint(kind: "ground", skin: "ground"), engine: try engine("ground", "#34c759"))
        XCTAssertNotNil(play.pictures["ground"])
        play.choose(.window)
        play.choose(.block)
        XCTAssertFalse(play.isPicking, "刚选中时不冒出来")
        play.choose(.block)
        XCTAssertTrue(play.isPicking, "再点一次，花纹冒出来")
        play.hold(nil, of: .block)
        XCTAssertFalse(play.isPicking)
        play.close()
        withExtendedLifetime(model) {}
    }

    // MARK: 放掉

    /// 离开小岛以后整座岛都放掉，不占着内存。
    func testTheIslandIsFreedAfterLeaving() async throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        weak var play: IslandPlay?
        weak var scene: IslandScene?
        let works = temporary(), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(store: works, book: LanguageBook(file: folder.appendingPathComponent("book.json")), packs: WorldPack.bundled(),
                             progressFile: folder.appendingPathComponent("progress.json"))
        do {
            let made = IslandPlay(content: content, app: model, works: works)
            await made.open()
            XCTAssertGreaterThan(made.scene.walkers.count, 0, "没有小动物来")
            made.demo(house)
            for _ in 0..<40 { made.scene.update(dt: 0.05) }
            made.close()
            play = made
            scene = made.scene
        }
        for _ in 0..<40 where play != nil || scene != nil { try await Task.sleep(nanoseconds: 250_000_000) }
        XCTAssertNil(play)
        XCTAssertNil(scene)
    }

    // MARK: 花纹不丢

    private func engine(_ kind: String, _ color: String) throws -> PaperEngine {
        let sheet = try XCTUnwrap(Food.sheet(try XCTUnwrap(content.food(kind))))
        // 第 1 块是外面的白纸，东西本身从第 2 块起，见 Toy.sheet
        return PaperEngine(artID: kind, sheet: sheet, fills: Dictionary(uniqueKeysWithValues: sheet.inside.map { (String($0), color) }))
    }

    private func island(_ works: ArtStore) -> (play: IslandPlay, model: AppModel) {
        let model = AppModel(store: works, book: LanguageBook(file: nil), packs: [], progressFile: nil)
        return (IslandPlay(content: content, app: model, works: works), model)
    }

    /// 花纹满了再画新的，然后一直撤销：撤回来的每一块都还穿着她画的，不变成白的。
    func testUndoNeverBringsBackABlankBlock() throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let (play, model) = island(temporary())
        let cells = (0..<content.mostSkins).map { IslandCell($0, 0, 0) }
        var grid = empty
        for c in cells { XCTAssertTrue(grid.put(IslandPiece(kind: .block), at: c)) }
        play.demo(grid)
        for (i, c) in cells.enumerated() { play.painted(IslandPaint(kind: "block", skin: "s\(i)", cells: [c]), engine: try engine("block", "#ff3b30")) }
        XCTAssertEqual(play.skins.count, content.mostSkins)
        var less = play.scene.grid
        less.take(cells[0])
        play.demo(less)
        play.painted(IslandPaint(kind: "block", skin: "new"), engine: try engine("block", "#34c759"))
        XCTAssertEqual(play.skins.count, content.mostSkins)
        while play.canUndo {
            play.undo()
            let known = Set(play.skins.map(\.id))
            for piece in play.scene.grid.pieces.values { if let skin = piece.skin { XCTAssertTrue(known.contains(skin), "\(skin) 撤回来变白了") } }
        }
        play.close()
        withExtendedLifetime(model) {}
    }

    /// 画到一半 App 被关掉：下次打开，那张花纹还在手上。
    func testAnUnfinishedSkinComesBack() async throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let works = temporary(), store = IslandStore(works: works)
        store.draft("half", engine: try engine("block", "#ff3b30"))
        store.keep(IslandSave(grid: empty, skins: [], ground: nil, strange: [], unfinished: IslandSkin(id: "half", kind: "block", color: nil)))
        store.flush()
        let (play, model) = island(works)
        await play.open()
        XCTAssertEqual(play.skins.map(\.id), ["half"])
        XCTAssertEqual(play.held[.block], "half")
        XCTAssertNotNil(play.pictures["half"])
        play.close()
        XCTAssertNil(IslandStore(works: works).load().unfinished)
        withExtendedLifetime(model) {}
    }
}
