import RealityKit
import XCTest
@testable import ColorWorld

/// 台上演着时：请近的来、走太久就在原地接着演、别的动物不挡镜头；篮子里的几个都看得见。
@MainActor
final class AisleTests: XCTestCase {
    // MARK: 请谁来

    func testNearOnesComeFirst() {
        let walks: [String: Float] = ["cow": 5, "hen": 3, "pig": 20, "horse": 40]
        for _ in 0..<20 {
            let order = Nearby.order(walks)
            XCTAssertEqual(Set(order.prefix(2)), ["cow", "hen"])
            XCTAssertEqual(Array(order.suffix(2)), ["pig", "horse"], "远的按远近排")
            XCTAssertEqual(Array(Nearby.order(walks, last: "hen").prefix(2)), ["cow", "hen"], "上次来过的让别的先来")
        }
        XCTAssertEqual(Nearby.order(["hen": 3, "pig": 20], last: "hen").first, "hen", "别的都远，还是它来")
        XCTAssertTrue(Nearby.order([:]).isEmpty)
    }

    func testFarOnesHurry() {
        XCTAssertEqual(Nearby.haste(for: 1), Nearby.pace.lowerBound)
        XCTAssertEqual(Nearby.haste(for: 99), Nearby.pace.upperBound)
        XCTAssertLessThan(Nearby.soon / Nearby.haste(for: Nearby.soon), StageShow.walk, "算近的，走得到")
    }

    // MARK: 谁挡着

    func testWhoBlocksTheView() {
        let eye = SIMD3<Float>(0, 3, 6), spot = [SIMD3<Float>(0, 0, 0)]
        func blocks(_ x: Float, _ z: Float, top: Float = 1.4) -> Bool { Aisle.blocks(SIMD2(x, z), reach: 1, top: top, eye: eye, spots: spot) }
        XCTAssertTrue(blocks(0, 1.5), "站在前面")
        XCTAssertTrue(blocks(0, 0), "就站在那一处上")
        XCTAssertFalse(blocks(2, 1.5), "在旁边")
        XCTAssertFalse(blocks(0, -1.5), "在后面")
        XCTAssertFalse(blocks(0, 4.5), "镜头从头顶上看过去")
        XCTAssertFalse(blocks(0, 1.5, top: 0.4), "个子矮")
    }

    // MARK: 篮子

    /// 每种五个、一到四种：都不叠在一起，第一层也露出篮子边。
    func testEverythingInTheBasketCanBeCounted() {
        let small = GardenScene.fruitSize * GardenScene.small, rim: Float = 0.505
        for kinds in 1...Garden.columns {
            let all = (0..<kinds).flatMap { kind in (0..<5).map { Garden.shelf(kind: kind, k: $0, kinds: kinds) } }
            for (i, a) in all.enumerated() {
                XCTAssertGreaterThan(a.y + small, rim + small * 0.6, "露出大半个")
                XCTAssertLessThan(abs(a.x) + small / 2, GardenScene.crateSize / 2 + 0.01, "不掉出篮子")
                for b in all[(i + 1)...] { XCTAssertGreaterThan(hypot(a.x - b.x, a.y - b.y), small * 0.65, "\(kinds) 种") }
            }
        }
    }

    // MARK: 不让她干等

    /// 一直没人说话、谁也走不到：几秒内先招呼一声，再催，到能开口为止不超过 10 秒。
    func testNobodyWaitsInSilence() {
        var quiet = Quiet(), called: Double?, hurried: Double?
        for k in 1...200 {
            switch quiet.step(0.1, isTalking: false, isWaiting: true) {
            case .call: called = called ?? Double(k) * 0.1
            case .hurry: hurried = hurried ?? Double(k) * 0.1
            case nil: break
            }
        }
        XCTAssertLessThanOrEqual(called ?? .infinity, 3)
        XCTAssertLessThanOrEqual((hurried ?? .infinity) + Quiet.turn, 10.2)
    }

    /// 只给了左右两个角，站在正中间的也算挡着。
    func testTheMiddleIsKeptClearToo() {
        let eye = SIMD3<Float>(0, 1.5, 8), corners = [SIMD3<Float>(-1.3, 0.3, 0), SIMD3<Float>(1.3, 0.3, 0)], front = SIMD2<Float>(0, 2)
        XCTAssertFalse(Aisle.blocks(front, reach: 0.3, top: 1, eye: eye, spots: corners))
        XCTAssertTrue(Aisle.blocks(front, reach: 0.3, top: 1, eye: eye, spots: Aisle.filled(corners)))
        XCTAssertFalse(Aisle.blocks(SIMD2<Float>(3, 2), reach: 0.3, top: 1, eye: eye, spots: Aisle.filled(corners)))
        XCTAssertEqual(Aisle.filled([eye]), [eye])
    }

    /// 等她点、有人在说话的时候都不催。
    func testNoHurryWhileTalkingOrChoosing() {
        var quiet = Quiet()
        for _ in 0..<300 { XCTAssertNil(quiet.step(0.1, isTalking: true, isWaiting: true)) }
        for _ in 0..<300 { XCTAssertNil(quiet.step(0.1, isTalking: false, isWaiting: false)) }
    }

