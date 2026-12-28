import RealityKit
import XCTest
@testable import ColorWorld

/// 「它会不会」和涂色时的陪聊：问的和做的对得上，隔得开，她动笔时不说话。
@MainActor
final class AnimalTalkTests: XCTestCase {
    private func forest() throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }) }

    // MARK: 它会不会

    private func ask(_ animal: WorldPack.Element, round: Int, last: String? = nil, heard: @escaping (Command) -> Int = { _ in 3 }) -> CanPlan.Ask? {
        CanPlan.next(can: animal.can ?? [], cannot: animal.cannot ?? [], behavior: animal.behavior, commands: Command.all, round: round, last: last, heard: heard)
    }

    /// 每只动物、每一轮：说会的真的会，说不会的真的不会，做给她看的一定是它会的。
    func testAnswersMatchWhatItDoes() throws {
        let animals = try forest().elements.filter { $0.can != nil }
        XCTAssertTrue(Set(animals.map(\.id)).isSuperset(of: ["rabbit", "cat", "dog", "bird", "fish"]))
        for animal in animals {
            var last: String?
            for round in 0..<12 {
                let one = try XCTUnwrap(ask(animal, round: round, last: last), animal.id)
                XCTAssertEqual(animal.can?.contains(one.command.id), one.isAble)
                XCTAssertEqual(animal.cannot?.contains(one.command.id) ?? false, !one.isAble)
                XCTAssertEqual(animal.can?.contains(one.shown.id), true)
                XCTAssertTrue(one.shown.fits(animal.behavior), "\(animal.id) 演不出 \(one.shown.id)")
                last = one.command.id
            }
        }
    }

    func testHowItIsAsked() throws {
        let world = try forest(), bird = try XCTUnwrap(world.element("bird")), fish = try XCTUnwrap(world.element("fish"))
        let first = try XCTUnwrap(ask(bird, round: 0))
        XCTAssertEqual(first.question("bird"), "Can it fly?")
        XCTAssertEqual(first.answer, "Yes! Look!")
        let no = try XCTUnwrap(ask(fish, round: 3) { $0.id == "fly" ? 1 : $0.id == "swim" ? 5 : 0 })
        XCTAssertEqual(no.question("fish"), "Can the fish fly?")
        XCTAssertEqual(no.answer, "No! It can swim!")
        XCTAssertEqual(no.questionChinese("小鱼"), "小鱼会飞吗？")
        XCTAssertEqual(ask(fish, round: 1) { _ in 0 }?.isAble, true, "没听过的动作它演不出来，不问")
        XCTAssertNil(ask(try XCTUnwrap(world.element("tree1")), round: 0))
    }

    func testWalkIsForWalkers() throws {
        let walk = try XCTUnwrap(Command.all.first { $0.id == "walk" })
        XCTAssertTrue(walk.fits("walk"))
        for other in ["fly", "swim", "kid"] { XCTAssertFalse(walk.fits(other)) }
    }

    /// 每只会的动物都凑得近、不被挤开；跑比走快得多。
    func testCameraComesClose() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        XCTAssertGreaterThan(Command.Move.dash, Command.Move.stroll * 2.5)
        let pack = try forest(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let world = World3D(pack: pack, store: ArtStore(root: root))
        try await world.load()
        for _ in 0..<200 where !world.isMeasured { try await Task.sleep(nanoseconds: 100_000_000) }
        let home = world.destination
        for animal in pack.elements {
            guard let can = animal.can, let actor = world.actors[animal.id] else { continue }
            world.lookAtWisher(animal.id)
            print("凑近 \(animal.id)：\(world.destination.distance) 米，个子 \(actor.size) 米")
            XCTAssertLessThan(world.destination.distance, (1.1 + actor.size * 2.4) * 1.31, animal.id)
            for command in Command.all where can.contains(command.id) {
                world.watch(animal.id, over: command.move.places(for: actor, in: world))
                print("  看它 \(command.id)：\(world.destination.distance) 米")
                XCTAssertLessThan(world.destination.distance, home.distance * 0.6, "\(animal.id) \(command.id)")
            }
            world.goBack(to: home)
            XCTAssertEqual(world.destination.distance, home.distance, accuracy: 0.05)
        }
    }

    /// 走到树、走到房子：每个有这句口令的世界，都至少有一只走得到它边上；水里、天上的不去。
    func testWalkersReachTheTree() async throws {
        let friends = try XCTUnwrap(Friends.bundled)
        for pack in WorldPack.bundled() where !friends.goals(in: pack.id).isEmpty {
            let world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            try await world.load()
            for goal in friends.goals(in: pack.id) {
                let to = try XCTUnwrap(goal.to)
                XCTAssertNotNil(world.entities[to], "\(pack.id) 里没有 \(to)")
                let spots = world.actors.compactMapValues { Command.Move.way(to: to, for: $0, in: world) }, box = world.box(to)
                print("\(pack.id) 走得到 \(to)（中心 \(box.center)，大小 \(box.extents)）：\(spots)")
                XCTAssertFalse(spots.isEmpty, "\(pack.id) \(to)")
                XCTAssertTrue(spots.keys.allSatisfy { world.actors[$0]?.element.behavior == "walk" }, "\(pack.id) \(to)")
            }
        }
    }

    /// 点了谁都过不去的地方（河对岸）：最近的那只朝那边走到头，走到了说一句，不会没有反应。
    func testSomeoneAlwaysComes() async throws {
        let world = World3D(pack: try forest(), store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        XCTAssertNil(PlayScene.call(to: [4.6, 0.2], in: world), "都还没活过来")
        for actor in world.actors.values { actor.wake(true) }
        for _ in 0..<1200 where !world.actors.values.contains(where: { $0.element.behavior == "walk" && $0.canPlay() }) {
            for actor in world.actors.values { actor.update(dt: 1 / 60, among: []) }
        }
        let far = SIMD2<Float>(4.6, 0.2)
        XCTAssertTrue(world.actors.values.allSatisfy { $0.footing(near: far, within: 0.8) == nil }, "隔着河")
        var said: [String] = []
        let who = try XCTUnwrap(PlayScene.call(to: far, in: world, short: { said.append($0) })), actor = try XCTUnwrap(world.actors[who])
        XCTAssertEqual(actor.element.behavior, "walk")
        let spot = try XCTUnwrap(actor.footing(near: far, within: .infinity))
        for _ in 0..<3600 where said.isEmpty { actor.update(dt: 1 / 60, among: []) }
        XCTAssertEqual(said, [who], "走到头说一句")
        XCTAssertLessThan(Geo.distance(actor.spot, spot), 0.1)
    }

    /// 聊天时小鱼浮到水面上，聊完沉回原来的地方。
    func testFishComesUpToChat() async throws {
        let world = World3D(pack: try forest(), store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        let fish = try XCTUnwrap(world.actors["fish"])
        fish.wake(true)
        for _ in 0..<1200 where !fish.canPlay() { fish.update(dt: 1 / 60, among: []) }
        let low = fish.entity.position.y
        let (role, _) = try XCTUnwrap(PlayScene.poise("fish", in: world))
        for _ in 0..<120 { fish.update(dt: 1 / 60, among: []) }
        XCTAssertEqual(fish.entity.position.y, low + fish.rise, accuracy: 0.002)
        XCTAssertGreaterThan(fish.center.y, Actor.water, "身子大半在水面上")
        role.dismiss()
        for _ in 0..<30 { fish.update(dt: 1 / 60, among: []) }
        XCTAssertEqual(fish.entity.position.y, low, accuracy: 0.002)
        XCTAssertEqual(world.actors["duck"]?.rise, 0, "鸭子本来就在水面上")
    }

    /// 谁走到镜头前面算挡着。
    func testWhoIsInTheWay() {
        let eye = SIMD3<Float>(0, 1, 3), bird = SIMD3<Float>(0, 0.4, 0)
        XCTAssertTrue(World3D.covers([0, 0.7, 1.5], size: 0.5, from: eye, to: bird))
        XCTAssertFalse(World3D.covers([1, 0.7, 1.5], size: 0.5, from: eye, to: bird), "在旁边")
        XCTAssertFalse(World3D.covers([0, 0.2, -1], size: 0.5, from: eye, to: bird), "在后面")
        XCTAssertFalse(World3D.covers([0, 1.4, 4], size: 0.5, from: eye, to: bird), "在镜头后面")
    }

    /// 正飞着的小鸟也能问：先回到落脚的地方停好，再等着。
    func testFlyingBirdCanBeAsked() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try forest(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let world = World3D(pack: pack, store: ArtStore(root: root))
        try await world.load()
        let bird = try XCTUnwrap(world.actors["bird"])
        bird.wake(true)
        // 等它自己飞出去
        for _ in 0..<12000 where bird.isPerched || !bird.canPlay(flying: true) { bird.update(dt: 1 / 60, among: []) }
        try XCTSkipIf(bird.isPerched, "减弱动态效果时它不飞")
        XCTAssertFalse(bird.canPlay(), "飞着的不来演别的")
        let (role, go) = try XCTUnwrap(PlayScene.poise("bird", in: world))
        for _ in 0..<600 { bird.update(dt: 1 / 60, among: []) }
        XCTAssertTrue(bird.isPerched)
        XCTAssertFalse(role.isGone, "停好了等着问")
        XCTAssertFalse(go.isGiven)
        role.dismiss()
    }

    // MARK: "It can fly. What is it?"

    func testRiddleAcceptsEveryAnimalThatCan() throws {
        let world = try forest(), book = LanguageBook(file: nil)
        XCTAssertTrue(Ladder.riddles(in: world, book: book).isEmpty, "没听熟不问")
        for _ in 0..<Ladder.familiar { for c in Command.all { book.heard(c.key, in: "tap") } }
        let riddles = Ladder.riddles(in: world, book: book)
        XCTAssertEqual(riddles.map(\.prompt), ["It can fly. What is it?"], "有一只说不清的动作不问")
        XCTAssertEqual(riddles.first?.targets, ["bird", "duck", "butterfly"])
    }

    /// 只替掉一部分「找一找」，题目不多也不少。
    func testRiddlesReplaceSomeQuestions() throws {
        let world = try forest(), book = LanguageBook(file: nil)
        for word in ["rabbit", "cat", "dog", "bird"] { for place in ["tap", "paint", "wake"] { book.heard(word, in: place) } }
        for _ in 0..<Ladder.familiar { book.heard("say:fly", in: "tap") }
        let asked = (0..<12).compactMap { Ladder.next(in: world, book: book, painted: [:], variant: $0)?.prompt }
        XCTAssertEqual(asked.count, 12)
        let riddles = asked.filter { $0.hasPrefix("It can") }.count
        XCTAssertGreaterThan(riddles, 0)
        XCTAssertLessThan(riddles, 12)
    }

    // MARK: 涂色时陪聊

    private let blue = PaintChat.Tint(en: "blue", zh: "蓝色"), orange = PaintChat.Tint(en: "orange", zh: "橙色")

    private func parts(_ id: String) throws -> [WorldPack.BodyPart] { try XCTUnwrap(try forest().element(id)?.body) }

    /// 内容包里写的每一块都真的在涂色纸上。
    func testPartsAreOnThePaper() throws {
        let world = try forest()
        for animal in world.elements {
            guard let body = animal.body else { continue }
            let sheet = try XCTUnwrap(world.sheet(for: animal))
            for part in body { XCTAssertTrue(sheet.inside.isSuperset(of: part.regions), "\(animal.id) 的 \(part.word)") }
        }
    }

    func testNeverWhileSheIsDrawingOrSomeoneIsTalking() throws {
        var chat = PaintChat(parts: try parts("rabbit"), now: 0)
        chat.painted(5, tint: blue, at: 20)
        XCTAssertNil(chat.next(now: 22, isDrawing: true, isTalking: false, fills: [:]) { _ in 0 })
        XCTAssertNil(chat.next(now: 22, isDrawing: false, isTalking: true, fills: [:]) { _ in 0 })
        XCTAssertNil(chat.next(now: 20.5, isDrawing: false, isTalking: false, fills: [:]) { _ in 0 }, "刚停笔")
        XCTAssertNil(chat.next(now: 40, isDrawing: false, isTalking: false, fills: [:]) { _ in 0 }, "停了很久，不提了")
        XCTAssertNotNil(chat.next(now: 22, isDrawing: false, isTalking: false, fills: [:]) { _ in 0 })
        XCTAssertNil(chat.next(now: 60, isDrawing: false, isTalking: false, fills: [:]) { _ in 0 }, "没有再涂就不说")
    }

    /// 一直涂个不停：两句之间至少隔 12 秒，一张画也说不了几句。
    func testLinesAreFarApart() throws {
        var chat = PaintChat(parts: try parts("rabbit"), now: 0), times: [Double] = []
        for second in stride(from: 0.0, to: 600, by: 2) {
            chat.painted([2, 3, 4, 5, 6, 8][Int(second / 2) % 6], tint: Int(second) % 4 == 0 ? blue : orange, at: second)
            if chat.next(now: second + 1.5, isDrawing: false, isTalking: false, fills: [:], times: { _ in 0 }) != nil { times.append(second) }
        }
        XCTAssertGreaterThan(times.count, 2)
        XCTAssertLessThanOrEqual(times.count, PaintChat.most)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(times.first), 12)
        for (a, b) in zip(times, times.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 12) }
    }

    func testSkippingMakesItTalkLess() throws {
        var chat = PaintChat(parts: [], now: 0)
        for _ in 0..<10 { chat.skipped() }
        XCTAssertEqual(chat.wait, PaintChat.longest)
        for _ in 0..<10 { chat.listened() }
        XCTAssertEqual(chat.wait, PaintChat.gap)
    }

    func testWhatItSays() throws {
        var known = 0
        func say(_ animal: String, _ region: Int, _ tint: PaintChat.Tint?, _ fills: [Int: PaintChat.Tint]) throws -> PaintChat.Line? {
            var chat = PaintChat(parts: try parts(animal), now: 0)
            // 开头那句先说颜色
            chat.painted(-1, tint: orange, at: 20)
            XCTAssertEqual(chat.next(now: 22, isDrawing: false, isTalking: false, fills: [:], times: { _ in 0 })?.en, "Ooh, what colour is it? It's orange!")
            chat.painted(region, tint: tint, at: 50)
            return chat.next(now: 52, isDrawing: false, isTalking: false, fills: fills) { _ in known }
        }
        XCTAssertEqual(try say("rabbit", 5, blue, [5: blue])?.en, "It has two ears.")
        XCTAssertEqual(try say("fish", 2, orange, [2: orange])?.en, "It has an orange tail.")
        known = PaintChat.familiar
        XCTAssertEqual(try say("rabbit", 5, blue, [5: blue, 8: blue])?.en, "Two blue ears!")
        XCTAssertEqual(try say("rabbit", 5, blue, [5: blue, 8: blue])?.zh, "两只蓝色的耳朵！")
        XCTAssertEqual(try say("rabbit", 5, blue, [5: blue, 8: orange])?.en, "It has two ears.", "两只耳朵颜色不一样，不说 two blue ears")
        XCTAssertEqual(try say("bird", 7, blue, [7: blue])?.en, "Two blue feet!")
        XCTAssertEqual(try say("fish", 2, blue, [2: blue])?.en, "A blue tail!")
        XCTAssertNil(try say("fish", 2, nil, [:]), "魔法笔说不出颜色，只有一条的尾巴就不说")
    }
}
