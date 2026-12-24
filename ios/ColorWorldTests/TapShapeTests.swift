import Metal
import XCTest
@testable import ColorWorld

/// 点选按真实外形算，不按方盒子算。
final class TapShapeTests: XCTestCase {
    /// 一座拱门：左右两根柱子加一根横梁，中间是空的。
    private func arch() -> TapShape {
        var shape = TapShape()
        for (l, r, b, t) in [(-2, -1.5, 0, 3), (1.5, 2, 0, 3), (-2, 2, 2.5, 3)] as [(Float, Float, Float, Float)] {
            shape.add(points: [[l, b, 0], [r, b, 0], [r, t, 0], [l, t, 0]], triangles: [0, 1, 2, 0, 2, 3])
        }
        return shape
    }

    func testTheHoleInsideAnArchIsNotTheArch() throws {
        let shape = arch()
        XCTAssertNil(shape.hit(from: [0, 1, 5], along: [0, 0, -1]), "方盒子会把拱门中间也算上，挡住后面的东西")
        XCTAssertEqual(try XCTUnwrap(shape.hit(from: [-1.7, 1, 5], along: [0, 0, -1])), 5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(shape.hit(from: [-1.7, 1, -5], along: [0, 0, 1])), 5, accuracy: 0.001, "从背面也点得到")
        XCTAssertNil(shape.hit(from: [-1.7, 1, 5], along: [0, 0, 1]), "在背后的不算")
        XCTAssertNil(shape.hit(from: [-1.7, 1, 0.03], along: [0, 0, -1], beyond: 0.05), "贴着镜头的不算")
    }

    /// 方向不归一化，倍数不变：放大过的模型和没放大的才能比远近。
    func testScaledModelsKeepTheirDistance() throws {
        let shape = arch()
        XCTAssertEqual(try XCTUnwrap(shape.hit(from: [-1.7, 1, 2.5], along: [0, 0, -0.5])), 5, accuracy: 0.001)
    }

    func testPlainTrianglesFlatThingsAndBadIndices() {
        var flat = TapShape()
        flat.add(points: [[-1, 0, -1], [1, 0, -1], [0, 0, 1]], triangles: nil)
        XCTAssertNotNil(flat.hit(from: [0, 3, 0], along: [0, -1, 0]))
        XCTAssertNotNil(flat.hit(from: [0, 3, 3], along: [0, -1, -1.1]))
        var broken = TapShape()
        broken.add(points: [[0, 0, 0]], triangles: [0, 1, 2])
        XCTAssertTrue(broken.isEmpty)
    }

    /// 真的世界里：以前整个被小路、小屋、城墙的方盒子盖住的东西，现在都点得到。
    @MainActor
    func testCoveredThingsCanBeTapped() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "这台云端 Mac 的模拟器不能跑 RealityKit，跳过 3D 加载")
        for (world, ids) in ["forest": ["stone2", "fence", "mountain2", "mushrooms", "tuft5"], "rainbow": ["gate", "tower_short", "castle_wall"]] {
            let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == world })
            let scene = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            try await scene.load()
            var found: Set<String> = []
            let size = scene.viewSize
            for y in stride(from: CGFloat(5), to: size.height, by: 22) {
                for x in stride(from: CGFloat(5), to: size.width, by: 22) {
                    if let e = scene.pick(at: CGPoint(x: x, y: y)), let id = scene.element(for: e)?.id { found.insert(id) }
                }
            }
            for id in ids { XCTAssertTrue(found.contains(id), "\(world) 全景里点不到 \(id)") }
        }
    }
}
