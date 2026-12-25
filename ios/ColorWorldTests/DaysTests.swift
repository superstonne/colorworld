import RealityKit
import XCTest
@testable import ColorWorld

/// 每天的惊喜、白天黑夜、小动物记得她。只测规则，不加载模型，不用 GPU。
@MainActor
final class DaysTests: XCTestCase {
    private func content() throws -> DayContent {
        if let c = DayContent.bundled { return c }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../ColorWorld/Resources/daily.json")
        return try JSONDecoder().decode(DayContent.self, from: Data(contentsOf: file))
    }

    private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86400 + 3600) }
    private func dayOf(_ d: Date) -> Int { Int(d.timeIntervalSince1970 / 86400) }

    // MARK: 天色

    func testDayIsDayAndNightIsNight() throws {
        let clock = try content().clock
        for hour in [7.5, 9, 12, 15, 17] { XCTAssertEqual(clock.look(at: hour), .day, "\(hour) 点该是白天") }
        for hour in [20, 22, 23.99, 0, 3, 5.4] {
            let look = clock.look(at: hour)
            XCTAssertEqual(look.night, 1, accuracy: 0.001, "\(hour) 点该全黑")
            XCTAssertEqual(look.glow, 0, accuracy: 0.001)
        }
        let dusk = clock.look(at: 18.4)
        XCTAssertGreaterThan(dusk.glow, 0.9)
        XCTAssertLessThan(dusk.night, 0.4, "有晚霞时还看得清")
    }

    /// 天色一点点变，任何一分钟都看不出跳，过半夜也一样。
    func testSkyNeverJumps() throws {
        let clock = try content().clock
        var last = clock.look(at: 0)
        for minute in 1...(24 * 60) {
            let now = clock.look(at: Double(minute % (24 * 60)) / 60)
            XCTAssertLessThan(abs(now.night - last.night), 0.03, "\(minute) 分")
            XCTAssertLessThan(abs(now.glow - last.glow), 0.04, "\(minute) 分")
            last = now
        }
    }

    func testLookWalksTowardsTheGoal() {
        var look = DayClock.Look.day
        let night = DayClock.Look(night: 1, glow: 0)
        for _ in 0..<59 {
            let next = look.step(to: night, rate: 0.25, dt: 1.0 / 30)
            XCTAssertLessThan(next.night - look.night, 0.01)
            look = next
        }
        XCTAssertLessThan(look.night, 1)
        for _ in 0..<90 { look = look.step(to: night, rate: 0.25, dt: 1.0 / 30) }
        XCTAssertEqual(look, night)
    }

    func testBedtime() throws {
        let clock = try content().clock
        XCTAssertFalse(clock.isBedtime(19.9, bed: 20))
        XCTAssertTrue(clock.isBedtime(20, bed: 20))
        XCTAssertTrue(clock.isBedtime(1, bed: 20))
        XCTAssertFalse(clock.isBedtime(6, bed: 20))
        XCTAssertFalse(clock.isBedtime(22, bed: nil), "家长关掉了就不催睡")
    }

    // MARK: 惊喜

    func testAtMostOneGiftADay() throws {
        let content = try content()
        var past: [DayGift] = []
        XCTAssertTrue(DayGift.isDue(past: past, today: 100, dayOf: dayOf))
        var gift = try XCTUnwrap(DayGift.next(past: past, in: content, world: "forest", canPlant: true, canWrite: true))
        gift.made = date(100)
        past = [gift]
        XCTAssertFalse(DayGift.isDue(past: past, today: 101, dayOf: dayOf), "没打开的一直等着，不攒")
        past[0].opened = date(105)
        XCTAssertFalse(DayGift.isDue(past: past, today: 105, dayOf: dayOf), "刚打开过，明天再来")
        XCTAssertTrue(DayGift.isDue(past: past, today: 106, dayOf: dayOf))
        XCTAssertTrue(DayGift.isDue(past: past, today: 160, dayOf: dayOf), "隔了很久也照样来")
        XCTAssertTrue(DayGift.isDue(past: past, today: 99, dayOf: dayOf), "钟调回去也不卡住")
    }

    func testGiftsTakeTurns() throws {
        let content = try content()
        var past: [DayGift] = []
        for k in 0..<24 {
            var gift = try XCTUnwrap(DayGift.next(past: past, in: content, world: "forest", canPlant: true, canWrite: true))
            gift.made = date(k)
            gift.opened = date(k)
            XCTAssertNotEqual(gift.kind, past.last?.kind)
            XCTAssertNotNil(content.shape(gift.shape))
            XCTAssertNotNil(content.shape(gift.form))
            past.append(gift)
        }
        XCTAssertEqual(Set(past.map(\.kind)), Set(DayGift.Kind.allCases))
        XCTAssertEqual(Set(past.filter { $0.kind == .egg }.map(\.form)).count, content.hatchlings.count)
        XCTAssertEqual(Set(past.filter { $0.kind == .guest }.map(\.form)).count, content.friends.count)
        for _ in 0..<8 {
            let gift = try XCTUnwrap(DayGift.next(past: past, in: content, world: "x", canPlant: false, canWrite: false))
            XCTAssertTrue(gift.isFriend, "种不下、没人写信时换别的来")
            past.append(gift)
        }
    }

    func testGiftSurvivesSaving() throws {
        var gift = DayGift(kind: .egg, shape: "egg", inside: "chick", world: "forest")
        gift.opened = Date(timeIntervalSinceReferenceDate: 12345)
        gift.made = Date(timeIntervalSinceReferenceDate: 12000)
        gift.at = [1, 2]
        XCTAssertEqual(try JSONDecoder().decode(DayGift.self, from: JSONEncoder().encode(gift)), gift)
    }

    func testFlowerGrowsOvernightAndNeverWilts() {
        XCTAssertEqual(DayGift.stage(planted: 10, today: 10), 0)
        XCTAssertEqual(DayGift.stage(planted: 10, today: 11), 1)
        XCTAssertEqual(DayGift.stage(planted: 10, today: 12), 2)
        XCTAssertEqual(DayGift.stage(planted: 10, today: 400), 2)
        XCTAssertEqual(DayGift.stage(planted: 10, today: 9), 0)
        XCTAssertEqual(DayGift.sizes, DayGift.sizes.sorted())
    }

    // MARK: 线稿

    func testEveryShapeFitsThePaper() throws {
        let content = try content()
        for shape in [content.egg, content.letter] + content.hatchlings + content.flowers + content.friends {
            XCTAssertFalse(shape.word.isEmpty)
            let labels = shape.food.labels()
            for k in shape.parts.indices {
                XCTAssertTrue(labels.contains(UInt16(k + 2)), "\(shape.id) 的第 \(k) 块被盖住了")
                for p in Food.outline(shape.parts[k]) {
                    XCTAssertTrue((40...1560).contains(p.x) && (40...1160).contains(p.y), "\(shape.id) 第 \(k) 块出了纸")
                }
            }
        }
    }

    /// 她画在蛋上的都要在小家伙身上：身子和蛋一模一样，脸只占一小点。
    func testHatchlingWearsTheWholeEgg() throws {
        let content = try content(), egg = content.egg.food.labels()
        let whole = egg.filter { $0 > 1 }.count
        for shape in content.hatchlings {
            let body = try XCTUnwrap(shape.body)
            XCTAssertEqual(shape.parts[body], content.egg.parts[0])
            let labels = shape.food.labels(), skin = shape.skin
            let kept = zip(egg, labels).filter { $0 > 1 && skin.contains(Int($1)) }.count
            XCTAssertGreaterThan(Double(kept) / Double(whole), 0.86, "\(shape.id) 的脸盖住了太多她的画")
            for k in shape.parts.indices {
                XCTAssertTrue(skin.contains(k + 2) != (shape.fills(main: "#ff0000")[String(k + 2)] != nil), "\(shape.id) 第 \(k) 块没有颜色")
            }
        }
    }

    // MARK: 统一画法

    /// 换成暖色的线：只有印好的线变，她画的一点不动。
    func testWarmLinesLeaveHerPaintAlone() throws {
        let content = try content()
        for shape in [content.egg, content.letter, try XCTUnwrap(content.friends.first)] {
            let sheet = try XCTUnwrap(DayDress.sheet(shape)), engine = PaperEngine(artID: shape.id, sheet: sheet, fills: ["2": "#0a84ff", "3": "#ff3b30"])
            let old = try XCTUnwrap(engine.textureImage()), new = Toy.relined(old, by: engine), line = try XCTUnwrap(engine.lineImage(in: Toy.warm))
            let before = try bytes(old), after = try bytes(new), ink = try bytes(line)
            var moved = 0, dyed = 0
            for i in stride(from: 0, to: before.count, by: 4) {
                let isSame = (0..<3).allSatisfy { abs(Int(before[i + $0]) - Int(after[i + $0])) <= 1 }
                if ink[i + 3] == 0, !isSame { moved += 1 }
                if ink[i + 3] == 255, !isSame { dyed += 1 }
            }
            XCTAssertEqual(moved, 0, "\(shape.id)：线以外的颜色变了")
            XCTAssertGreaterThan(dyed, 1000, "\(shape.id)：线没有换颜色")
        }
    }

    private func bytes(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(Paper.makeContext(width: image.width, height: image.height))
        context.draw(image, in: Paper.bounds(context))
        let data = try XCTUnwrap(context.data), row = context.bytesPerRow
        return (0..<image.height).flatMap { y in [UInt8](UnsafeRawBufferPointer(start: data + y * row, count: image.width * 4)) }
    }

    /// 出现和消失都是一点点来的，不冲过头。
    func testThingsComeAndGoGently() {
        let thing = DayThing(gift: DayGift(kind: .egg, shape: "egg", world: "forest"), toy: Entity(), size: 0.5, at: .zero, scale: 0)
        var last = thing.holder.scale.x
        func run(up: Bool) {
            for _ in 0..<60 {
                thing.update(dt: 1.0 / 60, time: 0, eye: [0, 1, 5])
                let now = thing.holder.scale.x
                XCTAssertLessThan(abs(now - last), 0.04)
                XCTAssertGreaterThanOrEqual((now - last) * (up ? 1 : -1), 0)
                XCTAssertLessThanOrEqual(now, 1)
                last = now
            }
        }
        thing.grow(to: 1)
        run(up: true)
        XCTAssertEqual(last, 1, accuracy: 0.001)
        thing.leave()
        run(up: false)
        XCTAssertTrue(thing.isGone)
        XCTAssertLessThan(last, 0.002)
    }

    /// 旧画面里的东西不描边、影子照旧；没有新画面时换样子也不留下旧的。
    func testOldPictureStaysAsItWas() {
        let thing = DayThing(gift: DayGift(kind: .guest, shape: "bear", world: "rainbow"), toy: Entity(), size: 0.5, at: .zero, scale: 1), new = Entity()
        thing.dress(in: nil)
        thing.wear(new, in: nil)
        XCTAssertTrue(thing.toy === new)
        XCTAssertTrue(new.children.isEmpty)
    }

    // MARK: 记得她

    private func memory(_ deed: DayMemory.Deed, day: Int, color: (String, String)? = ("blue", "蓝色"), picture: String = "a") -> DayMemory {
        DayMemory(who: "rabbit", deed: deed, color: color.map { (en: $0.0, zh: $0.1) }, day: day, picture: picture)
    }

    func testRemembersTheLatestThingBeforeToday() throws {
        let apple = memory(.food(word: "apple", zh: "苹果"), day: 9), old = memory(.surprise, day: 3, picture: "b")
        let today = memory(.painted, day: 10, picture: "c"), same = memory(.painted, day: 9, picture: "d")
        XCTAssertEqual(DayMemory.pick(from: [today, same, old, apple], today: 10, told: nil), apple)
        XCTAssertEqual(DayMemory.pick(from: [old, apple], today: 10, told: "a"), old, "昨天说过的换一件")
        XCTAssertEqual(DayMemory.pick(from: [apple], today: 10, told: "a"), apple, "只有一件就再说一次")
        XCTAssertNil(DayMemory.pick(from: [today], today: 10, told: nil), "今天才画的不算记得")
        XCTAssertNil(DayMemory.pick(from: [memory(.painted, day: 1, color: nil)], today: 10, told: nil), "说不出颜色就不说")
    }

    func testMemoryLines() {
        let apple = memory(.food(word: "apple", zh: "苹果"), day: 9)
        XCTAssertEqual(apple.line(today: 10, knows: true).en, "You gave me a blue apple!")
        XCTAssertEqual(apple.line(today: 10, knows: true).zh, "你昨天给我画了蓝色的苹果！")
        XCTAssertEqual(apple.line(today: 10, knows: true).told(by: "兔子"), "兔子记得你昨天给它画了蓝色的苹果！", "主播转述")
        XCTAssertEqual(apple.line(today: 10, knows: false).en, "A blue apple!")
        XCTAssertEqual(apple.line(today: 20, knows: true).zh, "你上次给我画了蓝色的苹果！", "不说她几天没来")
        XCTAssertEqual(memory(.food(word: "apple", zh: "苹果"), day: 9, color: nil).line(today: 10, knows: true).en, "You gave me an apple!")
        XCTAssertEqual(memory(.painted, day: 9).line(today: 10, knows: true).en, "You painted me blue!")
        XCTAssertEqual(apple.words, ["color:blue", "apple"])
    }

    // MARK: 空地

    func testSpotsKeepTheirDistance() throws {
        let rows = (0..<40).map { y in String((0..<40).map { x -> Character in
            let edge = min(x, y, 39 - x, 39 - y)
            return Character(String(min(edge, 9)))
        }) }
        let grid = try XCTUnwrap(NavGrid(origin: SIMD2(-2, -2), cell: 0.1, unit: 0.05, rows: rows))
        var taken: [Crowd] = []
        for _ in 0..<8 {
            let p = try XCTUnwrap(DaySpots.find(in: grid, near: SIMD2(0, 2), clear: DaySpots.beds, apart: taken))
            XCTAssertTrue(taken.allSatisfy { Geo.distance($0.at, p) >= 0.55 })
            XCTAssertLessThanOrEqual(grid.clearance(p), 0.31)
            taken.append(Crowd(at: p, radius: 0.55))
        }
        XCTAssertNil(DaySpots.find(in: grid, near: .zero, clear: DaySpots.open, apart: [Crowd(at: .zero, radius: 9)]))
    }

    /// 每个世界的门口都走得到，也住得下新朋友、种得下好几朵花，互相不挤。
    func testEveryWorldHasRoom() throws {
        struct World: Decodable { let nav: NavMap? }
        let c = try content()
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../ColorWorld/Resources/worlds")
        for (id, porch) in c.porch {
            let nav = try JSONDecoder().decode(World.self, from: Data(contentsOf: folder.appendingPathComponent(id + "/world.json"))).nav
            let land = try XCTUnwrap(nav?.land), door = SIMD2<Float>(porch[0], porch[1])
            XCTAssertGreaterThan(land.clearance(door), 0.25, "\(id) 的门口太窄")
            var taken = [Crowd(at: door, radius: 0.9)], friends = 0, flowers = 0
            while friends < 3, let p = DaySpots.find(in: land, near: door, clear: DaySpots.open, apart: taken) {
                XCTAssertLessThan(Geo.distance(p, door), 4)
                taken.append(Crowd(at: p, radius: 0.75))
                friends += 1
            }
            while flowers < 12, let p = DaySpots.find(in: land, near: [0, 4.2], clear: DaySpots.beds, apart: taken) {
                taken.append(Crowd(at: p, radius: 0.45))
                flowers += 1
            }
            XCTAssertEqual(friends, 3, id)
            XCTAssertGreaterThanOrEqual(flowers, 6, id)
        }
    }

    // MARK: 存档

    /// 关掉 App 再打开：没打开的还在等，打开过的在架子上，今天说过的不再说；清空以后什么都不剩。
    func testStoreRemembers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("days-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let works = ArtStore(root: root), store = DayStore(works: works)
        XCTAssertNil(store.waiting)
        var gift = DayGift(kind: .egg, shape: "egg", inside: "chick", world: "forest")
        store.keep(gift)
        XCTAssertEqual(DayStore(works: works).waiting?.id, gift.id)
        gift.opened = Date()
        gift.at = [1, 2]
        store.keep(gift)
        store.recalled("apple", on: 7)
        let again = DayStore(works: works)
        XCTAssertNil(again.waiting)
        XCTAssertEqual(again.gallery(in: "forest").map(\.at), [[1, 2]])
        XCTAssertTrue(again.gallery(in: "rainbow").isEmpty)
        XCTAssertTrue(again.hasRecalled(on: 7))
        XCTAssertFalse(again.hasRecalled(on: 8))
        XCTAssertEqual(again.told, "apple")
        again.forget()
        works.clearAll()
        XCTAssertTrue(DayStore(works: works).gifts.isEmpty)
    }
}
