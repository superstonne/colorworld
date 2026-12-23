import XCTest
@testable import ColorWorld

/// 动物自由走的计算部分：地图、寻路、挑目的地、转身、镜头角度。不用 GPU。
final class NavTests: XCTestCase {
    /// 固定种子的随机数，每次跑结果一样。
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
    }

    /// 6×4 米的空地，中间一堵墙，只在最下面留了口子。
    private func field() throws -> NavGrid {
        var rows: [String] = []
        for y in 0..<40 {
            rows.append(String((0..<60).map { x -> Character in
                let edge = min(x, 59 - x, y, 39 - y)
                let wall = y < 34 ? max(0, abs(x - 30) - 1) : Int((Float((x - 30) * (x - 30) + (y - 33) * (y - 33))).squareRoot())
                return Character(String(min(9, 2 * min(edge, wall))))
            }))
        }
        return try XCTUnwrap(NavGrid(origin: [-3, -2], cell: 0.1, unit: 0.05, rows: rows))
    }

    func testMapDecodesAndRejectsBadRows() throws {
        let good = #"{"origin":[-1,-2],"cell":0.1,"unit":0.05,"land":["019","555"],"water":["000","000"]}"#
        let map = try JSONDecoder().decode(NavMap.self, from: Data(good.utf8))
        XCTAssertEqual(map.land.width, 3)
        XCTAssertEqual(map.land.height, 2)
        XCTAssertEqual(map.land.clearance([-0.75, -1.95]), 0.45, accuracy: 0.0001, "行沿 +z、列沿 +x")
        XCTAssertEqual(map.land.clearance([5, 5]), 0, "图外面不能走")
        let bad = #"{"origin":[0,0],"cell":0.1,"unit":0.05,"land":["019","55"],"water":["000","000"]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(NavMap.self, from: Data(bad.utf8)), "每行要一样长")
    }

    func testPathGoesAroundTheWall() throws {
        let g = try field()
        let a = SIMD2<Float>(-1.5, -1), b = SIMD2<Float>(1.5, -1), r: Float = 0.2
        let path = try XCTUnwrap(g.path(from: a, to: b, radius: r))
        XCTAssertEqual(path.last, b)
        XCTAssertGreaterThan(Geo.length(from: a, path), 3.4, "要绕路")
        XCTAssertLessThan(path.count, 8, "拉直以后只剩几个拐点")
        var p = a
        for q in path {
            XCTAssertTrue(g.isStraight(p, q, radius: r), "每一段都不擦到障碍")
            p = q
        }
        XCTAssertNil(g.path(from: a, to: b, radius: 0.45), "太胖过不去")
        XCTAssertEqual(try XCTUnwrap(g.path(from: a, to: [-1.5, 0.5], radius: r)).count, 1, "没有障碍就直着走")
    }

    func testReachableStaysOnThisSideWhenTooWide() throws {
        let g = try field()
        XCTAssertTrue(g.reachable(from: [-1.5, 0], radius: 0.45).allSatisfy { g.center($0).x < 0 })
        XCTAssertTrue(g.reachable(from: [-1.5, 0], radius: 0.2).contains { g.center($0).x > 1 })
    }

    func testPathAvoidsOtherAnimalsButCanLeaveOne() throws {
        let g = try field()
        let a = SIMD2<Float>(-2.4, 0), b = SIMD2<Float>(-0.6, 0)
        let cat = Crowd(at: [-1.5, 0], radius: 0.3)
        let path = try XCTUnwrap(g.path(from: a, to: b, radius: 0.2, avoiding: [cat]))
        XCTAssertGreaterThan(path.count, 1)
        // 已经挨在一起：往外走要走得掉
        let touching = Crowd(at: [-2.2, 0], radius: 0.3)
        XCTAssertNotNil(g.path(from: a, to: [-2.4, 1.2], radius: 0.2, avoiding: [touching]))
    }

    func testTripsAreLongEnoughForAWholeStep() throws {
        let g = try field()
        var rng = Seeded(state: 7)
        let start = SIMD2<Float>(-1.5, 0)
        let planner = TripPlanner(stride: 0.55, cells: g.reachable(from: start, radius: 0.2), grid: g, center: start, radius: 0, body: 0.2)
        var p = start, made = 0
        for _ in 0..<60 {
            guard let path = planner.trip(from: p, avoiding: [], using: &rng), let end = path.last else { continue }
            XCTAssertGreaterThanOrEqual(Geo.distance(p, end), 0.55)
            p = end
            made += 1
        }
        XCTAssertGreaterThan(made, 50)
    }

    func testOldPackCircle() {
        var rng = Seeded(state: 3)
        let tiny = TripPlanner(stride: 0.55, cells: [], grid: nil, center: .zero, radius: 0.12, body: 0.2)
        XCTAssertFalse(tiny.canTravel, "圈子太小就原地做动作")
        XCTAssertNil(tiny.trip(from: .zero, avoiding: [], using: &rng))
        let roomy = TripPlanner(stride: 0.55, cells: [], grid: nil, center: [1, 1], radius: 0.36, body: 0.2)
        var p = SIMD2<Float>(1, 1), made = 0
        // 从圆心出发走不满一轮，先挪到边上
        p = [1.36, 1]
        for _ in 0..<40 {
            guard let end = roomy.trip(from: p, avoiding: [], using: &rng)?.last else { continue }
            XCTAssertLessThanOrEqual(Geo.distance(end, [1, 1]), 0.3601, "不出圈")
            XCTAssertGreaterThanOrEqual(Geo.distance(p, end), 0.55 * 0.9 - 0.001)
            p = end
            made += 1
        }
        XCTAssertGreaterThan(made, 20)
    }

    /// 坐着、睡着、发呆的动物都要让开，按身体转一圈扫到的大小算，不会互相插进去。
    func testAnimalsKeepTheirWholeBodyApart() {
        func body(_ id: String, _ x: Float, reach: Float, low: Float = 0, high: Float = 1, air: Bool = false) -> Presence {
            Presence(id: id, at: [x, 0], reach: reach, low: low, high: high, isAir: air)
        }
        let rabbit = body("rabbit", 0, reach: 0.5), cat = body("cat", 1, reach: 0.3)
        let crowd = rabbit.crowd([cat], body: 0.35)
        XCTAssertEqual(crowd[0].radius + 0.35, 0.5 + 0.3 + Presence.gap, accuracy: 0.0001)
        XCTAssertTrue(rabbit.crowd([body("bird", 1, reach: 0.2, low: 1.9, high: 2.2, air: true)], body: 0.35).isEmpty, "头顶上的不用让")
        XCTAssertEqual(rabbit.crowd([body("butterfly", 1, reach: 0.2, low: 0.6, high: 0.8, air: true)], body: 0.35).count, 1, "停在旁边花上的要让")
        // 会飞的从头顶上过；两只都在飞时只有高的那只让
        let low = body("a", 0, reach: 0.2, low: 0.7, high: 0.9, air: true), high = body("b", 0.5, reach: 0.2, low: 0.8, high: 1, air: true)
        XCTAssertEqual(low.clearing([rabbit]), 1.12, accuracy: 0.001)
        XCTAssertEqual(low.clearing([high]), -.infinity)
        XCTAssertEqual(high.clearing([low]), 1.02, accuracy: 0.001)
        XCTAssertTrue(low.bumps(into: [cat], at: [0.6, 0], climb: 0))
        XCTAssertFalse(low.bumps(into: [cat], at: [0.6, 0], climb: 0.4), "升过头顶就能过")
    }

    func testFrogLeapsOnlyWhileInTheAir() {
        var leap = Leap(from: [0, 0.1, 0], to: [0.5, 0.12, 0])
        for (t, x): (Float, Float) in [(0, 0), (0.2, 0), (0.47, 0.25), (0.74, 0.5), (1, 0.5)] {
            leap.time = t
            XCTAssertEqual(leap.position.x, x, accuracy: 0.001)
        }
        XCTAssertEqual(leap.position.y, 0.12, accuracy: 0.001)
        leap.time = 0.47
        XCTAssertGreaterThan(leap.position.y, 0.2)
    }

    func testTapBounceIsVisibleAndSettles() {
        XCTAssertEqual(tapBounce(0), 1)
        XCTAssertEqual(tapBounce(0.6), 1, accuracy: 0.001)
        XCTAssertEqual(tapBounce(5), 1)
        XCTAssertGreaterThan((0...60).map { tapBounce(Float($0) / 100) }.max() ?? 0, 1.08)
    }

    func testTurningTakesTheShortWayAndIsLimited() {
        XCTAssertEqual(Geo.difference(3, -3), 2 * .pi - 6, accuracy: 0.001)
        XCTAssertEqual(Geo.turn(0, toward: 1, limit: 0.1), 0.1, accuracy: 0.0001)
        XCTAssertEqual(Geo.turn(3.1, toward: -3.1, limit: 0.05), 3.15, accuracy: 0.0001)
        XCTAssertEqual(Geo.turn(0.95, toward: 1, limit: 0.1), 1)
        XCTAssertEqual(Geo.pace(off: .pi), 0, "背对着时先原地转")
        XCTAssertEqual(Geo.heading(from: .zero, to: [0, -1]), .pi / 2, accuracy: 0.0001, "模型面朝 +X，逆时针转")
    }

    func testFlyingClimbsFirstAndLandsSoftly() {
        // 彩虹王国的大鸟：家 1.65 米，巡航 2.7 米
        let home: Float = 1.65, cruise: Float = 2.7, speed: Float = 0.9, dt: Float = 1.0 / 60
        XCTAssertEqual(Flight.height(landing: home, cruise: cruise, distance: 5), cruise)
        XCTAssertEqual(Flight.height(landing: home, cruise: cruise, distance: 0), home)
        XCTAssertEqual(Flight.height(landing: 1.9, cruise: 1.9, distance: 0.1), 1.9, "旧包两个高度一样，平着飞回家")
        var y = home, x: Float = 0, last: Float = 0
        for _ in 0..<600 {
            let step = Flight.climb(from: y, to: cruise, speed: speed, dt: dt)
            XCTAssertLessThanOrEqual(abs(step), speed * dt)
            x += speed * Flight.pace(below: cruise - y) * dt
            y += step
            if y < 2.3 { last = x }
        }
        XCTAssertEqual(y, cruise, accuracy: 0.001)
        XCTAssertLessThan(last, 0.5, "往前飞半米以内就升到 2.3 米以上")
    }

    func testCameraGetsLowerWhenZoomingIn() {
        let rig = ZoomRig(farDistance: 15.8, farPitch: -28 * .pi / 180, nearDistance: 0.8)
        XCTAssertEqual(rig.pitch(at: 15.8), -28 * .pi / 180, accuracy: 0.001)
        XCTAssertEqual(rig.pitch(at: 0.8), ZoomRig.nearPitch, accuracy: 0.001)
        var d: Float = 15.8, pitch = rig.farPitch
        while d > 0.8 {
            let new = max(0.8, d * 0.95), next = rig.pitch(from: pitch, distance: d, to: new)
            XCTAssertGreaterThanOrEqual(next, pitch - 0.0001)
            XCTAssertLessThan(next - pitch, 0.03, "一步不跳")
            d = new
            pitch = next
        }
        XCTAssertEqual(pitch, ZoomRig.nearPitch, accuracy: 0.01)
    }
}
