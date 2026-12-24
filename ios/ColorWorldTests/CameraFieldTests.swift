import XCTest
@testable import ColorWorld

/// 镜头不进东西里。用一块草地、一个空心的树冠和一只动物搭个小场景，不用 GPU。
final class CameraFieldTests: XCTestCase {
    /// 一个盒子的 12 个三角形（只有外皮，里面是空的）。
    private static func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> [SIMD3<Float>] {
        func p(_ i: Int) -> SIMD3<Float> {
            SIMD3<Float>(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z)
        }
        let faces = [[0, 1, 3, 2], [4, 5, 7, 6], [0, 1, 5, 4], [2, 3, 7, 6], [0, 2, 6, 4], [1, 3, 7, 5]]
        return faces.flatMap { f in [p(f[0]), p(f[1]), p(f[2]), p(f[0]), p(f[2]), p(f[3])] }
    }

    private static let field = CameraField([
        .init(corners: [[-6, 0, -6], [6, 0, -6], [6, 0, 6], [-6, 0, -6], [6, 0, 6], [-6, 0, 6]], isGround: true),
        .init(corners: box([-1, 1, -1], [1, 3, 1]), isGround: false),
    ])

    func testInsideIsNegativeAndOutsideIsDistance() {
        let f = Self.field
        XCTAssertLessThan(f.distance([0, 2, 0]), -0.5, "空心的树冠里面也算实心")
        XCTAssertLessThan(f.distance([4, -0.5, 4]), 0, "地面以下")
        XCTAssertEqual(f.distance([3, 2, 0]), 2, accuracy: 0.16, "误差在一格半以内")
        XCTAssertGreaterThan(f.distance([0, 2, 20]), 12, "地图外面")
        XCTAssertEqual(f.ground(x: 4, z: 4), 0, accuracy: 0.001)
    }

    func testZoomingStopsInFrontOfTheTree() {
        let around = Surroundings(field: Self.field)
        var pose = CameraPose(target: [0, 2, 0], distance: 12, pitch: -0.1, yaw: 0)
        var eye = pose.eye
        for _ in 0..<60 {
            var wanted = pose
            wanted.distance = max(0.8, pose.distance / 1.12)
            let moved = Geo3.length(wanted.eye - eye)
            pose = around.travel(from: pose, to: wanted)
            XCTAssertGreaterThanOrEqual(around.room(pose.eye), -0.02)
            XCTAssertLessThanOrEqual(Geo3.length(pose.eye - eye), moved * 1.95 + 0.001, "不跳")
            eye = pose.eye
        }
        XCTAssertLessThan(eye.z, 1.6, "能凑到跟前")
        XCTAssertGreaterThan(eye.z, 1.1)
    }

    func testTurningSlidesAroundAndAnimalsCount() {
        var around = Surroundings(field: Self.field, bodies: [.init(x: 4, z: 0, low: 0.3, high: 0.9, radius: 0.3)])
        var pose = CameraPose(target: [2.6, 0.6, 0], distance: 1.4, pitch: -0.3, yaw: 0)
        for _ in 0..<100 {
            var wanted = pose
            wanted.yaw += 0.07
            pose = around.travel(from: pose, to: wanted)
            XCTAssertGreaterThanOrEqual(around.room(pose.eye), -0.02)
        }
        // 动物走到镜头上：慢慢挪出来
        around.bodies = [.init(x: pose.eye.x, z: pose.eye.z, low: 0.2, high: pose.eye.y, radius: 0.3)]
        XCTAssertLessThan(around.room(pose.eye), 0)
        XCTAssertGreaterThanOrEqual(around.room(around.escape(pose).eye), 0)
    }

    func testDestinationInsideATreeFindsAnotherView() {
        let around = Surroundings(field: Self.field)
        // 看树后面地上的东西，正面的镜头正好在树冠里
        let wanted = CameraPose(target: [0, 0.3, -1.6], distance: 2.6, pitch: -0.75, yaw: 0)
        XCTAssertLessThan(around.room(wanted.eye), 0)
        let got = around.place(wanted, slack: 0.3)
        XCTAssertGreaterThanOrEqual(around.room(got.eye), 0)
        XCTAssertTrue(around.sees(from: got.eye, got.target, slack: 0.3))
        // 飞过去时从上面绕，不穿过树
        let from = CameraPose(target: [0, 2, 3], distance: 3, pitch: -0.1, yaw: 0)
        let to = CameraPose(target: [0, 2, -3], distance: 3, pitch: -0.1, yaw: .pi)
        let arch = around.arch(from: from, to: to)
        for k in 0...40 { XCTAssertGreaterThanOrEqual(around.room(from.flying(to: to, arch: arch, Float(k) / 40).eye), -0.002) }
    }

    /// 近处飞一小段，旁边挤着动物也不许抬很高：抬高了半路上只看得到天空。
    func testShortFlightsStayLow() {
        let crowd = (0..<8).map { k in
            Surroundings.Body(x: 4 + cos(Float(k)) * 0.8, z: sin(Float(k)) * 0.8, low: 0, high: 3, radius: 0.4)
        }
        let around = Surroundings(field: Self.field, bodies: crowd)
        let from = CameraPose(target: [4, 0.3, 0], distance: 1.5, pitch: -0.15, yaw: 0)
        for turn in stride(from: Float(-3), to: 3, by: 0.5) {
            let to = CameraPose(target: [4, 0.3, 0], distance: 1.5, pitch: -0.2, yaw: turn)
            XCTAssertLessThanOrEqual(around.arch(from: from, to: to), 1.8)
        }
    }

    private enum Geo3 {
        static func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }
    }
}
