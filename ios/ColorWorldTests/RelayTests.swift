import RealityKit
import XCTest
@testable import ColorWorld

/// 涂色接力：颜色怎么散、从画里取什么颜色、一个带出下一个。
@MainActor
final class RelayTests: XCTestCase {
    func testWashSpreadsFromTheCenterInHerColors() {
        var wash = WashInk()
        let red = SIMD3<Float>(1, 0, 0)
        wash.spread(at: SIMD2(1, 2), reach: 2, colors: [red])
        for _ in 0..<10 { _ = wash.step(1.0 / 30) }
        XCTAssertGreaterThan(wash.sample(SIMD2(1, 2)).w, 0.2)
        XCTAssertLessThan(wash.sample(SIMD2(1, 3.8)).w, 0.05, "波还没到那么远")
        for _ in 0..<120 { _ = wash.step(1.0 / 30) }
        XCTAssertGreaterThan(wash.sample(SIMD2(1, 3.8)).w, 0.1)
        XCTAssertEqual(wash.sample(SIMD2(-6, -6)).w, 0, "远处不染")
        let c = wash.sample(SIMD2(1, 2))
        XCTAssertGreaterThan(c.x, 0.5)
        XCTAssertEqual(c.y, 0, accuracy: 0.001, "只有她用的颜色")
        XCTAssertFalse(wash.step(1.0 / 30), "散完就停，不再每帧算")
    }

    func testColorsComeFromThePainting() throws {
        func picture(_ colors: [UIColor]) throws -> CGImage {
            let size = CGSize(width: 400, height: 300)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                for (i, color) in colors.enumerated() {
                    color.setFill()
                    context.fill(CGRect(x: 20, y: 20 + i * 90, width: 300 - i * 100, height: 80))
                }
            }
            return try XCTUnwrap(image.cgImage)
        }
        let found = WashInk.colors(of: try picture([UIColor(hex: "#0a84ff"), UIColor(hex: "#ff3b30")]))
        XCTAssertEqual(found, [WashInk.rgb("#0a84ff"), WashInk.rgb("#ff3b30")])
        XCTAssertEqual(WashInk.colors(of: try picture([])).count, 1, "全白的画也有一种颜色可以散")
    }

    func testLeadsPointAtRealElements() throws {
        let packs = WorldPack.bundled()
        XCTAssertGreaterThanOrEqual(packs.count, 2)
        let forest = try XCTUnwrap(packs.first { $0.id == "forest" })
        XCTAssertEqual(forest.first, "rabbit")
        XCTAssertEqual(forest.leads["rabbit"], "flower3")
        XCTAssertEqual(forest.leads["flower3"], "butterfly")
    }

    /// 提前算好的光：天上是亮的；离地半米处有一部分晒不到太阳，但不会大半个岛都是暗的。读法和 Toon.metal 一样。
    func testStoredLightHasShade() throws {
        for pack in WorldPack.bundled() {
            let bytes = try XCTUnwrap(LightVolume.bytes(of: pack.url("light.png")), "\(pack.id) 缺光照图")
            func sun(_ x: Int, _ y: Int, _ z: Int) -> UInt8 { bytes[((y / 8 * 120 + z) * LightVolume.width + y % 8 * 120 + x) * 4] }
            XCTAssertGreaterThan(sun(60, 54, 60), 200, "\(pack.id) 的天上应该是亮的")
            var shaded = 0
            for z in 20..<100 { for x in 20..<100 where sun(x, 12, z) < 60 { shaded += 1 } }
            let share = Double(shaded) / 6400
            XCTAssertGreaterThan(share, 0.05, "\(pack.id) 没有树荫")
            XCTAssertLessThan(share, 0.5, "\(pack.id) 太暗")
        }
    }

    /// 画板的小预览：每样东西都看得见，怎么转都在圆圈里。
    func testEveryPreviewFitsTheCircle() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        world.viewSize = CGSize(width: 1194, height: 834)
        let slot = CGRect(x: 90, y: 700, width: 116, height: 116)
        for _ in 0..<120 { world.update(dt: 1.0 / 60) }      // 动物都在动
        for element in pack.elements {
            let engine = PaperEngine(artID: element.id, sheet: try XCTUnwrap(pack.sheet(for: element)))
            world.preview.show(try XCTUnwrap(world.model(of: element.id)), engine: engine)
            world.previewSlot = slot
            world.rest(true)
            let holder = world.preview.holder
            XCTAssertTrue(holder.isEnabled, element.id)
            let bounds = holder.visualBounds(relativeTo: holder)
            XCTAssertFalse(bounds.isEmpty, "\(element.id) 的预览是空的")
            XCTAssertLessThan(simd_length(bounds.extents), 1.05, "\(element.id) 的预览会出圈")
            XCTAssertGreaterThan(simd_length(bounds.extents), 0.9, "\(element.id) 的预览太小")
            XCTAssertLessThan(simd_length(bounds.center), 0.05, "\(element.id) 的预览没在圆心")
            let at = try XCTUnwrap(world.screenPoint(of: holder, in: world.viewSize), "\(element.id) 的预览不在画面里")
            XCTAssertLessThan(hypot(at.x - slot.midX, at.y - slot.midY), 6, "\(element.id) 的预览偏了")
            world.rest(false)
        }
    }

    /// 兔子 → 花 → 蝴蝶，再一直带到主角全都涂完；中途去点别的也不断。
    func testEachPaintingLeadsToTheNext() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let world = World3D(pack: pack, store: ArtStore(root: root))
        try await world.load()
        func run(_ seconds: Float) { for _ in 0..<Int(seconds * 60) { world.update(dt: 1.0 / 60) } }
        func paint(_ id: String) async throws {
            let element = try XCTUnwrap(pack.element(id))
            let engine = PaperEngine(artID: id, sheet: try XCTUnwrap(pack.sheet(for: element)))
            Demo.paint(engine, scribble: false)
            let image = try XCTUnwrap(engine.textureImage())
            world.relay.pause()
            let ritual = Task { await world.awaken(id, image: image, old: nil, from: nil) }
            try await Task.sleep(nanoseconds: 100_000_000)
            world.settleAwakening()
            await ritual.value
        }
        run(1)
        XCTAssertEqual(world.invited, "rabbit")
        var order: [String] = []
        for _ in 0..<9 {
            let id = try XCTUnwrap(world.invited, "第 \(order.count + 1) 棒断了，已经涂了 \(order)")
            order.append(id)
            try await paint(id)
            XCTAssertNil(world.invited)
            if order.count == 4 { world.relay.pause() }      // 交棒的时候孩子去点了别的
            run(order.count == 9 ? 9 : order.count % 4 == 0 ? 15 : 8)
            XCTAssertFalse(world.away, "涂好 \(id) 以后要退到看得见整个世界的地方")
        }
        XCTAssertEqual(Array(order.prefix(3)), ["rabbit", "flower3", "butterfly"])
        XCTAssertTrue(pack.heroIDs.allSatisfy(world.awakeIDs.contains), "\(order)")
        XCTAssertNotNil(world.invited, "主角涂完还有别的可涂")
        let butterfly = try XCTUnwrap(world.actors["butterfly"]), flower = world.middle(of: "flower3")
        XCTAssertLessThan(simd_distance(butterfly.home, flower), 1, "蝴蝶搬到花上住了")
    }
}
