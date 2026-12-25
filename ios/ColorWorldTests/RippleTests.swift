import RealityKit
import XCTest
@testable import ColorWorld

/// 颜色从她下笔的地方晕开：和以前一步画一张的办法一样，开头全是旧的，结束全是新的，中间不跳。
final class RippleTests: XCTestCase {
    private let spots: [CGPoint?] = [nil, CGPoint(x: 0, y: 0), CGPoint(x: 620, y: 210), CGPoint(x: 90, y: 560)]

    func testStartsOldEndsNew() {
        for point in spots {
            var ripple = Ripple(from: point)
            XCTAssertEqual(ripple.share(at: ripple.center), 0)
            ripple.step(Ripple.stepTime * Float(Ripple.steps) + 0.001)
            XCTAssertTrue(ripple.isOver)
            XCTAssertFalse(ripple.isDone, "多留两步")
            for p in [SIMD2<Float>(0, 0), [1, 0], [0, 1], [1, 1], [0.5, 0.5]] { XCTAssertEqual(ripple.share(at: p), 1, "纸角也要全是新的") }
        }
    }

    /// 60 帧一秒走完：每一点只会越来越新，相邻两帧差得不多。
    func testNeverJumpsBack() {
        for point in spots {
            var ripple = Ripple(from: point), last = [Float](repeating: 0, count: 63)
            while !ripple.isOver {
                ripple.step(1.0 / 60)
                for i in last.indices {
                    let now = ripple.share(at: [Float(i % 9) / 8, Float(i / 9) / 6])
                    XCTAssertGreaterThanOrEqual(now, last[i] - 0.0001)
                    XCTAssertLessThan(now - last[i], 0.36)
                    last[i] = now
                }
            }
        }
    }

    /// 以前的办法：同一张画布上每步补一圈淡的、一圈实的。旧画黑、新画白，灰度就是新画占几成。
    func testMatchesTheOldWayStepByStep() throws {
        let w = 400, h = 300
        for point in spots {
            let context = try XCTUnwrap(Paper.makeContext(width: w, height: h)), all = CGRect(x: 0, y: 0, width: w, height: h)
            context.setFillColor(UIColor.black.cgColor)
            context.fill(all)
            var ripple = Ripple(from: point)
            let c = CGPoint(x: CGFloat(ripple.center.x) * CGFloat(w), y: CGFloat(1 - ripple.center.y) * CGFloat(h))
            let far = [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)].map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? 1
            for step in 1..<Ripple.steps {
                let left = 1 - CGFloat(step) / CGFloat(Ripple.steps), r = far * (1 - left * left)
                for (wide, alpha) in [(1.1, 0.45), (1, 1)] as [(CGFloat, CGFloat)] {
                    context.setFillColor(UIColor(white: 1, alpha: alpha).cgColor)
                    context.fillEllipse(in: CGRect(x: c.x - r * wide, y: c.y - r * wide, width: r * 2 * wide, height: r * 2 * wide))
                }
                ripple.turn = Float(step)
                let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                var wrong = 0
                for y in stride(from: 1, to: h, by: 7) {
                    for x in stride(from: 1, to: w, by: 7) {
                        let old = Float(data[y * context.bytesPerRow + x * 4]) / 255
                        let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                        let new = ripple.share(at: SIMD2<Float>(u, v))
                        if abs(old - new) > 0.02 { wrong += 1 }
                    }
                }
                XCTAssertLessThan(wrong, 60, "第 \(step) 步：除了圈边上的一条线，都该一样")      // 一共 2451 点
            }
        }
    }

    /// 天空的小图：走完就是新的那张，一点不差。
    func testSkyEndsExactlyAtTheNewOne() {
        let base = [SIMD4<Float>](repeating: [0.6, 0.8, 1, 1], count: 100), red = [SIMD4<Float>](repeating: [1, 0.2, 0.2, 1], count: 100)
        let from = LushSkyInk(painted: base, base: base), to = LushSkyInk(painted: red, base: base)
        XCTAssertEqual(LushSkyInk(from: from, to: to, 1) { _ in 1 }.cells, to.cells)
        let half = LushSkyInk(from: from, to: to, 0.5) { $0 < 50 ? 1 : 0 }
        XCTAssertEqual(half.cells[10], to.cells[10])
        XCTAssertEqual(half.cells[90], from.cells[90])
    }
}