    /// 各去离自己近的位置，不交叉着走。
    func testEveryoneTakesTheNearSeat() {
        let places: [SIMD2<Float>] = [SIMD2<Float>(-2, 0), SIMD2<Float>(0, 0), SIMD2<Float>(2, 0)]
        XCTAssertEqual(Nearby.seats(["a": SIMD2<Float>(3, 1), "b": SIMD2<Float>(-3, 1), "c": SIMD2<Float>(0, 1)], at: places), ["b", "c", "a"])
        XCTAssertEqual(Nearby.seats(["a": SIMD2<Float>(3, 1)], at: places), [nil, nil, "a"])
        XCTAssertEqual(Nearby.seats([:], at: places), [nil, nil, nil])
    }

    /// 催了就停在半路，接着做后面的。
    func testAHurriedGuestStopsAndSpeaks() async throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.garden != nil }), garden = try XCTUnwrap(pack.garden), world = try await load(pack)
        let pig = try XCTUnwrap(world.actors["pig"]), role = Role(actor: pig, stories: world.stories, haste: 1), there = TalkCue()
        pig.enterStage(role)
        role.then(.go(SIMD2(garden.guest[0], garden.guest[1]), within: StageShow.walk), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        for _ in 0..<30 { pig.update(dt: 1 / 60, among: []) }
        XCTAssertFalse(there.isGiven)
        role.memo.isHurried = true
        for _ in 0..<10 { pig.update(dt: 1 / 60, among: []) }
        XCTAssertTrue(there.isGiven)
        role.dismiss()
    }

    // MARK: 店里

    func testTheShopShowsMoreThanTheAnswer() {
        let goods: [(id: String, at: SIMD3<Float>)] = [("hat", [0, 0, 0]), ("sock", [1, 0, 0]), ("dress", [2, 0, 0]), ("cap", [9, 0, 0]), ("skirt", [3, 0, 0])]
        XCTAssertEqual(PlayScene.stall(goods, answers: ["cap"], near: .zero), ["cap", "hat", "sock", "dress"])
        XCTAssertEqual(PlayScene.stall(goods, answers: ["hat"], near: .zero), ["hat", "sock", "dress", "skirt"])
    }

    // MARK: 真的世界里

    private func load(_ pack: WorldPack) async throws -> World3D {
        let world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        world.viewSize = CGSize(width: 1194, height: 834)
        for actor in world.actors.values { actor.wake(true) }
        return world
    }

    /// 菜地和服装店：从家里出发，总有近的能来。
    func testSomeoneNearCanAlwaysCome() async throws {
        for pack in WorldPack.bundled() {
            let places = [pack.garden?.guest, pack.shop?.counter].compactMap { $0 }
            guard !places.isEmpty else { continue }
            let world = try await load(pack), ids = pack.shop?.guests ?? Array(world.actors.keys)
            for place in places {
                let walks = world.walks(ids, to: SIMD2(place[0], place[1]))
                print("\(pack.id) 走到 \(place) 要几秒：\(walks)")
                XCTAssertGreaterThanOrEqual(walks.values.filter { $0 <= Nearby.soon }.count, 2, pack.id)
            }
        }
    }

    /// 牛站在菜地前面：它自己走开，别的不乱走；镜头从侧面看那一排。
    func testTheCowLeavesTheBeds() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.garden != nil }), garden = try XCTUnwrap(pack.garden), world = try await load(pack)
        for _ in 0..<200 where !world.isMeasured { try await Task.sleep(nanoseconds: 100_000_000) }
        let cow = try XCTUnwrap(world.actors["cow"]), floor = cow.home.y
        let beds = garden.beds.map { SIMD3<Float>($0[0], floor, $0[1]) }, first = try XCTUnwrap(beds.first), last = try XCTUnwrap(beds.last)
        world.look(over: beds, row: (from: first, to: last))
        XCTAssertGreaterThan(World3D.gapAcross(first, last, yaw: world.destination.yaw), simd_distance(first, last) * 0.79, "看得清有几个")
        cow.entity.position = SIMD3(-1.2, floor, 2.4)
        world.aisle.open(beds)
        XCTAssertTrue(world.isHushed)
        for _ in 0..<(60 * 14) { world.update(dt: 1.0 / 60) }
        XCTAssertFalse(Aisle.blocks(cow.spot, reach: cow.presence.reach, top: floor + cow.height, eye: world.destination.eye, spots: beds), "牛还挡着：\(cow.spot)")
        world.aisle.close()
        XCTAssertFalse(world.isHushed)
    }

    /// 走太久的不退出，停在半路接着演。
    func testALateGuestStillSpeaks() async throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.garden != nil }), garden = try XCTUnwrap(pack.garden), world = try await load(pack)
        let pig = try XCTUnwrap(world.actors["pig"]), role = Role(actor: pig, stories: world.stories, haste: 1), there = TalkCue()
        pig.enterStage(role)
        role.then(.go(SIMD2(garden.guest[0], garden.guest[1]), within: 1), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        for _ in 0..<120 { pig.update(dt: 1 / 60, among: []) }
        XCTAssertTrue(there.isGiven)
        XCTAssertFalse(role.isGone)
        role.dismiss()
    }
}
