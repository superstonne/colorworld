import RealityKit
import XCTest
@testable import ColorWorld

/// 给小动物穿衣服和服装店：换的时候脱哪件、怎么说、存不存得住，客人什么时候来买、找什么。
@MainActor
final class WearTests: XCTestCase {
    private var book: LanguageBook!
    private var day = 100
    private let guests = ["mother": "walk", "father": "walk", "doctor": "walk", "teacher": "walk"]

    override func setUp() async throws {
        book = LanguageBook(file: nil)
        day = 100
        book.today = { [unowned self] in self.day }
    }

    private func town(_ change: [String: [String: Any]] = [:]) throws -> WorldPack {
        let real = try XCTUnwrap(WorldPack.bundled().first { $0.id == "seaside" })
        guard !change.isEmpty else { return real }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: real.folder.appendingPathComponent("world.json"))) as? [String: Any])
        let elements = try XCTUnwrap(json["elements"] as? [[String: Any]])
        json["elements"] = elements.map { e in e.merging(change[e["id"] as? String ?? ""] ?? [:]) { $1 } }
        return try JSONDecoder().decode(WorldPack.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func learn(_ words: [String]) {
        for w in words { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        day += 1
        for w in words { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
    }

    /// 一路出题，只留店里的。
    private func shopping(_ world: WorldPack, painted: [String: Ladder.Painted] = [:], awake: Set<String> = [], count: Int = 80) -> [Quest.Question] {
        let here = Ladder.Here(actors: guests, foods: [], awake: awake)
        return (0..<count).compactMap { Ladder.next(in: world, book: book, painted: painted, here: here, variant: $0) }.filter {
            switch $0.play {
            case .buy, .seek: return true
            default: return false
            }
        }
    }

    // MARK: 穿

    func testADressTakesTheTopAndSkirtOff() {
        var outfit = Wear.Outfit()
        outfit.put(.init(id: "tshirt"), on: .top)
        outfit.put(.init(id: "skirt"), on: .bottom)
        outfit.put(.init(id: "cap"), on: .head)
        XCTAssertEqual(outfit.pieces.count, 3, "上衣、裙子、帽子一起穿")
        outfit.put(.init(id: "dress"), on: .whole)
        XCTAssertEqual(Set(outfit.pieces.values.map(\.id)), ["dress", "cap"])
        outfit.put(.init(id: "pants"), on: .bottom)
        XCTAssertEqual(Set(outfit.pieces.values.map(\.id)), ["pants", "cap"], "换上裤子，连衣裙脱下来")
        outfit.put(.init(id: "shorts", print: "a"), on: .bottom)
        XCTAssertFalse(outfit.isWearing("pants"))
        outfit.takeOff("shorts")
        XCTAssertEqual(outfit.pieces.values.map(\.id), ["cap"])
    }

    func testEverySlotCanBeWornAlone() {
        for slot in Wear.Slot.allCases {
            XCTAssertFalse(slot.clears.contains(slot))
            for other in slot.clears { XCTAssertTrue(other.clears.contains(slot), "\(slot) 和 \(other) 要互相让") }
        }
    }

    // MARK: 说

    func testSentences() throws {
        let world = try town(["hat": ["word": "t-shirt", "zh": "短袖"], "cup": ["word": "pants", "zh": "裤子", "wear": "bottom"]])
        let shirt = try XCTUnwrap(world.element("hat")), pants = try XCTUnwrap(world.element("cup")), shoes = try XCTUnwrap(world.element("shoes"))
        XCTAssertEqual(Wear.wearing(shirt, color: "#ff3b30").en, "I'm wearing a red t-shirt!")
        XCTAssertEqual(Wear.wearing(shirt, color: nil).en, "I'm wearing a t-shirt!")
        XCTAssertEqual(Wear.wearing(pants, color: "#0a84ff").en, "I'm wearing blue pants!")
        XCTAssertEqual(Wear.wearing(shoes, color: "#ff3b30").en, "I'm wearing red shoes!")
        XCTAssertEqual(Wear.wearing(shoes, color: "#ff3b30").told(by: "兔子"), "兔子穿着红色的鞋子！")
        XCTAssertEqual(Wear.order(shirt, color: "orange").en, "An orange t-shirt, please!")
        XCTAssertEqual(Wear.order(pants, color: "blue").en, "Blue pants, please!")
        XCTAssertEqual(Wear.order(shoes, color: "blue").en, "Two blue shoes, please!")
        XCTAssertEqual(Wear.order(shoes, color: "blue").zh, "我想要两只蓝色的鞋子！")
    }

    /// pants、shorts 一件也当成好几个说。
    func testPantsAreAlwaysMany() {
        XCTAssertEqual(Voice.article("red pants"), "red pants")
        XCTAssertEqual(Count.plural("shorts"), "shorts")
        XCTAssertEqual(Count.thats("blue shorts"), "Those are blue shorts!")
        XCTAssertEqual(Count.thats("t-shirt"), "That's a t-shirt!")
        XCTAssertEqual(Quest.prompt(for: "pants", variant: 1, from: ["Find the {}.", "Where is the {}?"]), "Where are the pants?")
        XCTAssertEqual(Quest.prompt(for: "cap", variant: 1, from: ["Find the {}.", "Where is the {}?"]), "Where is the cap?")
    }

    // MARK: 店里

    func testShopWaitsUntilTheNamesAreFamiliar() throws {
        let world = try town()
        XCTAssertTrue(shopping(world, awake: ["hat", "shoes"]).isEmpty, "名字没听熟，不来买")
        learn(["hat"])
        XCTAssertFalse(shopping(world).contains { $0.isBuying }, "只认得一种，不用听就知道买哪件")
        learn(["shoe"])
        XCTAssertTrue(shopping(world).contains { $0.isBuying })
    }

    func testCustomersAskForWhatShePainted() throws {
        learn(["hat", "shoe"])
        let world = try town(), painted = ["hat": Ladder.Painted(main: "red", used: ["red"]), "shoes": Ladder.Painted(main: "blue", used: ["blue"])]
        let asked = shopping(world, painted: painted).filter(\.isBuying)
        XCTAssertEqual(Set(asked.map(\.prompt)), ["A red hat, please!", "Two blue shoes, please!"])
        for q in asked {
            guard case .buy(let who) = q.play else { return XCTFail("要有客人") }
            XCTAssertTrue(world.shop?.guests.contains(who) == true)
            XCTAssertEqual(q.targets, q.word == "hat" ? ["hat"] : ["shoes"])
        }
        // 点错了只说点的是什么
        let hat = try XCTUnwrap(asked.first { $0.word == "hat" }), shoes = try XCTUnwrap(world.element("shoes"))
        let quest = Quest(kind: .task, world: world.id, questions: [hat], book: book)
        guard case .other(let word) = quest.answer(element: "shoes", word: Ladder.tapped(shoes, for: hat, painted: painted["shoes"])) else { return XCTFail("点的不是帽子") }
        XCTAssertEqual(word.map(Count.thats), "Those are two shoes!")
        guard case .correct = quest.answer(element: "hat", word: "hat") else { return XCTFail("点对了") }
    }

    /// 只有涂好了的才被风吹跑。
    func testOnlyPaintedThingsBlowAway() throws {
        learn(["hat", "shoe"])
        let world = try town()
        func seeks(_ awake: Set<String>) -> [Quest.Question] { shopping(world, awake: awake).filter { !$0.isBuying } }
        XCTAssertTrue(seeks([]).isEmpty)
        let asked = seeks(["hat"])
        XCTAssertFalse(asked.isEmpty)
        for q in asked {
            XCTAssertEqual(q.prompt, "Where is my hat?")
            XCTAssertEqual(q.targets, ["hat"])
            XCTAssertTrue(["It's under the umbrella!", "It's under the tree!"].contains(q.cheer ?? ""), q.cheer ?? "")
        }
        XCTAssertEqual(Set(seeks(["shoes"]).map(\.prompt)), ["Where are my shoes?"])
    }

    func testWorldsWithoutAShopAreNotTouched() throws {
        for pack in WorldPack.bundled() where pack.id != "seaside" {
            XCTAssertNil(pack.shop)
            XCTAssertTrue(pack.garments.isEmpty)
        }
    }

    /// 客人从自己家走得到柜台，也走得到试穿的地方。
    func testGuestsCanWalkToTheShop() throws {
        let world = try town(), shop = try XCTUnwrap(world.shop), land = try XCTUnwrap(world.nav).land
        for id in shop.guests {
            let home = try XCTUnwrap(world.element(id)?.home)
            for spot in [shop.counter, shop.fit] {
                XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [spot[0], spot[1]], radius: 0.25), "\(id) 走不到 \(spot)")
            }
        }
    }

    /// 衣架上的每一件都有动物能穿；那只动物长着毛的，压在衣服底下的毛要能收起来，不然会从衣服里戳出来（docs/WEAR.md）。
    @MainActor
    func testEveryGarmentFitsSomeone() async throws {
        let world = try town(), animals = world.elements.filter { $0.kind == .actor }
        XCTAssertGreaterThanOrEqual(world.garments.count, 9)
        for thing in world.garments where thing.id != "hat" {
            let who = animals.filter { world.wearFile(thing.id, by: $0.id) != nil }
            XCTAssertFalse(who.isEmpty, "\(thing.id) 没有谁能穿")
            for one in who {
                guard let file = world.furry(one), let slot = thing.wear, let bit = Wear.Slot.allCases.firstIndex(of: slot) else { continue }
                let marks = try await hides(file)
                XCTAssertTrue(marks.contains { $0 >> bit & 1 == 1 }, "\(one.id) 穿 \(thing.id) 时没有毛收起来：衣服改过以后要重跑 fur.py")
                XCTAssertTrue(marks.contains(0), "\(one.id) 的毛全收起来了")
            }
            XCTAssertFalse(thing.lost?.isEmpty ?? true, "\(thing.id) 会被风吹到哪")
        }
    }

    /// 每个角的毛记着穿哪几类时要收起来（fur.py 写在贴图坐标里）。
    @MainActor
    private func hides(_ file: URL) async throws -> Set<Int> {
        func meshes(_ e: Entity) -> [ModelComponent] { (e.components[ModelComponent.self].map { [$0] } ?? []) + e.children.flatMap(meshes) }
        let model = try await Entity(contentsOf: file)
        Toon.apply(to: model, hasFur: true)
        var out: Set<Int> = []
        for one in meshes(model) {
            let isFur = one.materials.map { ($0 as? CustomMaterial).flatMap(Toon.coat(of:)) == .fur }
            for part in one.mesh.contents.models.flatMap({ Array($0.parts) }) where isFur.indices.contains(part.materialIndex) && isFur[part.materialIndex] {
                for spot in part.textureCoordinates?.elements ?? [] where spot.y < 32 { out.insert(Int(floor(spot.x)) / 16) }
            }
        }
        return out
    }

    /// 穿着哪几类记在材质的镂空门槛里：总在 0 和 1 中间，每一种穿法都不一样。
    @MainActor
    func testWornBitsFitInTheCutout() {
        let all = Wear.Slot.allCases
        var seen: Set<Float> = []
        for bits in 0..<(1 << all.count) {
            let level = Toon.Coat.threshold(worn: Set(all.enumerated().filter { bits >> $0.offset & 1 == 1 }.map(\.element)))
            XCTAssertEqual(((level - 0.25) * 256).rounded(), Float(bits))
            XCTAssertTrue((0.2...0.8).contains(level))
            seen.insert(level)
        }
        XCTAssertEqual(seen.count, 1 << all.count)
        XCTAssertEqual(all, [.top, .bottom, .whole, .head, .socks, .shoes], "先后变了，fur.py 的 SLOTS 也要改，再重跑")
    }

    // MARK: 存

    func testEveryVersionIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let works = ArtStore(root: root), closet = WearStore(works: works)
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 6)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 6)) }.cgImage)
        let first = closet.add(image, color: "#ff3b30", of: "hat", in: "seaside"), second = closet.add(image, color: nil, of: "hat", in: "seaside")
        var outfit = Wear.Outfit()
        outfit.put(.init(id: "hat", print: first.id), on: .head)
        closet.wear(outfit, by: "rabbit", in: "seaside")
        closet.flush()

        let again = WearStore(works: works)
        XCTAssertEqual(again.prints(of: "hat", in: "seaside").map(\.id), [second.id, first.id], "新的在前，旧的也在")
        XCTAssertEqual(again.outfit(of: "rabbit", in: "seaside"), outfit)
        XCTAssertNotNil(again.picture(first.id, of: "hat", in: "seaside"))
        again.forget()
        XCTAssertTrue(WearStore(works: works).prints(of: "hat", in: "seaside").isEmpty, "家长清空时一起清掉")
    }

    /// 旧存档、以后加了字段的存档都读得出来。
    func testOldClosetStillOpens() throws {
        XCTAssertEqual(try JSONDecoder().decode(WearStore.Closet.self, from: Data("{}".utf8)), WearStore.Closet())
        let later = #"{"outfits":{"rabbit":{"pieces":{"head":{"id":"hat","new":1}}}},"more":true}"#
        XCTAssertEqual(try JSONDecoder().decode(WearStore.Closet.self, from: Data(later.utf8)).outfits?["rabbit"]?.piece(.head)?.id, "hat")
    }
}
