import Metal
import RealityKit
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

    /// 逐个量：看得见的东西点它身上，大多数时候要点中它自己；每一样都要有地方点得到。和 playground/test/reach.js 是同一种量法。
    @MainActor
    func testEveryThingCanBeTapped() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "这台云端 Mac 的模拟器不能跑 RealityKit，跳过 3D 加载")
        for pack in WorldPack.bundled() {
            let scene = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            try await scene.load()
            scene.viewSize = CGSize(width: 1180, height: 820)
            func look(yaw: Float, pitch: Float, distance: Float, target: SIMD3<Float>) {
                scene.setCamera(yaw: yaw, pitch: pitch, distance: distance, target: target)
                scene.placeCamera()
            }
            func id(_ entity: Entity?) -> String? { entity.flatMap { scene.element(for: $0)?.id } }
            var seen: [String: Int] = [:], own: [String: Int] = [:], thieves: [String: Set<String>] = [:]
            func tap(_ p: CGPoint) {
                guard let real = id(scene.struck(at: p)) else { return }
                seen[real, default: 0] += 1
                let got = id(scene.pick(at: p)) ?? "空"
                if got == real { own[real, default: 0] += 1 } else { thieves[real, default: []].insert(got) }
            }
            let home = scene.target, far = scene.distance, tilt = scene.pitch
            var views: [(Float, Float, Float, SIMD3<Float>)] = [(0, tilt, far, home), (0.7, tilt, far, home), (-0.7, tilt, far, home)]
            for at: SIMD3<Float> in [[-2.5, 0.5, 0.5], [0, 0.5, 0.8], [2.5, 0.5, 0.5]] { views.append((0, -0.45, 6.5, at)) }
            for (yaw, pitch, distance, target) in views {
                look(yaw: yaw, pitch: pitch, distance: distance, target: target)
                for y in stride(from: CGFloat(18), to: 820, by: 36) {
                    for x in stride(from: CGFloat(18), to: 1180, by: 36) { tap(CGPoint(x: x, y: y)) }
                }
            }
            for element in pack.elements where !element.id.hasPrefix("sky") {
                let name = element.id
                // 太小、被挡住的：转到它跟前再找
                let middle = scene.middle(of: name)
                for yaw: Float in [0, 1.05, -1.05, 2.1, -2.1, .pi] where own[name] == nil {
                    look(yaw: yaw, pitch: -0.45, distance: 6, target: SIMD3<Float>(middle.x, min(middle.y, 1.5), middle.z))
                    guard let circle = scene.circle(around: name) else { continue }
                    let step = min(circle.radius, 300) / 6
                    for i in -6...6 {
                        for k in -6...6 where own[name] == nil { tap(CGPoint(x: circle.center.x + CGFloat(i) * step, y: circle.center.y + CGFloat(k) * step)) }
                    }
                }
                let mine = own[name] ?? 0, all = seen[name] ?? 0
                print("点选 \(pack.id) \(name) \(mine)/\(all) 被抢：\((thieves[name] ?? []).sorted().joined(separator: " "))")
                XCTAssertGreaterThan(mine, 0, "\(pack.id) 哪个角度都点不到 \(name)")
                // 草地、河上的小东西和动物本来就优先
                if all >= 10, !element.isBackdrop {
                    XCTAssertGreaterThan(Double(mine) / Double(all), 0.6, "\(pack.id) 点 \(name) 常常点成 \((thieves[name] ?? []).sorted())")
                }
            }
        }
    }

    /// 后来加进画面的草、花、叶子、食物、乌云都直接挂在 root 上：挡在前面也不能挡住点选。
    @MainActor
    func testDecorationsDoNotBlockTaps() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "这台云端 Mac 的模拟器不能跑 RealityKit，跳过 3D 加载")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let scene = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await scene.load()
        let spots = stride(from: CGFloat(60), to: scene.viewSize.width, by: 120).flatMap { x in [300, 420, 540, 660].map { CGPoint(x: x, y: CGFloat($0)) } }
        let before = spots.map { spot in scene.pick(at: spot).map { ObjectIdentifier($0) } }
        let eye = scene.camera.position(relativeTo: nil)
        let wall = ModelEntity(mesh: .generateBox(size: 3), materials: [UnlitMaterial(color: .green)])
        wall.position = eye + simd_normalize(scene.target - eye) * 4
        scene.root.addChild(wall)
        XCTAssertEqual(spots.map { spot in scene.pick(at: spot).map { ObjectIdentifier($0) } }, before)
    }
}
