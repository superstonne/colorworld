import RealityKit
import XCTest
import simd
@testable import ColorWorld

/// 森林新画面：分档、降档、出事后退回旧画面、长在哪、河面不高过静止时。
final class LushTests: XCTestCase {
    private let giga: UInt64 = 1_073_741_824

    private func folder() throws -> URL {
        let packs = WorldPack.bundled().map(\.folder)
        return try XCTUnwrap(packs.first { LushPlan.load($0) != nil }, "内容包里要有一个世界带 lush.json")
    }

    func testLevelFitsTheMachine() {
        XCTAssertEqual(LushLevel.fit(memory: 2 * giga, chip: 4), .low, "iPad 6")
        XCTAssertEqual(LushLevel.fit(memory: 3 * giga, chip: 6), .low)
        XCTAssertEqual(LushLevel.fit(memory: 4 * giga, chip: 7), .middle)
        XCTAssertEqual(LushLevel.fit(memory: 6 * giga, chip: 8), .high)
        XCTAssertEqual(LushLevel.fit(memory: 15 * giga / 2, chip: 7), .top, "M1，8 GB 实际报 7.5 左右")
        XCTAssertEqual(LushLevel.fit(memory: 12 * giga, chip: 9), .top, "M4")
        XCTAssertEqual(LushLevel.fit(memory: 11 * giga, chip: 9), .top, "iPad16,8：标称 12 GB，系统报的会略小")
        XCTAssertNil(LushLevel.skyOnly.lower)
        XCTAssertEqual(LushLevel.top.lower, .high)
    }

    func testEveryLevelStaysWithinItsLimit() throws {
        let folder = try folder(), plan = try XCTUnwrap(LushPlan.load(folder)), bin = try Data(contentsOf: folder.appendingPathComponent("lush.bin"))
        var last = -1
        for level in LushLevel.allCases {
            let plenty = LushPlenty.of(level), sprigs = LushSprig.grow(plan, bin: bin, level: level)
            let triangles = sprigs.reduce(0) { $0 + $1.indices.count / 3 }
            XCTAssertLessThanOrEqual(triangles, plenty.triangles, level.name)
            XCTAssertLessThanOrEqual(sprigs.count, plenty.draws, level.name)
            XCTAssertGreaterThan(triangles, last, "越高档越密")
            last = triangles
            for s in sprigs {
                XCTAssertEqual(s.indices.count, s.count * s.stride)
                XCTAssertLessThan(Int(try XCTUnwrap(s.indices.max())), s.vertices.count)
                XCTAssertEqual(s.indexCount(share: 1), s.indices.count)
                XCTAssertEqual(s.indexCount(share: 0), 0)
                XCTAssertLessThan(simd_length(s.high - s.low), 20)
            }
        }
        XCTAssertGreaterThan(last, 500_000, "最高档和样张一样密")
        XCTAssertEqual(MemoryLayout<LushVertex>.stride, 36, "和报给显卡的排法一致")
    }

    func testBrokenFilesMeanNoPlants() throws {
        let plan = try XCTUnwrap(LushPlan.load(try folder()))
        XCTAssertTrue(LushSprig.grow(plan, bin: Data(count: 10), level: .top).isEmpty)
    }

    func testLoweringOnlyThinsWhatIsThere() {
        for kind in [LushKind.grass, .bloom, .leaf] {
            for built in LushLevel.allCases where built > .skyOnly {
                XCTAssertEqual(LushPlenty.shown(kind, built: built, now: built), 1)
                XCTAssertEqual(LushPlenty.shown(kind, built: built, now: .skyOnly), 0)
                var last: Float = 1, level = built
                while let next = level.lower {
                    let share = LushPlenty.shown(kind, built: built, now: next)
                    XCTAssertLessThanOrEqual(share, last)
                    last = share
                    level = next
                }
            }
        }
    }

    /// 草不长在水里：水面上离岸远的地方没有草。
    func testNoGrassInTheWater() throws {
        let folder = try folder(), plan = try XCTUnwrap(LushPlan.load(folder)), bin = try Data(contentsOf: folder.appendingPathComponent("lush.bin"))
        let side = plan.shorePixels
        var wet = 0, all = 0
        for s in LushSprig.grow(plan, bin: bin, level: .top) where s.kind != .leaf {
            for v in stride(from: 0, to: s.vertices.count, by: s.vertices.count / s.count) {
                let p = s.vertices[v], x = Int((p.x / 15 + 0.5) * Float(side)), z = Int((p.z / 15 + 0.5) * Float(side))
                guard (0..<side).contains(x), (0..<side).contains(z) else { continue }
                all += 1
                if bin[z * side + x] > 170 { wet += 1 }
            }
        }
        XCTAssertGreaterThan(all, 30_000)
        XCTAssertEqual(wet, 0, "有草长在水中间")
    }

