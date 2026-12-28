import RealityKit
import XCTest
@testable import ColorWorld

/// 菜地：长几个、怎么数、小动物要什么、存不存得住。不加载模型，不用 GPU。
@MainActor
final class GardenTests: XCTestCase {
    private var root: URL!
    private var works: ArtStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("garden-" + UUID().uuidString, isDirectory: true)
        works = ArtStore(root: root)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func farm() throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.garden != nil }) }
    private func crop(_ word: String, count: Int, picked: Int = 0, given: Int = 0, color: String? = nil) -> Crop {
        Crop(word: word, world: "farm", planted: Date(), count: count, picked: picked, given: given, color: color)
    }

    // MARK: 内容

    func testTheFarmHasAGarden() throws {
        let garden = try XCTUnwrap(farm().garden)
        XCTAssertNil(garden.mistake)
        XCTAssertGreaterThanOrEqual(garden.crops.count, 5)
        for prop in [garden.sprout, garden.crate] {
            let sheet = try XCTUnwrap(Food.sheet(Food(word: "prop", zh: "", parts: prop.parts, taste: nil)))
            XCTAssertEqual(sheet.inside.count, prop.parts.count, "每一块都看得见，颜色才对得上")
        }
        for bed in garden.beds { XCTAssertTrue(garden.isBare(bed[0], bed[1])) }
        XCTAssertFalse(garden.isBare(garden.guest[0], garden.guest[1]))
    }

    func testMistakesAreFound() {
        let prop = Garden.Prop(parts: ["E 800 600 300 300"], colors: ["#7ccb5a"])
        func garden(beds: [[Float]] = [[0, 0], [1, 0]], plot: [Float] = [-1, -1, 2, 1], crops: [String] = ["carrot", "lemon"], crate: Garden.Prop? = nil) -> Garden {
            Garden(beds: beds, plot: plot, basket: [3, 0], guest: [4, 0], crops: crops, sprout: prop, crate: crate ?? prop)
        }
        XCTAssertNil(garden().mistake)
        XCTAssertNotNil(garden(beds: [[0, 0]]).mistake)
        XCTAssertNotNil(garden(beds: [[0, 0], [5, 0]]).mistake, "种在土外面，会长在草里")
        XCTAssertNotNil(garden(plot: []).mistake)
        XCTAssertNotNil(garden(crops: ["carrot", "rocket"]).mistake)
        XCTAssertNotNil(garden(crate: Garden.Prop(parts: ["E 800 600 300 300"], colors: [])).mistake)
    }

    /// 翻好的土里不长草，别处一根不少。
    func testNoGrassInTheBeds() throws {
        let pack = try farm(), garden = try XCTUnwrap(pack.garden)
        let plan = try XCTUnwrap(LushPlan.load(pack.folder)), bin = try Data(contentsOf: pack.folder.appendingPathComponent("lush.bin"))
        let all = LushSprig.grow(plan, bin: bin, level: .low).reduce(0) { $0 + $1.count }
        let less = LushSprig.grow(plan, bin: bin, level: .low, around: garden).reduce(0) { $0 + $1.count }
        XCTAssertLessThan(less, all)
        XCTAssertGreaterThan(Double(less), Double(all) * 0.9)
    }

    // MARK: 数和说

    func testCountsChangeAndFit() {
        XCTAssertEqual(Set((0..<8).map { Harvest.count(before: $0, most: 5) }), [2, 3, 4, 5])
        XCTAssertTrue((0..<8).allSatisfy { (2...3).contains(Harvest.count(before: $0, most: 3)) })
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Harvest.they("potato").en, "They are potatoes!")
        XCTAssertEqual(Harvest.howMany("carrot").en, "How many carrots are there?")
        XCTAssertEqual(Harvest.howMany("carrot").zh, "有几根胡萝卜呀？")
        XCTAssertEqual(Harvest.counted(2).en, "Two!")
        XCTAssertEqual(Harvest.counted(2).zh, "二！")
        XCTAssertEqual(Harvest.thereAre(3, "mango").en, "There are three mangoes!")
        XCTAssertEqual(Harvest.please(.init(word: "carrot", color: "orange", count: 2)).en, "Two orange carrots, please!")
        XCTAssertEqual(Harvest.please(.init(word: "lemon", color: nil, count: 1)).en, "One lemon, please!")
        XCTAssertEqual(Harvest.please(.init(word: "lemon", color: nil, count: 2)).zh, "我想要两个柠檬！")
        XCTAssertEqual(Harvest.thats(crop("onion", count: 2)).en, "That's an onion!")
        XCTAssertEqual(Harvest.taste("lemon").en, "Ooh, sour!")
        XCTAssertNotEqual(Harvest.taste("carrot").en, Harvest.taste("lemon").en)
    }

    // MARK: 小动物要什么

    /// 只要篮子里拿得出来的。
    func testOrdersCanAlwaysBeFilled() {
        let basket = [crop("carrot", count: 5, picked: 5, given: 1, color: "#ff3b30"), crop("lemon", count: 3, picked: 3, given: 2), crop("bean", count: 4, picked: 0), crop("onion", count: 2, picked: 2, given: 2)]
        var words = Set<String>()
        for round in 0..<12 {
            guard let order = Harvest.next(from: basket, round: round) else { return XCTFail("篮子里有东西") }
            words.insert(order.word)
            let there = basket.filter { order.fits($0) }.map(\.stored).reduce(0, +)
            XCTAssertGreaterThanOrEqual(there, order.count)
            XCTAssertGreaterThan(order.count, 0)
        }
        XCTAssertEqual(words, ["carrot", "lemon"])
        XCTAssertNil(Harvest.next(from: [crop("bean", count: 4)], round: 0), "还没摘的不能要")
    }

    func testColorMatters() {
        let red = crop("carrot", count: 2, picked: 2, color: "#ff3b30"), plain = crop("carrot", count: 2, picked: 2)
        let order = Harvest.next(from: [red], round: 0)
        XCTAssertEqual(order?.color, "red")
        XCTAssertEqual(order?.fits(red), true)
        XCTAssertEqual(order?.fits(plain), false)
    }

    // MARK: 存档

    func testCropsSurviveARestart() throws {
        let store = CropStore(works: works), food = try XCTUnwrap(Food.find("carrot")), sheet = try XCTUnwrap(Food.sheet(food))
        var one = store.draft("carrot", in: "farm")
        let engine = store.open(one, sheet: sheet)
        let points = sheet.points()
        XCTAssertTrue(engine.fill(at: try XCTUnwrap(points[try XCTUnwrap(sheet.inside.min())])))
        store.save(one, engine: engine)
        XCTAssertEqual(store.draft("carrot", in: "farm").id, one.id, "没画完的接着画")
        one.planted = Date()
        one.count = 4
        one.picked = 3
        one.given = 1
        store.save(one, engine: engine, done: true)
        store.keep(one)
        XCTAssertNotNil(store.picture(of: one))

        let later = CropStore(works: works), back = try XCTUnwrap(later.planted(in: "farm").first)
        XCTAssertEqual(back.id, one.id)
        XCTAssertEqual([back.ripe, back.stored], [1, 2])
        XCTAssertNotNil(later.picture(of: back))
        XCTAssertNotEqual(later.draft("carrot", in: "farm").id, one.id, "种下去的不再改，下次是新的一张")
        works.clearAll()
        later.forget()
        XCTAssertTrue(later.all(in: "farm").isEmpty, "家长清空作品时一起清掉")
    }

    // MARK: 放在篮子里

    /// 篮子转过来看着她，里面的跟着走；正往里跳的也落得准。
    func testThingsFollowTheBasket() {
        let thing = Thing(id: "a", toy: Entity(), size: 0.3, at: .zero, scale: 1)
        thing.jump(to: [1, 0, 0])
        thing.follow([2, 0.3, 0])
        for _ in 0..<120 { thing.update(dt: 1.0 / 60, time: 0, eye: [0, 1, 5]) }
        XCTAssertLessThan(simd_distance(thing.holder.position, [2, 0.3, 0]), 0.001)
        thing.follow([2, 0.3, 1])
        XCTAssertEqual(thing.holder.position.z, 1)
    }
}
