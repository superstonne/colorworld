import XCTest
@testable import ColorWorld

@MainActor
final class ColorWorldTests: XCTestCase {
    private var pack: WorldPack!
    private var store: ArtStore!

    override func setUp() async throws {
        let packs = WorldPack.bundled()
        pack = try XCTUnwrap(packs.first { $0.id == "forest" }, "自带的生命森林读不出来")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)")
        store = ArtStore(root: root)
    }

    private var rabbit: WorldPack.Element { pack.element("rabbit")! }

    private func sheet(_ id: String) throws -> Sheet {
        try XCTUnwrap(pack.sheet(for: pack.element(id)!), "\(id) 的涂色纸读不出来")
    }

    // MARK: 内容包

    func testPackIsValidAndEveryElementHasASheet() throws {
        XCTAssertNoThrow(try pack.validate())
        for e in pack.elements {
            let s = try sheet(e.id)
            XCTAssertFalse(s.inside.isEmpty, "\(e.id) 没有可涂的块")
            XCTAssertGreaterThan(s.frame.width, 10, "\(e.id) 在纸上太小")
        }
    }

    func testBrokenPackIsRefused() throws {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("broken-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: pack.folder, to: copy)
        try FileManager.default.removeItem(at: copy.appendingPathComponent("sheets/rabbit/labels.bin"))
        XCTAssertThrowsError(try WorldPack.load(folder: copy))
    }

    func testTappingSceneryFindsIt() throws {
        let table = try XCTUnwrap(pack.hitTable())
        let r = try XCTUnwrap(pack.element("sun")?.rect)
        let center = CGPoint(x: r[0] + r[2] / 2, y: r[1] + r[3] / 2)
        let index = try XCTUnwrap(table.element(at: center))
        XCTAssertEqual(pack.elements[index].id, "sun")
    }

    // MARK: 涂色

    func testFillOnlyInsideTheElement() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet("rabbit"))
        XCTAssertFalse(engine.fill(at: CGPoint(x: 5, y: 5)), "纸角是元素外面，不能填")
        let region = try XCTUnwrap(engine.sheet.inside.first)
        let p = try XCTUnwrap(engine.sheet.point(in: region))
        XCTAssertTrue(engine.fill(at: p))
        XCTAssertEqual(engine.fills[String(region)], engine.color)
        XCTAssertTrue(engine.undo())
        XCTAssertTrue(engine.fills.isEmpty)
    }

    func testBrushNeverLeavesTheElement() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet("rabbit"))
        engine.tool = .pen
        engine.size = 46
        engine.stayInside = false
        engine.begin(at: CGPoint(x: 10, y: 300))
        engine.move(to: CGPoint(x: 790, y: 300))
        engine.end()
        let image = try XCTUnwrap(engine.brushImage())
        let pixels = try XCTUnwrap(RGBA(image))
        // 纸的最左边（元素外面）没有笔迹，兔子身体中间有
        XCTAssertEqual(pixels.alpha(x: 20, y: 600), 0)
        XCTAssertGreaterThan(pixels.alpha(x: Int(engine.sheet.frame.midX * 2), y: 600), 0, "从元素外面下笔，画进元素的部分要留下")
    }

    func testMainColorIsWhatSheUsedMost() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet("rabbit"))
        let body = try XCTUnwrap(rabbit.parts?.first { $0.id == "body" }?.regions)
        engine.color = "#ff8fa3"
        for r in body { engine.fill(at: try XCTUnwrap(engine.sheet.point(in: r))) }
        XCTAssertEqual(engine.mainColor(), "#ff8fa3")
        XCTAssertEqual(Voice.describe(word: "rabbit", color: "#ff8fa3"), "A pink rabbit!")
        XCTAssertEqual(Voice.describe(word: "apple", color: "#ff9f0a"), "An orange apple!")
        XCTAssertEqual(Voice.describe(word: "rabbit", color: "#ffd9b8"), "Rabbit!", "没教过的颜色只念名字")
    }

    // MARK: M1 验收：每一笔都在活过来的角色身上

    /// 把切开的部件按原位（静止姿态）拼回去，要和她画的整张图一模一样。
    func testEveryStrokeSurvivesTheCut() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet("rabbit"))
        Demo.paint(engine)
        let parts = Cutout.parts(of: engine, parts: rabbit.parts!, outputScale: PaperEngine.scale)
        XCTAssertEqual(Set(parts.map(\.id)), Set(rabbit.parts!.map(\.id)), "每个部件都要切出来")

        let original = try XCTUnwrap(RGBA(try XCTUnwrap(engine.composed())))
        // 父部件先画，子部件盖在上面，和 ActorNode 的叠放一致
        let order = depthOrder(rabbit.parts!)
        let canvas = try XCTUnwrap(Paper.makeContext(scale: PaperEngine.scale))
        for id in order {
            let part = try XCTUnwrap(parts.first { $0.id == id })
            let f = part.frame
            canvas.draw(part.image, in: CGRect(x: f.minX * 2, y: (Paper.size.height - f.maxY) * 2, width: f.width * 2, height: f.height * 2))
        }
        let rebuilt = try XCTUnwrap(RGBA(try XCTUnwrap(canvas.makeImage())))
        var differing = 0, painted = 0
        for y in stride(from: 0, to: 1200, by: 2) {
            for x in stride(from: 0, to: 1600, by: 2) where original.alpha(x: x, y: y) > 0 {
                painted += 1
                if original.distance(rebuilt, x: x, y: y) > 24 { differing += 1 }
            }
        }
        XCTAssertGreaterThan(painted, 1000)
        // 部件边缘的抗锯齿允许极少数像素有差别
        XCTAssertLessThan(Double(differing) / Double(painted), 0.003, "拼回去和原画不一样：\(differing)/\(painted)")
    }

    /// 耳朵转开以后，原来盖住的地方是头的颜色，不是空洞。
    func testNoHoleWhenAnEarTurns() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet("rabbit"))
        Demo.paint(engine)
        let parts = Cutout.parts(of: engine, parts: rabbit.parts!, outputScale: PaperEngine.scale)
        let head = try XCTUnwrap(parts.first { $0.id == "head" })
        let ear = try XCTUnwrap(rabbit.parts!.first { $0.id == "ear-front" })
        // 从耳根往上找到耳朵的第一个像素，再往里走几个像素：那里属于耳朵，
        // 但头的图里也要有颜色，耳朵转开时才不会露出空洞
        let labels = engine.sheet.art.labels, w = TracedArt.width
        let x = Int(ear.pivot[0] * 2)
        var y = Int(ear.pivot[1] * 2)
        while y > 0, !ear.regions.contains(Int(labels[y * w + x])) { y -= 1 }
        y -= 4
        XCTAssertTrue(ear.regions.contains(Int(labels[y * w + x])), "测试点要落在耳朵上")
        let pixels = try XCTUnwrap(RGBA(head.image))
        let hx = x - Int(head.frame.minX * 2), hy = y - Int(head.frame.minY * 2)
        XCTAssertTrue(hy >= 0 && hy < pixels.height, "头的图要往耳朵里多铺一圈")
        XCTAssertGreaterThan(pixels.alpha(x: hx, y: max(0, hy)), 200, "耳根后面露出了空洞")
    }

    // MARK: 存取

    func testPaintingSurvivesRelaunch() throws {
        let s = try sheet("rabbit")
        let engine = store.open(world: "forest", element: "rabbit", sheet: s)
        Demo.paint(engine)
        let parts = Cutout.parts(of: engine, parts: rabbit.parts!, outputScale: 1)
        store.save(world: "forest", element: "rabbit", engine: engine, awake: true, parts: parts)
        store.flush()

        let again = ArtStore(root: store.root)
        let art = try XCTUnwrap(again.art(world: "forest", element: "rabbit"))
        XCTAssertTrue(art.isAwake)
        XCTAssertEqual(art.fills, engine.fills)
        XCTAssertNotNil(art.mainColor)
        let reopened = again.open(world: "forest", element: "rabbit", sheet: s)
        XCTAssertNotNil(reopened.brushImage(), "笔迹要能读回来")
        XCTAssertEqual(reopened.log.count, engine.log.count, "回放记录要能读回来")
        XCTAssertEqual(Set(again.parts(world: "forest", element: "rabbit").map(\.id)), Set(parts.map(\.id)))
    }

    func testSceneBuildsWithAwakeRabbit() throws {
        let engine = store.open(world: "forest", element: "rabbit", sheet: try sheet("rabbit"))
        Demo.paint(engine)
        let parts = Cutout.parts(of: engine, parts: rabbit.parts!, outputScale: 1)
        store.save(world: "forest", element: "rabbit", engine: engine, awake: true, parts: parts)
        store.flush()
        let scene = WorldScene(pack: pack, store: store, viewSize: CGSize(width: 1194, height: 834))
        let actor = try XCTUnwrap(scene.actors["rabbit"])
        XCTAssertTrue(actor.isAwake)
        XCTAssertEqual(actor.partNodes.count, rabbit.parts!.count)
    }

    // MARK: 工具

    private func depthOrder(_ parts: [WorldPack.Part]) -> [String] {
        var out: [String] = []
        func visit(_ parent: String?) {
            for p in parts where p.parent == parent {
                out.append(p.id)
                visit(p.id)
            }
        }
        visit(nil)
        return out
    }
}

/// 读像素用：BGRA 预乘，原点在左上。
struct RGBA {
    let data: [UInt8]
    let width, height: Int

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        data = bytes
    }

    func alpha(x: Int, y: Int) -> Int { Int(data[(y * width + x) * 4 + 3]) }

    func distance(_ other: RGBA, x: Int, y: Int) -> Int {
        let i = (y * width + x) * 4
        return (0..<4).map { abs(Int(data[i + $0]) - Int(other.data[i + $0])) }.max() ?? 0
    }
}