    /// 地面图：离岸多远放大到一样大，柔影和高度挪到后面三格。
    func testGroundMapKeepsItsFourNumbers() throws {
        let folder = try folder(), plan = try XCTUnwrap(LushPlan.load(folder)), bin = try Data(contentsOf: folder.appendingPathComponent("lush.bin"))
        let side = plan.shorePixels, shore = [UInt8](bin.prefix(side * side)), file = folder.appendingPathComponent("lush-ground.png")
        let map = try XCTUnwrap(LushAir.ground(file, shore: shore, side: side))
        XCTAssertEqual(map.bytes.count, map.side * map.side * 4)
        let k = map.side / side
        for (x, z) in [(300, 300), (340, 290), (256, 256), (400, 310)] {
            let o = ((z * k + k / 2) * map.side + x * k + k / 2) * 4
            XCTAssertEqual(Float(map.bytes[o]), Float(shore[z * side + x]), accuracy: 24)
        }
        let middle = (map.side / 2 * map.side + map.side / 2) * 4
        XCTAssertEqual(Float(map.bytes[middle + 3]) / 255 * 6 - 3, 0, accuracy: 0.6, "岛中间的地面大约在 0 米")
        XCTAssertNil(LushAir.ground(file, shore: [1, 2, 3], side: side))
        XCTAssertTrue(plan.isGround("grass1"))
        XCTAssertFalse(plan.isGround("stone1"))
    }

    func testRounderNetStaysRound() {
        // 半径 1 的球上取三点，分细以后新的点还在球面上，三角形变成 4 个
        let points = [SIMD3<Float>(1, 0, 0), simd_normalize(SIMD3<Float>(1, 0.5, 0)), simd_normalize(SIMD3<Float>(1, 0, 0.5))]
        let net = LushNet(points: points, normals: points, corners: [0, 1, 2]).rounder()
        XCTAssertEqual(net.points.count, 6)
        XCTAssertEqual(net.corners.count, 12)
        XCTAssertEqual(net.normals.count, net.points.count)
        // 三角形很大（两点隔 37 度）时差 0.4%；不鼓出去的话差 5%
        for p in net.points { XCTAssertEqual(simd_length(p), 1, accuracy: 0.005) }
    }

    /// 按每秒 fps 帧走 seconds 秒，返回在第几秒降了档。
    private func run(_ fps: Float, _ seconds: Float, _ pace: inout LushPace, target: Float = 60, level: LushLevel = .top) -> [Float] {
        (0..<Int(fps * seconds)).compactMap { pace.tick(1 / fps, target: target, level: level) ? Float($0) / fps : nil }
    }

    func testPaceForgivesASlowStart() {
        var pace = LushPace()
        XCTAssertEqual(run(12, 6, &pace), [], "开头卡 6 秒")
        XCTAssertEqual(run(60, 60, &pace), [])
        XCTAssertEqual(pace.recent?.average ?? 0, 60, accuracy: 1)
        XCTAssertEqual(run(30, 5, &pace) + run(60, 10, &pace) + run(30, 5, &pace) + run(60, 10, &pace), [], "偶尔卡一阵不降")
    }

    func testPaceFollowsTheCeiling() {
        var pace = LushPace()
        XCTAssertEqual(run(30, 120, &pace, target: 30), [], "系统只给 30 帧，跑满就不算慢")
        XCTAssertEqual(run(18, 20, &pace, target: 30).count, 1, "给 30 只跑到 18 才算慢")
    }

    func testPaceLowersOneStepAtATime() {
        var pace = LushPace(), level = LushLevel.top, when: [Float] = []
        for i in 0..<(25 * 200) where pace.tick(1 / 25, target: 60, level: level) {
            when.append(Float(i) / 25)
            level = level.lower ?? level
        }
        XCTAssertEqual(level, .low, "25 帧不会把草和花全收掉")
        XCTAssertEqual(when.count, 3)
        for (a, b) in zip([0] + when, when) { XCTAssertGreaterThan(b - a, 17, "每降一档都要等 10 秒，再连着慢 8 秒") }
        XCTAssertEqual(run(15, 14, &pace, level: .low), [], "低档要连着卡 15 秒")
        XCTAssertEqual(run(15, 4, &pace, level: .low).count, 1)
    }

