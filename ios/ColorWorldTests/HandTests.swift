import XCTest
@testable import ColorWorld

/// 操控手感能用数字说清的部分，对应 playground/test/feel.js。不用 GPU；真正顺不顺手还是要人用手指试。
final class HandTests: XCTestCase {
    private static let width: Float = 1180, height: Float = 820, dt: Float = 1.0 / 60
    private static let home = CameraPose(target: [0, 0.33, 0], distance: 15.8, pitch: -28 * .pi / 180, yaw: 0)
    private static let around = Surroundings(field: CameraDriverTests.ground)

    /// 固定种子的随机数（mulberry32），和试玩版一样，每次结果相同。
    private struct Dice {
        var seed: UInt32
        mutating func next() -> Float {
            seed = seed &+ 0x6d2b79f5
            var t = seed
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Float(Double(t ^ (t >> 14)) / 4294967296)
        }
        mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
    }

    private func makeDriver() -> CameraDriver { CameraDriver(rules: CameraRules(home: Self.home, halfView: 40 * .pi / 360)) }

    private func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }
    private func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }
    /// 这一帧镜头挪了多少，按它离得多远算。
    private func jump(_ a: CameraPose, _ b: CameraPose) -> Float { length(a.eye - b.eye) / a.distance }

    private func run(_ d: inout CameraDriver, frames: Int) {
        for _ in 0..<frames { _ = d.step(dt: Self.dt, still: false, around: Self.around) }
    }

    private func pinch(_ d: inout CameraDriver, _ factor: Float, at p: SIMD2<Float>, frames: Int) {
        d.grab(around: Self.around)
        for _ in 0..<frames {
            d.pinch(by: pow(factor, 1 / Float(frames)), from: p, to: p, level: 0.05)
            run(&d, frames: 1)
        }
        d.release(still: true)
    }

    private func drag(_ d: inout CameraDriver, dx: Float, dy: Float, frames: Int, still: Bool = false) {
        d.grab(around: Self.around)
        for _ in 0..<frames {
            d.drag(dx: dx / Float(frames), dy: dy / Float(frames), dt: Self.dt)
            run(&d, frames: 1)
        }
        d.release(still: still)
    }

    /// 世界里的一点在画面上的位置。
    private func screen(_ q: SIMD3<Float>, _ p: CameraPose) -> SIMD2<Float> {
        let v = q - p.eye, t = tan(Float(20) * .pi / 180)
        let forward = SIMD3<Float>(-cos(p.pitch) * sin(p.yaw), sin(p.pitch), -cos(p.pitch) * cos(p.yaw))
        let right = SIMD3<Float>(cos(p.yaw), 0, -sin(p.yaw))
        let up = SIMD3<Float>(sin(p.pitch) * sin(p.yaw), cos(p.pitch), sin(p.pitch) * cos(p.yaw))
        let z = (v * forward).sum(), x = (v * right).sum() / (z * t * Self.width / Self.height), y = (v * up).sum() / (z * t)
        return SIMD2<Float>((x + 1) / 2 * Self.width, (1 - y) / 2 * Self.height)
    }

    /// 数字和 playground/src/rules.js 一致。
    func testNumbersMatchThePlayground() {
        XCTAssertEqual(CameraRules.distances.lowerBound, 1.2)
        XCTAssertEqual(ZoomRig.nearPitch, -0.3)
        XCTAssertEqual(Hand.turnRate, 3)
        XCTAssertEqual(Hand.farthest, 6)
        XCTAssertEqual(Fingers.slop, 12)
    }

    /// 孩子乱拖乱捏，每轮之后往外缩到头，都回到一座完整的岛；一帧也不跳，镜头不钻进房子。
    func testChaosThenZoomingOutAlwaysComesHome() {
        var d = makeDriver(), dice = Dice(seed: 5), most: Float = 0, deepest: Float = 0
        func watch() {
            let old = d.pose
            run(&d, frames: 1)
            most = max(most, jump(old, d.pose))
            deepest = min(deepest, Self.around.room(d.pose.eye))
        }
        for round in 1...20 {
            for _ in 0..<6 {
                let kind = dice.next(), p = SIMD2<Float>(dice.range(0, Self.width), dice.range(Self.height * 0.3, Self.height))
                let dx = dice.range(-14, 14), dy = dice.range(-14, 14), factor = dice.range(0.96, 1.05)
                d.grab(around: Self.around)
                for _ in 0..<40 {
                    if kind < 0.67 {
                        d.drag(dx: dx, dy: dy, dt: Self.dt)
                    } else {
                        d.pinch(by: factor, from: p, to: p, level: 0.05)
                    }
                    watch()
                }
                d.release()
                for _ in 0..<20 { watch() }
            }
            pinch(&d, 0.02, at: [dice.range(0, Self.width), dice.range(0, Self.height)], frames: 36)
            run(&d, frames: 96)
            let off = length(SIMD2<Float>(d.pose.target.x - Self.home.target.x, d.pose.target.z - Self.home.target.z))
            XCTAssertLessThan(off, 0.05, "第 \(round) 轮没回到正中")
            XCTAssertEqual(d.pose.distance / Self.home.distance, 1, accuracy: 0.01, "第 \(round) 轮")
            XCTAssertEqual(d.pose.pitch, Self.home.pitch, accuracy: 0.03, "第 \(round) 轮俯角没摆正")
        }
        XCTAssertLessThan(most, 0.18, "一帧跳太多")
        XCTAssertGreaterThan(deepest, -0.13, "镜头进了房子")
    }

    /// 全景时划一下就转，前面的东西跟着手指；划回来就转回来。
    func testDraggingTheWholeWorldTurnsIt() throws {
        var d = makeDriver()
        let front = try XCTUnwrap(d.rules.point(under: [Self.width / 2, Self.height * 0.72], height: 0.05, from: d.pose))
        let before = screen(front, d.pose)
        drag(&d, dx: Self.width / 4, dy: 0, frames: 18, still: true)
        XCTAssertGreaterThan(screen(front, d.pose).x, before.x + Self.width * 0.08)
        drag(&d, dx: -Self.width / 4, dy: 0, frames: 18, still: true)
        run(&d, frames: 60)
        XCTAssertEqual(d.pose.yaw, Self.home.yaw, accuracy: 0.02)
    }

    /// 凑近后拖动，手指下的地面跟着手指走。
    func testGroundFollowsTheFingerUpClose() throws {
        for p: SIMD2<Float> in [[590, 492], [354, 574], [767, 533], [472, 615]] {
            var d = makeDriver()
            pinch(&d, 3.2, at: p, frames: 30)
            run(&d, frames: 60)
            let start = SIMD2<Float>(Self.width / 2, Self.height * 0.6)
            let spot = try XCTUnwrap(d.rules.point(under: start, height: 0.05, from: d.pose))
            drag(&d, dx: -120, dy: 30, frames: 20, still: true)
            XCTAssertLessThan(length(screen(spot, d.pose) - start - SIMD2<Float>(-120, 30)), 45)
        }
    }

    /// 捏哪里就放大哪里。
    func testPinchKeepsThePlaceUnderTheFingers() throws {
        for p: SIMD2<Float> in [[600, 500], [400, 600], [800, 560]] {
            var d = makeDriver()
            let spot = try XCTUnwrap(d.rules.point(under: p, height: 0.05, from: d.pose))
            pinch(&d, 5, at: p, frames: 48)
            XCTAssertLessThan(d.pose.distance, Self.home.distance * 0.25)
            XCTAssertLessThan(length(screen(spot, d.pose) - p), Self.height * 0.22)
        }
    }

    /// 甩一下会滑，然后自己停住。
    func testFlickCoastsThenStops() {
        var d = makeDriver()
        drag(&d, dx: Self.width / 2, dy: 0, frames: 7)
        let start = d.pose.yaw
        run(&d, frames: 150)
        let rest = d.pose.yaw, coast = abs(rest - start)
        XCTAssertGreaterThan(coast, 0.1)
        XCTAssertLessThan(coast, 2.2)
        run(&d, frames: 30)
        XCTAssertEqual(d.pose.yaw, rest, accuracy: 0.01)
    }

    /// 回家按钮从哪都回到正面全景，到了以后按钮就不亮了。
    func testHomeWorksFromAnywhere() {
        var dice = Dice(seed: 9)
        for _ in 0..<12 {
            var d = makeDriver()
            XCTAssertFalse(d.isAway)
            drag(&d, dx: dice.range(-900, 900), dy: dice.range(-300, 300), frames: 18)
            pinch(&d, dice.range(1.5, 8), at: [dice.range(240, 940), dice.range(330, 650)], frames: 24)
            XCTAssertTrue(d.isAway)
            drag(&d, dx: dice.range(-900, 900), dy: dice.range(-600, 600), frames: 18)
            d.fly(to: d.rules.home, duration: 0.8, slack: 100, around: Self.around)
            run(&d, frames: 72)
            XCTAssertLessThan(length(d.pose.eye - Self.home.eye), 0.05)
            XCTAssertFalse(d.isAway)
        }
    }

    /// 从正上方的画板退出来，飞到哪一刻手指碰到都不猛地一跳。
    func testLeavingATopDownBoardNeverSnaps() {
        for frames in [1, 3, 10, 20, 32] {
            var d = makeDriver()
            let view = d.rules.facing(look: [2, 0, 1], from: [2, 5, 1], span: 1.4, close: true, keepYaw: nil, on: CameraDriverTests.ground)
            d.startPainting(view, duration: 0.55, slack: 1, around: Self.around)
            run(&d, frames: 40)
            XCTAssertLessThan(d.pose.pitch, -1.3)
            XCTAssertFalse(d.grab(around: Self.around), "正在涂色时手势不动镜头")
            d.stopPainting(duration: 0.6, around: Self.around)
            run(&d, frames: frames)
            var most: Float = 0, old = d.pose
            XCTAssertTrue(d.grab(around: Self.around))
            for i in 0..<150 {
                if i > 0, i < 30 { d.drag(dx: 3, dy: 4, dt: Self.dt) }
                if i == 30 { d.release() }
                run(&d, frames: 1)
                most = max(most, jump(old, d.pose))
                old = d.pose
            }
            XCTAssertLessThan(most, 0.1, "退出后 \(frames) 帧碰到")
        }
    }

    /// 醒来仪式里镜头不动；手指拿着时听手指的。
    func testCeremonyHoldsStillUnlessTouched() {
        var d = makeDriver()
        XCTAssertFalse(d.step(dt: Self.dt, still: true, around: Self.around))
        d.grab(around: Self.around)
        d.drag(dx: 40, dy: 0, dt: Self.dt)
        XCTAssertTrue(d.step(dt: Self.dt, still: true, around: Self.around))
        XCTAssertNotEqual(d.pose.yaw, 0)
    }

    // MARK: 手指

    private func finger(_ id: Int, _ x: Float, _ y: Float) -> Fingers.Finger { Fingers.Finger(id: id, at: [x, y]) }

    func testShakyTapIsStillATap() {
        var f = Fingers()
        XCTAssertEqual(f.begin(finger(1, 100, 100), time: 0), [])
        XCTAssertEqual(f.move([finger(1, 108, 104)], time: 0.05), [])
        XCTAssertEqual(f.end(finger(1, 108, 104), time: 0.1), [.tap([108, 104])])
        // 系统收走的不算点
        XCTAssertEqual(f.begin(finger(2, 100, 100), time: 1), [])
        XCTAssertEqual(f.end(finger(2, 100, 100), time: 1.1, cancelled: true), [])
    }

    func testDragStartsWithoutAJumpAndPausingStopsTheCoast() {
        var f = Fingers()
        _ = f.begin(finger(1, 100, 100), time: 0)
        XCTAssertEqual(f.move([finger(1, 130, 100)], time: 0.5), [.grab], "前面攒的不一下跳过去")
        XCTAssertEqual(f.move([finger(1, 134, 98)], time: 1), [.drag(dx: 4, dy: -2, dt: 0.5)])
        XCTAssertEqual(f.hold(), [], "拖动时不算长按")
        XCTAssertEqual(f.end(finger(1, 134, 98), time: 1.02), [.release(still: false)])
        _ = f.begin(finger(1, 100, 100), time: 2)
        _ = f.move([finger(1, 130, 100)], time: 2.1)
        XCTAssertEqual(f.end(finger(1, 130, 100), time: 2.5), [.release(still: true)])
    }

    func testTwoFingersOnlyZoomAndTheLeftoverFingerIsIgnored() {
        var f = Fingers()
        _ = f.begin(finger(1, 100, 100), time: 0)
        XCTAssertEqual(f.begin(finger(2, 200, 100), time: 0), [.grab])
        XCTAssertEqual(f.begin(finger(3, 500, 500), time: 0), [], "第三根手指不管")
        XCTAssertEqual(f.move([finger(3, 600, 500)], time: 0.1), [])
        XCTAssertEqual(f.move([finger(1, 50, 100), finger(2, 250, 100)], time: 0.1), [.pinch(factor: 2, from: [150, 100], to: [150, 100])])
        XCTAssertEqual(f.end(finger(1, 50, 100), time: 0.2), [])
        XCTAssertEqual(f.move([finger(2, 400, 300)], time: 0.3), [], "剩下那根不把世界带歪")
        XCTAssertEqual(f.end(finger(2, 400, 300), time: 0.4), [.release(still: true)])
    }

    /// 小岛上两根手指拧着转；平常的世界不转。
    func testTwoFingersTwistOnlyWhereAllowed() {
        for isOn in [false, true] {
            var f = Fingers()
            f.twists = isOn
            _ = f.begin(finger(1, 100, 100), time: 0)
            _ = f.begin(finger(2, 300, 100), time: 0)
            let done = f.move([finger(1, 200, 0), finger(2, 200, 200)], time: 0.1)
            XCTAssertEqual(done.count, isOn ? 2 : 1)
            guard isOn, case .twist(let angle) = done[1] else { continue }
            XCTAssertEqual(angle, .pi / 2, accuracy: 0.001)
        }
    }

    /// 小岛上单指是在搭东西：按下、挪、抬起都说；按住以后还能接着拖；第二根手指来了就不算。
    func testBuildingFingersTellEverything() {
        var f = Fingers()
        f.builds = true
        XCTAssertEqual(f.begin(finger(1, 100, 100), time: 0), [.press([100, 100])])
        XCTAssertEqual(f.end(finger(1, 104, 100), time: 0.1), [.tap([104, 100])])
        _ = f.begin(finger(1, 100, 100), time: 1)
        XCTAssertEqual(f.hold(), [.longPress([100, 100])])
        XCTAssertEqual(f.move([finger(1, 130, 100)], time: 2), [.grab, .slide([130, 100])])
        XCTAssertEqual(f.move([finger(1, 134, 98)], time: 2.5), [.drag(dx: 4, dy: -2, dt: 0.5), .slide([134, 98])])
        XCTAssertEqual(f.end(finger(1, 134, 98), time: 2.52), [.release(still: false), .drop])
        _ = f.begin(finger(1, 100, 100), time: 3)
        XCTAssertEqual(f.begin(finger(2, 200, 100), time: 3), [.cancel, .grab])
        _ = f.end(finger(1, 100, 100), time: 3.1)
        XCTAssertEqual(f.end(finger(2, 200, 100), time: 3.2), [.release(still: true)])
        _ = f.begin(finger(1, 100, 100), time: 4)
        XCTAssertEqual(f.end(finger(1, 100, 100), time: 4.1, cancelled: true), [.cancel])
    }

    func testLongPress() {
        var f = Fingers()
        _ = f.begin(finger(1, 100, 100), time: 0)
        XCTAssertTrue(f.isPressed)
        XCTAssertEqual(f.hold(), [.longPress([100, 100])])
        XCTAssertEqual(f.move([finger(1, 200, 100)], time: 1.1), [])
        XCTAssertEqual(f.end(finger(1, 200, 100), time: 1.2), [], "长按以后抬手不再算点一下")
    }
}
