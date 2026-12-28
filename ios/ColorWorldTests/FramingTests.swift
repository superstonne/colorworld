import RealityKit
import XCTest
@testable import ColorWorld

/// 小故事的镜头：说话的、她要看的、要点的，都在画面里、够大、没被挡。每个故事的每一幕都算一遍。
@MainActor
final class FramingTests: XCTestCase {
    private func thing(_ id: String, _ x: Float, _ z: Float, size: Float = 1, least: Float = Framing.goal) -> Framing.Thing {
        Framing.Thing(id: id, center: SIMD3<Float>(x, size / 2, z), wide: size, tall: size, least: least)
    }

    private func framing(_ bodies: [Framing.Thing]) -> Framing {
        let home = CameraPose(target: SIMD3<Float>(0, 0.8, 0), distance: 17, pitch: -0.49, yaw: 0)
        return Framing(rules: CameraRules(home: home, halfView: 20 * .pi / 180), around: Surroundings(field: nil), bodies: bodies)
    }

    // MARK: 只算

    func testWhatIsWrongWithAPicture() {
        let cat = thing("cat", 0, 0), dog = thing("dog", 0, 2), bare = framing([cat]), blocked = framing([cat, dog])
        let near = CameraPose(target: SIMD3<Float>(0, 0.5, 0), distance: 6, pitch: -0.2, yaw: 0)
        XCTAssertEqual(bare.faults(of: [cat], from: near), [])
        XCTAssertEqual(blocked.faults(of: [cat], from: near), ["cat 被挡"])
        var side = near
        side.yaw = .pi / 2
        XCTAssertEqual(blocked.faults(of: [cat], from: side), [], "从旁边看就不挡")
        var away = near
        away.target.x = 5
        XCTAssertEqual(bare.faults(of: [cat], from: away), ["cat 出画"])
        var small = near
        small.distance = 25
        XCTAssertEqual(bare.faults(of: [cat], from: small).count, 1, "太小")
    }

    func testMovesOnlyWhenItMust() {
        let cat = thing("cat", 0, 0), dog = thing("dog", 0, 2), near = CameraPose(target: SIMD3<Float>(0, 0.5, 0), distance: 6, pitch: -0.2, yaw: 0)
        XCTAssertEqual(framing([cat]).pose(for: [cat], from: near), near)
        let all = framing([cat, dog]), moved = all.pose(for: [cat], from: near)
        XCTAssertNotEqual(moved, near)
        XCTAssertEqual(all.faults(of: [cat], from: moved), [])
    }

    /// 镜头原来在背后，也回到正面来看；正面被挡住了，就在左右找，不绕到背后。
    func testStaysInFront() {
        let cat = thing("cat", 0, 0), dog = thing("dog", 0, 2)
        for turn: Float in [0, 1.5, 3.1, 4.2] {
            let now = CameraPose(target: SIMD3<Float>(0, 0.5, 0), distance: 6, pitch: -0.2, yaw: turn)
            for bodies in [[cat], [cat, dog]] {
                var all = framing(bodies)
                all.front = 0
                let pose = all.pose(for: [cat], from: now)
                XCTAssertEqual(all.faults(of: [cat], from: pose), [], "从 \(turn) 开始")
                XCTAssertEqual(all.aside(pose.yaw), 0, "从 \(turn) 开始，转到背后去了")
            }
        }
    }

    /// 拿在手上的和拿着它的不算互相挡着；远处的画大一点补上。
    func testHeldAndFarThings() {
        let cat = thing("cat", 0, 0), near = CameraPose(target: SIMD3<Float>(0, 0.5, 0), distance: 6, pitch: -0.2, yaw: 0)
        var apple = thing("thing", 0, 0.8)
        XCTAssertFalse(framing([cat, apple]).faults(of: [cat], from: near).isEmpty)
        apple.owner = "cat"
        XCTAssertEqual(framing([cat, apple]).faults(of: [cat, apple], from: near), [])
        XCTAssertEqual(framing([]).growth(of: apple, from: near), 1)
        XCTAssertGreaterThan(framing([]).growth(of: thing("thing", 0, -14, size: 0.6), from: near), 1.5)
    }

    // MARK: 真的世界里

