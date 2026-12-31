import RealityKit
import simd
import XCTest
@testable import ColorWorld

/// 从画纸里跳到岛上：开头和画上的对得上，中间不跳帧、不出画面，最后正好站在自己的位置。
@MainActor
final class PaperLeapTests: XCTestCase {
    private let home = PaperLeap.Stand(at: [-1.9, 0.77, 2.2], turn: simd_quatf(angle: 0.9, axis: [0, 1, 0]), size: .one)
    private let rule = PaperLeap(span: 1.7, back: 0.4, front: 0.4)
    private var view: PaperLeap.View {
        let eye = home.at + SIMD3<Float>(0, 2.9, 7.9)
        return PaperLeap.View(eye: eye, turn: PaperLeap.turn(from: eye, to: home.at, up: [0, 1, 0]), halfView: 20 * .pi / 180,
                              height: 834, paper: [-90, 14], paperHeight: 560)
    }

    /// 世界里的一点在屏幕上哪里（离正中多少点）。
    private func screen(_ p: SIMD3<Float>) -> SIMD2<Float> {
        let q = simd_inverse(view.turn).act(p - view.eye)
        let k = view.height / 2 / tan(view.halfView) / -q.z
        return SIMD2(q.x, q.y) * k
    }

    func testStartsExactlyOnThePaper() {
        let body = rule.body(at: 0, view: view, home: home)
        XCTAssertLessThan(simd_distance(screen(body.at), view.paper), 0.5)
        let top = body.at + body.turn.act([0, rule.span / 2 * body.size.y, 0])
        XCTAssertEqual(screen(top).y - view.paper.y, view.paperHeight / 2, accuracy: 1)
        XCTAssertEqual(body.size.z / body.size.x, PaperLeap.flat, accuracy: 0.001)
    }

    func testLandsExactlyAtHome() {
        let body = rule.body(at: PaperLeap.lands, view: view, home: home)
        XCTAssertLessThan(simd_distance(body.at, home.at), 0.001)
        XCTAssertLessThan(simd_distance(body.size, .one), 0.001)
        XCTAssertGreaterThan(abs(simd_dot(body.turn.vector, home.turn.vector)), 0.9999)
        XCTAssertEqual(PaperLeap.landing(0), .one)
        XCTAssertEqual(PaperLeap.landing(0.6), .one)
    }

    func testMovesSmoothlyAndStaysInView() {
        var last = rule.body(at: 0, view: view, home: home)
        for k in 1...Int(PaperLeap.lands * 60) {
            let now = rule.body(at: Float(k) / 60, view: view, home: home)
            XCTAssertLessThan(simd_distance(screen(now.at), screen(last.at)), 90, "第 \(k) 帧跳了一下")
            XCTAssertLessThan(abs(screen(now.at).y), view.height / 2, "第 \(k) 帧跑出画面")
            XCTAssertGreaterThan(now.size.min(), 0)
            last = now
        }
    }

    func testPaperStaysPutThenFallsAway() throws {
        for t: Float in [0, 0.5, 0.9, 1.1] {
            let sheet = try XCTUnwrap(rule.sheet(at: t, view: view, home: home))
            XCTAssertLessThan(simd_distance(screen(sheet.at), view.paper), 1)
        }
        XCTAssertNil(rule.sheet(at: PaperLeap.lands, view: view, home: home))
    }

    /// 纸一直在它身后，不挡着它。
    func testPaperStaysBehind() {
        for k in 0...Int(PaperLeap.lands * 60) {
            let t = Float(k) / 60, body = rule.body(at: t, view: view, home: home)
            guard let sheet = rule.sheet(at: t, view: view, home: home) else { continue }
            func depth(_ p: SIMD3<Float>) -> Float { -simd_inverse(view.turn).act(p - view.eye).z }
            XCTAssertGreaterThan(depth(sheet.at), depth(body.at) + rule.back * body.size.z * 0.9, "第 \(k) 帧纸挡住了它")
        }
    }

    func testTurnMatchesItsAxes() {
        for angle: Float in stride(from: -3, through: 3, by: 0.5) {
            for axis: SIMD3<Float> in [[1, 0, 0], [0, 1, 0], [0, 0, 1], simd_normalize([1, 2, -1])] {
                let q = simd_quatf(angle: angle, axis: axis)
                let same = PaperLeap.turn(right: q.act([1, 0, 0]), up: q.act([0, 1, 0]), back: q.act([0, 0, 1]))
                XCTAssertEqual(abs(simd_dot(q.vector, same.vector)), 1, accuracy: 0.0001)
            }
        }
    }

    /// 每只都跳得到岛上；跳到一半点一下跳过，它也好好站着，纸和替身都收走。
    func testEveryAnimalEndsUpOnTheIsland() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        world.viewSize = CGSize(width: 1194, height: 834)
        for (k, element) in pack.elements.filter({ $0.kind == .actor }).enumerated() {
            let engine = PaperEngine(artID: element.id, sheet: try XCTUnwrap(pack.sheet(for: element)))
            Demo.paint(engine, scribble: false)
            let image = try XCTUnwrap(engine.textureImage()), entity = try XCTUnwrap(world.entities[element.id])
            let page = LeapShow.Page(frame: CGRect(x: 150, y: 100, width: 740, height: 555), drawing: image, image: engine.emptyPage())
            let ritual = Task { await world.awaken(element.id, image: image, old: nil, from: nil, page: page) }
            while !world.isAwakening { await Task.yield() }
            world.update(dt: 1.0 / 60)
            XCTAssertFalse(entity.isEnabled, "\(element.id) 跳的时候原地不该还有一只")
            XCTAssertTrue(world.isLeaping, "\(element.id) 没从纸里跳")
            if k % 2 == 0 {
                for _ in 0..<150 { world.update(dt: 1.0 / 60) }
                try await Task.sleep(nanoseconds: 100_000_000)
                XCTAssertTrue(entity.isEnabled, "\(element.id) 落地后没露出来")
            }
            world.settleAwakening()
            await ritual.value
            XCTAssertTrue(entity.isEnabled, element.id)
            XCTAssertEqual(entity.scale.x, 1, accuracy: 0.001, element.id)
        }
    }
}
