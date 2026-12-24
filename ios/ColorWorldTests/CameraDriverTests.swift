import XCTest
@testable import ColorWorld

/// 世界不会被翻到底部：每个元素都走一遍点选、进画板、不画了、画完醒来，再拖动、放大、缩小。不用 GPU。
final class CameraDriverTests: XCTestCase {
    /// 一个元素的涂色相机（世界坐标）。
    struct Subject {
        let id: String
        let look: SIMD3<Float>, from: SIMD3<Float>
        let span: Float
        let isActor: Bool
    }

    /// 13 米宽的草地，中间一栋房子。
    static let ground: CameraField = {
        func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3<Float>(x, y, z) }
        let lawn = [p(-6, 0, -6), p(6, 0, -6), p(6, 0, 6), p(-6, 0, -6), p(6, 0, 6), p(-6, 0, 6)]
        let a = p(-1, 0, -4), b = p(1, 0, -4), c = p(1, 0, -2), d = p(-1, 0, -2), up = p(0, 2, 0)
        var house: [SIMD3<Float>] = [a + up, b + up, c + up, a + up, c + up, d + up]
        for (s, t) in [(a, b), (b, c), (c, d), (d, a)] { house += [s, t, t + up, s, t + up, s + up] }
        return CameraField([.init(corners: lawn, isGround: true), .init(corners: house, isGround: false)])
    }()

    static func tour(_ subjects: [Subject], home: CameraPose, field: CameraField?, file: StaticString = #filePath, line: UInt = #line) {
        let around = Surroundings(field: field), dt: Float = 1.0 / 30
        let rules = CameraRules(home: home, halfView: 40 * .pi / 360)
        func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }

        for s in subjects {
            var d = CameraDriver(rules: rules)
            func check(_ when: String) {
                XCTAssertTrue(rules.isNormal(d.pose, on: field), "\(s.id) \(when)：\(d.pose) 镜头 \(d.pose.eye)", file: file, line: line)
                XCTAssertGreaterThanOrEqual(around.room(d.pose.eye), -0.05, "\(s.id) \(when)：进到东西里", file: file, line: line)
            }
            func settle(_ when: String) {
                for _ in 0..<200 where d.isFlying {
                    _ = d.step(dt: dt, still: false, around: around)
                    XCTAssertGreaterThan(d.pose.eye.y, 0.2, "\(s.id) \(when)途中镜头太低", file: file, line: line)
                    XCTAssertTrue((-1.32...(-0.13)).contains(d.pose.pitch), "\(s.id) \(when)途中俯角 \(d.pose.pitch)", file: file, line: line)
                }
                check(when)
            }
            /// 一个手势做 count 帧，再松手滑一会儿，每一帧都查。
            func gesture(_ when: String, _ count: Int, _ act: () -> Void) {
                d.grab(around: around)
                for k in 0..<(count + 20) {
                    if k < count { act() } else if k == count { d.release() }
                    _ = d.step(dt: 1.0 / 60, still: false, around: around)
                    XCTAssertTrue(rules.isNormal(d.pose, on: field), "\(s.id) \(when)：\(d.pose) 镜头 \(d.pose.eye)", file: file, line: line)
                    XCTAssertGreaterThanOrEqual(around.room(d.pose.eye), -0.12, "\(s.id) \(when)：进到东西里", file: file, line: line)
                }
            }
            func play(_ when: String) {
                for (dx, dy): (Float, Float) in [(60, 0), (0, 60), (-60, -60), (0, -60)] {
                    gesture(when + "拖动", 12) { d.drag(dx: dx, dy: dy, dt: 1.0 / 60) }
                }
                gesture(when + "放大", 26) { d.pinch(by: 1.14, from: [530, 490], to: [530, 490], level: 0.05) }
                gesture(when + "放大后拖动", 20) { d.drag(dx: -40, dy: 40, dt: 1.0 / 60) }
                gesture(when + "缩小", 40) { d.pinch(by: 0.88, from: [700, 330], to: [700, 330], level: 0.05) }
            }
            func view(close: Bool) -> CameraPose {
                rules.facing(look: s.look, from: s.from, span: s.span, close: close, keepYaw: close || !s.isActor ? nil : d.pose.yaw, on: field)
            }

            // 点选 → 进画板 → 不画了
            d.fly(to: view(close: false), duration: 0.55, slack: s.span, around: around)
            settle("点选")
            let kept = d.pose
            d.startPainting(view(close: true), duration: 0.55, slack: s.span, around: around)
            XCTAssertTrue(d.isPainting)
            settle("进画板")
            d.stopPainting(duration: 0.6, around: around)
            XCTAssertFalse(d.isPainting)
            settle("退出画板")
            XCTAssertLessThan(length(d.pose.eye - kept.eye), 0.3, "\(s.id) 没回到原来的镜头", file: file, line: line)
            play("退出后")
            // 画完 → 醒来
            d.startPainting(view(close: true), duration: 0.55, slack: s.span, around: around)
            settle("再进画板")
            d.fly(to: view(close: false), duration: 0.55, slack: s.span, around: around)
            XCTAssertFalse(d.isPainting)
            settle("醒来")
            play("醒来后")
        }
    }

    func testEveryElementOfEveryBundledWorld() throws {
        let packs = WorldPack.bundled()
        XCTAssertFalse(packs.isEmpty)
        for pack in packs {
            let home = CameraPose(target: pack.camera.target.vec3, distance: pack.camera.distance,
                                  pitch: pack.camera.pitch * .pi / 180, yaw: pack.camera.yaw * .pi / 180)
            Self.tour(pack.elements.map {
                Subject(id: "\(pack.id) \($0.id)", look: $0.paintCamera.lookAt.vec3, from: $0.paintCamera.position.vec3, span: $0.paintCamera.orthoHeight, isActor: $0.kind == .actor)
            }, home: home, field: Self.ground)
        }
    }

    private static let home = CameraPose(target: [0, 0.33, 0], distance: 15.8, pitch: -28 * .pi / 180, yaw: 0)
    private static let rules = CameraRules(home: home, halfView: 40 * .pi / 360)

    /// 用户在旧版上碰到的：天空的涂色相机在岛下面，退出后从岛底往上看。
    func testSkyUsesTheUsualView() {
        for close in [true, false] {
            let p = Self.rules.facing(look: [0, -4, -40], from: [0, -4, 43], span: 52, close: close, keepYaw: nil, on: Self.ground)
            XCTAssertEqual(p, Self.rules.tamed(Self.home, on: Self.ground))
        }
    }

    /// 草地是正上方拍的，小鸟是正侧面拍的：不正对头顶，也不贴着地平线。
    func testStraightDownAndLevelViewsStayInRange() {
        let down = Self.rules.facing(look: [2, 0, 1], from: [2, 5, 1], span: 1.4, close: true, keepYaw: nil, on: Self.ground)
        XCTAssertEqual(down.pitch, CameraRules.pitches.lowerBound, accuracy: 0.001)
        let level = Self.rules.facing(look: [3, 0.15, 3], from: [3, 0.15, 6], span: 0.3, close: true, keepYaw: nil, on: Self.ground)
        XCTAssertLessThanOrEqual(level.pitch, CameraRules.pitches.upperBound + 0.001)
        XCTAssertGreaterThanOrEqual(level.eye.y, CameraRules.above - 0.01)
    }

    /// 不管怎么跑到外面去的，手指一碰就收进正常范围，从那里接着动。
    func testStrayCameraComesBack() {
        let around = Surroundings(field: Self.ground)
        for stray in [CameraPose(target: [0, -4, -40], distance: 83, pitch: 0, yaw: 0), CameraPose(target: [0, 0, 0], distance: 20, pitch: -.pi / 2, yaw: 0),
                      CameraPose(target: [2, 0.1, 2], distance: 0.5, pitch: 0.6, yaw: 1), CameraPose(target: [.nan, 0, 0], distance: 5, pitch: -1, yaw: 0)] {
            var d = CameraDriver(rules: Self.rules)
            d.set(stray)
            d.grab(around: around)
            d.drag(dx: 20, dy: 20, dt: 1.0 / 60)
            d.release()
            for _ in 0..<60 { _ = d.step(dt: 1.0 / 30, still: false, around: around) }
            XCTAssertTrue(Self.rules.isNormal(d.pose, on: Self.ground), "\(stray) → \(d.pose)")
        }
    }
}