    private func load(_ pack: WorldPack) async throws -> World3D {
        let world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        world.viewSize = CGSize(width: 1194, height: 834)
        for actor in world.actors.values { actor.wake(true) }
        for _ in 0..<300 where !world.isMeasured { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(world.isMeasured, pack.id)
        return world
    }

    private func place(_ world: World3D, _ spots: [String: SIMD2<Float>]) {
        for (id, spot) in spots {
            guard let actor = world.actors[id] else { continue }
            actor.entity.position = SIMD3<Float>(spot.x, actor.home.y, spot.y)
        }
    }

    private static let turns: [Float] = [0, 1.5, 3.1, 4.2]

    /// 从四个方向开始，把每个故事从头演一遍：第二遍开演时，镜头不一定在正面。
    func testEveryShotCanBeSeen() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        for pack in WorldPack.bundled() {
            let plots = pack.tale?.plots ?? []
            guard !plots.isEmpty else { continue }
            let world = try await load(pack), scene = TaleScene(world: world)
            for one in plots {
                for turn in Self.turns {
                    world.setCamera(yaw: turn, pitch: -0.49, distance: 17, target: SIMD3<Float>(0, 0.8, 0))
                    scene.rest()
                    try follow(one.plot, one.who, in: world, scene)
                }
            }
        }
    }

    private func follow(_ plot: Plot, _ who: String, in world: World3D, _ scene: TaleScene) throws {
        let here = Set(plot.cast.keys), name = "\(world.pack.id) \(who)"
        for id in here {
            if let actor = world.actors[id] { actor.entity.position = actor.home }
        }
        var spots = TalePlay.going(plot.cast), picked: String?
        place(world, spots)
        for shot in plot.playable(by: here) {
            let chosen = picked, real: (String) -> String = { $0 == Plot.chosen ? chosen ?? $0 : $0 }
            for (id, spot) in TalePlay.going(shot.go ?? [:]) { spots[id] = spot }
            place(world, spots)
            if let thing = shot.thing { bring(thing, real, in: world, scene) }
            let prop = scene.thing, things = TalePlay.subjects(shot, real, here, going: spots, prop: prop, in: world)
            let framing = world.framing(going: spots, besides: [prop].compactMap { $0 }, isFront: true)
            let main = things.contains { $0.id == who } ? nil : world.thing(who, at: spots[who], least: Framing.hero)
            if !things.isEmpty {
                let pose = world.frame(things, with: main, in: framing), faults = framing.faults(of: things, from: pose)
                XCTAssertEqual(faults, [], "\(name)：\(shot.en ?? "没说话")，镜头 \(pose)")
                XCTAssertEqual(framing.aside(pose.yaw), 0, "\(name)：\(shot.en ?? "没说话")，转到背后去了，镜头 \(pose)")
                if let prop, things.contains(where: { $0.id == prop.id }) {
                    XCTAssertGreaterThanOrEqual(framing.share(of: prop, from: pose) * framing.growth(of: prop, from: pose), Framing.goal * 0.99, name)
                }
            }
            if let tap = shot.tap?.first(where: { $0 != Plot.prop }) { picked = tap }
        }
    }

    private func bring(_ thing: Plot.Thing, _ real: (String) -> String, in world: World3D, _ scene: TaleScene) {
        if thing.gone == true { return scene.rest() }
        if let id = thing.of {
            let box = world.box(id), scale = (thing.size ?? box.extents.max()) / max(box.extents.max(), 0.01)
            scene.bring(Entity(), scale: 1, tall: box.extents.y * scale, wide: max(box.extents.x, box.extents.z) * scale, from: box.center, hiding: nil)
        } else if thing.food != nil {
            let size = thing.size ?? 0.45
            scene.bring(Entity(), scale: 1, tall: size, wide: size, from: .zero, hiding: nil)
        }
        if let on = thing.on, let actor = world.actors[real(on)] {
            scene.move(to: actor)
        } else if let at = thing.at {
            scene.move(to: SIMD3<Float>(at[0], at[1], at[2]))
        }
    }

    /// 桌边坐满了客人，不管镜头原来在哪，两只盘子都看得见。
    func testPlatesAreNotHiddenByGuests() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        for pack in WorldPack.bundled() {
            guard let feast = pack.feast else { continue }
            let world = try await load(pack)
            // 个子最大的几只来坐，最容易挡
            let guests = world.wishes.walkers.sorted { (world.actors[$0]?.size ?? 0) > (world.actors[$1]?.size ?? 0) }.prefix(feast.seats.count)
            var spots: [String: SIMD2<Float>] = [:]
            for (id, seat) in zip(guests, feast.seats) { spots[id] = SIMD2<Float>(seat[0], seat[1]) }
            place(world, spots)
            let framing = world.framing(going: spots), sitting = guests.compactMap { world.thing($0, least: 0, isLoose: true) }
            for turn in 0..<6 {
                world.setCamera(yaw: Float(turn), pitch: -0.4, distance: 9, target: .zero)
                let things = FeastPlay.plates(feast, in: world) + sitting, pose = world.frame(things, in: framing)
                XCTAssertEqual(framing.faults(of: things, from: pose), [], "\(pack.id) 从 \(turn) 看过去，镜头 \(pose)")
            }
        }
    }
}
