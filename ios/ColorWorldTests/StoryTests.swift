import RealityKit
import XCTest
@testable import ColorWorld

/// 小故事：站的地方走得到、顺序轮着来；有 GPU 时把四个故事真的演一遍，逐步查不重叠、不飘、不下水。
@MainActor
final class StoryTests: XCTestCase {
    private func forest() throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }) }

    // MARK: 不用 GPU

    func testForestPlanIsComplete() throws {
        let pack = try forest(), plan = try XCTUnwrap(StoryPlan.load(folder: pack.folder))
        XCTAssertEqual(plan.kinds, [.bridge, .water, .nap, .hello])
        let bridge = try XCTUnwrap(plan.bridge), water = try XCTUnwrap(plan.water), nap = try XCTUnwrap(plan.nap), hello = try XCTUnwrap(plan.hello)
        var actors: [String] = [bridge.jumper, water.jumper, water.diver, nap.guest]
        actors += bridge.cast
        actors += hello.cast
        actors += Array(water.spots.keys)
        actors += Array(nap.spots.keys)
        for id in actors { XCTAssertEqual(pack.element(id)?.kind, .actor, id) }
        let places: [String] = [bridge.spark, water.spark, nap.spark, [bridge.rail]].flatMap { $0 }
        for id in places { XCTAssertNotNil(pack.element(id), id) }
        for id in nap.spots.keys { XCTAssertNotNil(nap.crown[id], "蝴蝶停在\(id)头上哪里") }
        XCTAssertEqual(plan.sparked(by: "bridge"), .bridge)
        XCTAssertNil(plan.sparked(by: "rabbit"))
    }

    /// 每只要站的地方，从它家走得过去。
    func testEverySpotCanBeReached() throws {
        let pack = try forest(), plan = try XCTUnwrap(StoryPlan.load(folder: pack.folder)), nav = try XCTUnwrap(pack.nav)
        func check(_ id: String, _ spots: [[Float]], _ grid: NavGrid) throws {
            let home = try XCTUnwrap(pack.element(id)?.home).vec3
            let cells = Set(grid.reachable(from: SIMD2(home.x, home.z), radius: 0.08))
            for spot in spots {
                let cell = grid.index(spot.vec2) ?? -1
                XCTAssertTrue(cells.contains(cell), "\(id) 走不到 \(spot)")
            }
        }
        let bridge = try XCTUnwrap(plan.bridge), water = try XCTUnwrap(plan.water), nap = try XCTUnwrap(plan.nap)
        for id in bridge.cast { try check(id, bridge.gate, nav.land) }
        for (id, spot) in water.spots { try check(id, [spot], nav.land) }
        for (id, spot) in nap.spots { try check(id, [spot], nav.land) }
        try check(bridge.jumper, bridge.leap, nav.water)
        for pair in water.leaps.values { try check(water.jumper, pair, nav.water) }
        try check(water.diver, [water.duck], nav.water)
    }

    func testAnimalsStopOnTheBridgeWithoutTouching() throws {
        let bridge = try XCTUnwrap(StoryPlan.load(folder: try forest().folder)?.bridge)
        let way = BridgeWay(points: bridge.way.map(\.vec3)), reaches: [Float] = [0.35, 0.4, 0.3]
        let stops = way.stops(deck: bridge.deck, reaches: reaches, gap: 0.1)
        XCTAssertEqual(stops.count, 3)
        for i in 1..<3 {
            let a = stops[i - 1], b = stops[i]
            XCTAssertLessThan(b.at.x, a.at.x)
            XCTAssertLessThanOrEqual(b.next, a.next)
            XCTAssertGreaterThan(Geo.distance(SIMD2(a.at.x, a.at.z), SIMD2(b.at.x, b.at.z)), reaches[i - 1] + reaches[i])
        }
    }

    /// 散场时从桥上任何地方都能沿原路倒着走回来。
    func testWayBackStartsWhereItStands() {
        let way = BridgeWay(points: [[0, 0, 0], [1, 0.5, 0], [2, 0, 0], [2, 0, 1]])
        XCTAssertEqual(way.wayBack(from: [-0.5, 0.2]), [], "还没到桥头")
        XCTAssertEqual(way.wayBack(from: [0.4, 0]), [[0, 0, 0]])
        XCTAssertEqual(way.wayBack(from: [1.5, 0]), [[1, 0.5, 0], [0, 0, 0]])
        XCTAssertEqual(way.wayBack(from: [2, 0.6]), [[2, 0, 0], [1, 0.5, 0], [0, 0, 0]])
    }

    func testStoriesTakeTurns() {
        var bag = StoryBag(), seen: [StoryPlan.Kind] = []
        let all = StoryPlan.Kind.allCases
        for _ in 0..<40 { seen.append(bag.pick(from: all) { _ in true }!) }
        for i in 1..<seen.count { XCTAssertNotEqual(seen[i], seen[i - 1], "不连着演同一个") }
        for i in stride(from: 0, to: 40, by: 4) { XCTAssertEqual(Set(seen[i..<(i + 4)]).count, 4, "一轮每个都演到") }
        XCTAssertNil(bag.pick(from: all) { _ in false })
    }

    func testBrokenPlanIsIgnored() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(StoryPlan.load(folder: folder), "没有这个文件的世界就没有小故事")
        try Data(#"{"nap":{"spark":[],"spots":{"cat":[1]},"guest":"butterfly","crown":{}}}"#.utf8).write(to: folder.appendingPathComponent("stories.json"))
        XCTAssertNil(StoryPlan.load(folder: folder))
    }

    // MARK: 真的演一遍

    private static let step: Float = 1.0 / 60

    private func load() async throws -> World3D {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try forest(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let world = World3D(pack: pack, store: ArtStore(root: root))
        try await world.load()
        for id in world.actors.keys {
            let element = try XCTUnwrap(pack.element(id)), sheet = try XCTUnwrap(pack.sheet(for: element))
            let image = try XCTUnwrap(PaperEngine(artID: id, sheet: sheet).textureImage())
            world.wakeNow(id, image: image)
        }
        run(world, 5)
        return world
    }

    private func run(_ world: World3D, _ seconds: Float) { for _ in 0..<Int(seconds / Self.step) { world.update(dt: Self.step) } }

    /// 自己在演小故事的，她点了玩的也请得动；请走以后小故事自己散场，不会一直等它。
    func testAStoryLetsItsActorsGo() async throws {
        let world = try await load()
        XCTAssertTrue(begin(.hello, in: world))
        let role = try XCTUnwrap(world.stories.roles.first { !$0.isGone && !$0.isAway && !$0.isLeaping }), actor = role.actor
        run(world, 1)
        XCTAssertFalse(actor.canPlay())
        XCTAssertTrue(world.canCome(actor.element.id))
        world.stories.breakUp()
        let mine = Role(actor: actor, stories: world.stories, haste: 2)
        actor.enterStage(mine)
        mine.then(.until(always: true) { _ in false })
        XCTAssertTrue(role.isOver)
        run(world, 5)
        XCTAssertFalse(world.stories.isPlaying)
        XCTAssertFalse(mine.isGone)
        XCTAssertFalse(world.canCome(actor.element.id), "已经在玩法里的不再借")
        mine.dismiss()
    }

    private func begin(_ kind: StoryPlan.Kind, in world: World3D) -> Bool {
        for _ in 0..<3600 {
            if world.stories.start(kind) { return true }
            world.update(dt: Self.step)
        }
        return false
    }

    private func checkEveryoneIsDown(_ world: World3D, _ note: String) {
        for (id, actor) in world.actors {
            XCTAssertNil(actor.script, "\(note)：\(id) 还在演")
            let up = actor.entity.orientation.act(SIMD3<Float>(0, 1, 0))
            XCTAssertGreaterThan(up.y, 0.999, "\(note)：\(id) 歪着")
            if actor.medium != .air, actor.element.spots == nil {
                XCTAssertEqual(actor.entity.position.y, actor.home.y, accuracy: 0.02, "\(note)：\(id) 没站在地上")
            }
        }
    }

    func testEveryStoryPlaysToTheEnd() async throws {
        let world = try await load(), nav = try XCTUnwrap(world.pack.nav)
        for kind in world.stories.kinds {
            XCTAssertTrue(begin(kind, in: world), "\(kind) 等了一分钟也没开始")
            var time: Float = 0, crash: Float = 0, jump: Float = 0, lost = Set<String>(), old = world.actors.mapValues { $0.spot }
            var who = "没有"
            while world.stories.isPlaying, time < 170 {
                world.update(dt: Self.step)
                time += Self.step
                let actors = Array(world.actors.values)
                for (i, a) in actors.enumerated() where a.medium != .air && a.script?.isLeaping != true {
                    if a.element.spots == nil {
                        jump = max(jump, Geo.distance(a.spot, old[a.element.id] ?? a.spot))
                        let grid = a.medium == .water ? nav.water : nav.land
                        if a.script?.isAway != true, grid.clearance(a.spot) <= 0 { lost.insert(a.element.id) }
                    }
                    for b in actors.dropFirst(i + 1) where b.medium == a.medium && b.script?.isLeaping != true && (a.script != nil || b.script != nil) {
                        // 按身体宽度的一半粗略算，真正的外形更瘦
                        let over = (a.wide + b.wide) * 0.35 - Geo.distance(a.spot, b.spot)
                        if over > crash { (crash, who) = (over, "第 \(time) 秒 \(a.element.id) 在 \(a.spot)，\(b.element.id) 在 \(b.spot)") }
                    }
                }
                old = world.actors.mapValues { $0.spot }
            }
            print("小故事 \(kind)：\(time) 秒，最多重叠 \(crash)（\(who)），一步最远 \(jump)")
            XCTAssertLessThan(time, 170, "\(kind) 没有演完")
            XCTAssertLessThan(crash, 0.05, "\(kind) 里有两只插在一起：\(who)")
            XCTAssertLessThan(jump, 0.08, "\(kind) 里有一只瞬移了")
            XCTAssertTrue(lost.isEmpty, "\(kind) 里 \(lost) 到了不能走的地方")
            checkEveryoneIsDown(world, "\(kind)")
        }
    }

    /// 落点上先有小鸭子：它走得开就等它让开再跳，走不开就这次不跳；从来不落在它身上，也不会一直等。
    func testTheFishNeverLandsOnTheDuck() async throws {
        let world = try await load(), nav = try XCTUnwrap(world.pack.nav), leap = try XCTUnwrap(StoryPlan.load(folder: world.pack.folder)?.bridge?.leap)
        let fish = try XCTUnwrap(world.actors["fish"]), duck = try XCTUnwrap(world.actors["duck"])
        let from = leap[0].vec2, to = leap[1].vec2, room = fish.reach + duck.reach
        world.stories.isOn = false
        func put(_ actor: Actor, _ at: SIMD2<Float>) { actor.entity.position = SIMD3<Float>(at.x, actor.home.y, at.y) }
        /// 跳一次，再看两秒。返回跳没跳起来、刚落下时离多远、落下以后两只离得最近多少米。
        func jump(to: SIMD2<Float>, _ note: String) -> (isUp: Bool, first: Float, near: Float) {
            var isDone = false, isUp = false, first = Float.infinity, near = Float.infinity, time: Float = 0, after: Float = 0
            let role = Role(actor: fish, stories: world.stories, haste: 2)
            fish.enterStage(role)
            role.then(.leap(to: to) { _ in isDone = true }, .until(always: true) { _ in false })
            while after < 2, time < 15 {
                world.update(dt: Self.step)
                time += Self.step
                if role.isLeaping { isUp = true }
                guard isDone else { continue }
                let far = Geo.distance(fish.spot, duck.spot)
                if after == 0 { first = far }
                after += Self.step
                near = min(near, far)
            }
            XCTAssertTrue(isDone, "\(note)：一直等着，故事卡住了")
            role.dismiss()
            return (isUp, first, near)
        }

        // 小鸭子正演着别的，一直停在落点上
        put(fish, from)
        put(duck, to)
        let stuck = Role(actor: duck, stories: world.stories, haste: 1)
        duck.enterStage(stuck)
        stuck.then(.until(always: true) { _ in false })
        let blocked = jump(to: to, "停着不走")
        XCTAssertFalse(blocked.isUp, "落点上有小鸭子还跳")
        XCTAssertGreaterThan(blocked.near, room, "碰到小鸭子了")
        stuck.dismiss()

        // 小鸭子闲着：请它让开，再跳
        put(fish, from)
        put(duck, to)
        let asked = jump(to: to, "请它让开")
        XCTAssertTrue(asked.isUp, "小鸭子没让开")
        XCTAssertGreaterThan(asked.near, room, "碰到小鸭子了")

        // 往回跳：起跳时落点是空的，跳在半空时小鸭子要从那里穿过去
        let far = room + 0.07, water = Set(nav.water.reachable(from: SIMD2(duck.home.x, duck.home.z), radius: duck.body))
        let sides = (0..<64).map { i -> SIMD2<Float> in
            let angle = Float(i) * .pi / 32
            return SIMD2(cos(angle), sin(angle)) * far
        }
        let side = try XCTUnwrap(sides.first { side in
            [from + side, from - side].allSatisfy { at in nav.water.index(at).map { water.contains($0) } ?? false }
        }, "落点两边都要有水")
        put(fish, to)
        put(duck, from + side)
        let cross = Role(actor: duck, stories: world.stories, haste: 3)
        duck.enterStage(cross)
        cross.then(.until(always: true) { _ in fish.script?.isLeaping == true }, .go(from - side), .until(always: true) { _ in false })
        let crossed = jump(to: from, "穿过落点")
        XCTAssertTrue(crossed.isUp)
        // 落下的那一刻，平时该留的空也要在：没占住落点的话，这时已经叠上好几厘米
        XCTAssertGreaterThan(crossed.first, room + Presence.gap - 0.001, "跳在半空时小鸭子游到落点上了")
        // 落稳以后，小鸭子一直没走近（Role.tight）就可以贴着过去，但不能比平时的 Role.still 更近
        XCTAssertGreaterThan(crossed.near, (room + Presence.gap) * Role.still - 0.001, "落下以后小鸭子挤到小鱼身上了")
        cross.dismiss()
    }

    /// 演到一半点它：转过来开心一下，再接着演。
    func testTappedAnimalsAnswerAndTheStoryGoesOn() async throws {
        let world = try await load()
        for kind in world.stories.kinds {
            XCTAssertTrue(begin(kind, in: world))
            run(world, 12)
            for role in world.stories.roles where !role.isOver {
                world.greet(role.actor.element.id)
                var isAnswered = role.actor.isAnswering
                for _ in 0..<240 where !isAnswered {
                    world.update(dt: Self.step)
                    isAnswered = role.actor.isAnswering
                }
                XCTAssertTrue(isAnswered, "\(kind) 里点 \(role.actor.element.id) 没反应")
            }
            for _ in 0..<Int(170 / Self.step) where world.stories.isPlaying { world.update(dt: Self.step) }
            XCTAssertFalse(world.stories.isPlaying, "\(kind) 被点过以后没有演完")
            checkEveryoneIsDown(world, "\(kind) 被点过")
        }
    }

    /// 有愿望等着：正在演的早点散场，把动物让出来。
    func testWishesComeFirst() async throws {
        let world = try await load()
        XCTAssertTrue(begin(.bridge, in: world))
        run(world, 25)
        var isReady = false
        world.wishes.onEvent = { if case .ready = $0 { isReady = true } }
        world.stories.isWishWaiting = { true }
        // 桥上的就地掉头，试玩版里最慢 22 秒
        for _ in 0..<Int(45 / Self.step) where !isReady {
            world.update(dt: Self.step)
            if isReady { XCTAssertFalse(world.stories.isPlaying, "还在演就去许愿，会抢同一只动物") }
        }
        XCTAssertTrue(isReady, "小故事一直占着，许不了愿")
        checkEveryoneIsDown(world, "让给许愿")
        world.wishes.begin("rabbit")
        world.stories.isOn = true
        run(world, 20)
        XCTAssertFalse(world.stories.isPlaying, "许愿时不演小故事")
    }

    /// 散场时最后一只在桥上一直被点，走得很慢：掉头以后是它带头，别的排在后面等，不能堵死。
    func testSlowOneOnTheBridgeIsWaitedFor() async throws {
        let world = try await load()
        XCTAssertTrue(begin(.bridge, in: world))
        let team = Array(world.stories.roles.prefix(3)), last = try XCTUnwrap(team.last)
        for _ in 0..<Int(60 / Self.step) where !team.allSatisfy({ $0.isAway }) { world.update(dt: Self.step) }
        XCTAssertTrue(team.allSatisfy { $0.isAway }, "没有都上桥")
        world.stories.isWishWaiting = { true }
        for _ in 0..<Int(60 / Self.step) {
            if !last.actor.isAnswering { world.greet(last.actor.element.id) }
            world.update(dt: Self.step)
        }
        for _ in 0..<Int(120 / Self.step) where world.stories.isPlaying { world.update(dt: Self.step) }
        XCTAssertFalse(world.stories.isPlaying, "在桥上堵死了")
        checkEveryoneIsDown(world, "等最后一只")
    }

    /// 不管从哪儿走过来，三只都到得齐：先站好的不能把后来的挡在外面。
    func testEveryoneReachesTheBridge() async throws {
        let world = try await load()
        for round in 0..<4 {
            run(world, 8 + Float(round) * 5)
            XCTAssertTrue(begin(.bridge, in: world))
            // 过桥的有时只有两只（另一只正忙），后面那只是来跳水的小鱼，它跳在半空才算离开，不能一起等
            let team = world.stories.roles.filter { $0.actor.medium == .land }
            var time: Float = 0
            while time < 40, !team.allSatisfy({ $0.isAway || $0.isGone }) {
                world.update(dt: Self.step)
                time += Self.step
            }
            print("过桥 第 \(round) 次：\(team.count) 只，\(time) 秒到齐")
            XCTAssertTrue(team.allSatisfy { $0.isAway && !$0.isMissing },
                          "第 \(round) 次没到齐，\(time) 秒：\(team.map { "\($0.actor.element.id) \($0.actor.spot) 退出 \($0.isMissing)" })")
            for _ in 0..<Int(150 / Self.step) where world.stories.isPlaying { world.update(dt: Self.step) }
        }
    }

    /// 没上场的正站在桥头不走：请它让开，不能让要过桥的一直等到放弃。
    func testIdlersMakeWay() async throws {
        let world = try await load()
        for _ in 0..<5 {
            XCTAssertTrue(begin(.bridge, in: world))
            if world.stories.roles.filter({ $0.actor.medium == .land }).count == 3 { break }
            for _ in 0..<Int(150 / Self.step) where world.stories.isPlaying { world.update(dt: Self.step) }
        }
        let team = world.stories.roles.filter { $0.actor.medium == .land }
        XCTAssertEqual(team.count, 3)
        let idler = try XCTUnwrap(team.last), gate = try XCTUnwrap(StoryPlan.load(folder: try forest().folder)?.bridge).gate[0].vec2
        idler.leave()
        idler.actor.hush(true)      // 自己不会走开
        idler.actor.entity.position = SIMD3<Float>(gate.x, idler.actor.home.y, gate.y)
        for _ in 0..<Int(40 / Self.step) where !team.prefix(2).allSatisfy({ $0.isAway || $0.isGone }) { world.update(dt: Self.step) }
        XCTAssertTrue(team.prefix(2).allSatisfy { $0.isAway && !$0.isMissing }, "被站在桥头的挡住了")
        XCTAssertGreaterThan(Geo.distance(idler.actor.spot, gate), 0.2, "没有让开")
    }

    /// 小狗已经在对岸桥头边上停好，兔子才下桥：不能跟停好的小狗排队，要走得过去。
    func testParkedOneDoesNotBlockTheBridge() async throws {
        let world = try await load()
        XCTAssertTrue(begin(.bridge, in: world))
        let first = world.stories.roles[0], second = world.stories.roles[1]
        for _ in 0..<Int(60 / Self.step) where !second.isParked { world.update(dt: Self.step) }
        XCTAssertTrue(second.isParked, "第二只没有走到桥上")
        let stop = second.actor.entity.position
        func isAcross() -> Bool { first.isParked && first.actor.spot.x > 3.9 }
        for _ in 0..<Int(90 / Self.step) where !isAcross() {
            world.update(dt: Self.step)
            second.actor.entity.position = stop
        }
        XCTAssertTrue(isAcross(), "第一只没有走到对岸")
        for _ in 0..<Int(150 / Self.step) where world.stories.isPlaying { world.update(dt: Self.step) }
        XCTAssertFalse(world.stories.isPlaying, "第二只在桥上堵住了")
        checkEveryoneIsDown(world, "第一只先停好")
    }

    /// 散场时蝴蝶正飞去停在它头上：马上飞走，不追着走开了的那只。
    func testButterflyLeavesWhenTheNapIsCutShort() async throws {
        let world = try await load(), guest = try XCTUnwrap(world.actors["butterfly"])
        run(world, 10)
        // 蝴蝶正在扇翅膀打转时不会被请来（大家照样睡、自己醒）；等它空下来再开始，才测得到散场
        for _ in 0..<Int(120 / Self.step) where !world.stories.isPlaying {
            if guest.canPlay(flying: true), world.stories.start(.nap) { break }
            world.update(dt: Self.step)
        }
        XCTAssertTrue(world.stories.isPlaying, "没有开始打盹")
        XCTAssertNotNil(guest.script, "没有请蝴蝶")
        run(world, 15)
        func isComing() -> Bool { guest.script?.isAway == true && Geo.distance(guest.spot, SIMD2(guest.home.x, guest.home.z)) > 0.5 }
        for _ in 0..<Int(60 / Self.step) where !isComing() { world.update(dt: Self.step) }
        XCTAssertTrue(isComing(), "蝴蝶没有飞来")
        world.stories.isWishWaiting = { true }
        run(world, 1)
        XCTAssertFalse(world.stories.isPlaying, "蝴蝶还占着故事")
    }

    func testSwitchedOffMeansNoStories() async throws {
        let world = try await load()
        run(world, 40)
        XCTAssertFalse(world.stories.isPlaying, "没打开就不演")
        world.wishes.onEvent = { _ in }
        world.stories.isOn = true
        for _ in 0..<Int(60 / Self.step) where !world.stories.isPlaying { world.update(dt: Self.step) }
        XCTAssertTrue(world.stories.isPlaying)
    }
}