    func testPaceStartsOverAfterABreak() {
        var pace = LushPace()
        XCTAssertEqual(run(25, 17, &pace), [])
        pace.unsettle()                                        // 打开画板、镜头在飞、草在长
        XCTAssertEqual(run(25, 17, &pace), [])
        XCTAssertFalse(pace.tick(30, target: 60, level: .top), "从后台回来不算")
        XCTAssertEqual(run(25, 17, &pace), [])
    }

    /// 云海：scene.usdz 里的点是 Z 朝上的，换成世界坐标以后，每团云要朝上鼓、开口在底下。
    @MainActor
    func testCloudSeaFacesUp() async throws {
        let folder = try folder(), plan = try XCTUnwrap(LushPlan.load(folder)), pack = try XCTUnwrap(WorldPack.bundled().first { $0.folder == folder })
        let island = try await Entity(contentsOf: pack.url(pack.scene)), root = Entity()
        root.addChild(island)
        var model = try XCTUnwrap(root.findEntity(named: try XCTUnwrap(plan.sea)))
        while !model.components.has(ModelComponent.self) { model = try XCTUnwrap(model.children.first) }
        let net = try XCTUnwrap(Lush.net(of: model, in: root)), ups = net.normals.map(\.y)
        XCTAssertGreaterThan(ups.max() ?? 0, 0.95)
        XCTAssertGreaterThan(ups.min() ?? -1, -0.3, "没有朝下的面")
        XCTAssertLessThan(net.points.map(\.y).max() ?? 9, 0, "整片云海都在岛的下面")
        XCTAssertGreaterThan(net.points.map(\.x).max() ?? 0, 8)
    }

    func testOldPictureAfterACrash() throws {
        let name = "lush-test-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let one = LushSwitch(defaults: defaults)
        XCTAssertTrue(one.isWanted, "默认开")
        XCTAssertFalse(one.crashedLastTime())
        one.running(true)
        XCTAssertTrue(one.crashedLastTime(), "没有正常离开")
        XCTAssertFalse(one.crashedLastTime(), "只退回一次")
        one.running(true)
        one.running(false)
        XCTAssertFalse(one.crashedLastTime())
        defaults.set(false, forKey: LushSwitch.key)
        XCTAssertFalse(one.isWanted)
    }

    /// 天空只涂一块：别处还是蓝天；涂过的地方取得出她的颜色。
    func testSkyInkIsOnlyWhereShePainted() {
        let blue = SIMD4<Float>(0.6, 0.8, 1, 1), red = SIMD4<Float>(1, 0.2, 0.2, 1)
        let base = [SIMD4<Float>](repeating: blue, count: 100)
        var painted = base
        for i in 0..<20 { painted[i] = red }
        painted[20] = blue + (red - blue) * 0.1                 // 边上薄薄一层
        let ink = LushSkyInk(painted: painted, base: base)
        XCTAssertEqual(ink.cells[50], .zero)
        XCTAssertEqual(ink.cells[0].w, 1)
        XCTAssertEqual(ink.cells[0].x, 1, accuracy: 0.01)
        XCTAssertEqual(ink.cells[0].y, 0.2, accuracy: 0.01)
        XCTAssertGreaterThan(ink.cells[20].w, 0)
        XCTAssertLessThan(ink.cells[20].z / ink.cells[20].w, 0.8, "边上也是她的颜色，不是发白的底色")
        XCTAssertEqual(ink.mine.w, 0.2, accuracy: 0.02)
        XCTAssertEqual(ink.bytes.count, 400)
        XCTAssertEqual(LushSkyInk(painted: base, base: base).mine, .zero, "没涂过")
    }

    func testRiverNeverRisesAboveItsRest() {
        let all = (0..<20_000).map { Waves.river(Float($0) * 0.01) }
        XCTAssertLessThanOrEqual(all.max() ?? 1, 0)
        XCTAssertEqual((all.max() ?? 0) - (all.min() ?? 0), 0.016, accuracy: 0.0001, "起伏的幅度不变")
    }
}
