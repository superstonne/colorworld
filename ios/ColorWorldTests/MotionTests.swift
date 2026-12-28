import RealityKit
import SwiftUI
import XCTest
@testable import ColorWorld

/// 小动作：该动的动得起来，停得下来，随时打断也不留下怪样子。
@MainActor
final class MotionTests: XCTestCase {
    private func run(_ gem: inout GemMotion, seconds: Float, dt: Float = 1.0 / 60) -> [Float] {
        var sizes: [Float] = []
        for _ in 0..<Int(seconds / dt) {
            gem.step(dt)
            sizes.append(gem.size)
        }
        return sizes
    }

    func testGemPopsOutAndSettles() {
        var gem = GemMotion()
        XCTAssertTrue(gem.isGone)
        gem.show(after: 0.2)
        XCTAssertEqual(run(&gem, seconds: 0.15).max(), 0, "还没轮到它")
        let sizes = run(&gem, seconds: 2)
        XCTAssertGreaterThan(sizes.max() ?? 0, 1.05, "冒出来要弹一下")
        XCTAssertLessThan(sizes.max() ?? 9, 1.35)
        XCTAssertEqual(gem.size, 1, accuracy: 0.01)
        gem.hide()
        _ = run(&gem, seconds: 0.5)
        XCTAssertTrue(gem.isGone)
    }

    /// 正在缩回去又要出来：从现在的大小接着长，不跳。
    func testGemCanBeInterrupted() {
        var gem = GemMotion()
        gem.show()
        _ = run(&gem, seconds: 1)
        gem.hide()
        _ = run(&gem, seconds: 0.07)
        let middle = gem.size
        XCTAssertGreaterThan(middle, 0.05)
        XCTAssertLessThan(middle, 0.95)
        gem.show(after: 0.5)
        gem.step(1.0 / 60)
        XCTAssertEqual(gem.size, middle, accuracy: 0.2)
        _ = run(&gem, seconds: 1.5)
        XCTAssertEqual(gem.size, 1, accuracy: 0.01)
    }

    /// 连着点很多下、掉帧，也不会越弹越大或者停在歪的角度。
    func testGemSurvivesManyTapsAndSlowFrames() {
        var gem = GemMotion()
        gem.show()
        _ = run(&gem, seconds: 1)
        for k in 0..<30 {
            if k % 2 == 0 { gem.cheer() } else { gem.press() }
            for size in run(&gem, seconds: 0.4, dt: 0.1) {
                XCTAssertGreaterThan(size, 0.5)
                XCTAssertLessThan(size, 1.5)
            }
        }
        _ = run(&gem, seconds: 2)
        XCTAssertEqual(gem.size, 1, accuracy: 0.01)
        XCTAssertEqual(gem.angle, 0)
    }

    func testTreesShakeAndStop() {
        XCTAssertEqual(tapShake(0), 0)
        XCTAssertEqual(tapShake(0.9), 0, accuracy: 0.0001)
        XCTAssertEqual(tapShake(3), 0)
        let most = (0...90).map { abs(tapShake(Float($0) / 100)) }.max() ?? 0
        XCTAssertGreaterThan(most, 0.04)
        XCTAssertLessThan(most, 0.12)
    }

    func testBeatRestsAtWholeNumbers() {
        XCTAssertEqual(Beat.share(0), 0)
        XCTAssertEqual(Beat.share(3), 0)
        XCTAssertEqual(Beat.share(2.25), 0.25, accuracy: 0.0001)
    }

    func testStarFliesFromTheThingToTheCounter() {
        let a = CGPoint(x: 400, y: 600), b = CGPoint(x: 1000, y: 50)
        XCTAssertEqual(StarFlight.spot(from: a, to: b, at: 0).x, a.x, accuracy: 0.01)
        XCTAssertEqual(StarFlight.spot(from: a, to: b, at: 0).y, a.y, accuracy: 0.01)
        XCTAssertEqual(StarFlight.spot(from: a, to: b, at: 1).x, b.x, accuracy: 0.01)
        XCTAssertEqual(StarFlight.spot(from: a, to: b, at: 1).y, b.y, accuracy: 0.01)
        for k in 0...20 { XCTAssertGreaterThanOrEqual(StarFlight.spot(from: a, to: b, at: Double(k) / 20).y, 20, "不飞出画面") }
    }

    /// 真的退回去了一步才放撤销的动画；空白的纸上按撤销不放。
    func testUndoTellsThePaperOnlyWhenSomethingChanges() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.element("rabbit") != nil })
        let element = try XCTUnwrap(pack.element("rabbit")), sheet = try XCTUnwrap(pack.sheet(for: element))
        let engine = PaperEngine(artID: "undo", sheet: sheet)
        var count = 0
        engine.onUndo = { count += 1 }
        XCTAssertFalse(engine.undo())
        XCTAssertEqual(count, 0)
        let region = try XCTUnwrap(sheet.inside.sorted().first), point = try XCTUnwrap(sheet.point(in: region))
        engine.color = "#ff3b30"
        XCTAssertTrue(engine.fill(at: point))
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(count, 1)
        XCTAssertTrue(engine.isBlank)
    }

    /// 页面从点的地方长出来：靠边的也不贴着边，画面大小还不知道时也不出错。
    func testPagesGrowFromTheFinger() {
        let size = CGSize(width: 1000, height: 800)
        XCTAssertEqual(UnitPoint(CGPoint(x: 250, y: 400), in: size), UnitPoint(x: 0.25, y: 0.5))
        XCTAssertEqual(UnitPoint(CGPoint(x: -50, y: 900), in: size), UnitPoint(x: 0.06, y: 0.94))
        XCTAssertEqual(UnitPoint(CGPoint(x: 5, y: 5), in: .zero), UnitPoint(x: 0.94, y: 0.94))
    }

    /// 风车、摩天轮在自己的平面里转，旋转木马立着转：真的把模型读进来转四分之一圈，厚度、高度都不变。
    func testTurningThingsStayUpright() async throws {
        var count = 0
        for pack in WorldPack.bundled() {
            let turning = pack.elements.filter { $0.motion == "spin" || $0.motion == "whirl" }
            guard !turning.isEmpty else { continue }
            let root = Entity(), island = try await Entity(contentsOf: pack.url(pack.scene))
            root.addChild(island)
            for element in turning {
                let motion = try XCTUnwrap(element.motion), entity = try XCTUnwrap(island.findEntity(named: XCTUnwrap(element.entity)))
                let before = entity.visualBounds(relativeTo: root), axis = Turning.axis(motion, of: element, entity: entity, in: root)
                entity.transform.rotation = simd_quatf(angle: .pi / 2, axis: axis) * entity.transform.rotation
                let after = entity.visualBounds(relativeTo: root)
                if motion == "whirl" {
                    XCTAssertEqual(after.extents.y, before.extents.y, accuracy: 0.05, element.id)
                    XCTAssertEqual(after.min.y, before.min.y, accuracy: 0.05, element.id)
                } else {
                    XCTAssertEqual(after.extents.z, before.extents.z, accuracy: 0.05, element.id)
                    XCTAssertEqual(after.extents.y, before.extents.x, accuracy: 0.05, element.id)
                }
                count += 1
            }
        }
        XCTAssertGreaterThan(count, 0)
    }

    func testSmoothStartsAndStopsGently() {
        XCTAssertEqual(Ease.smooth(-1), 0)
        XCTAssertEqual(Ease.smooth(0.5), 0.5)
        XCTAssertEqual(Ease.smooth(2), 1)
        XCTAssertLessThan(Ease.smooth(0.1), 0.05)
    }
}
