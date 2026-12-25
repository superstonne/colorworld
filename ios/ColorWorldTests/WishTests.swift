import RealityKit
import XCTest
@testable import ColorWorld

/// 小动物许愿：许什么、说什么，和「旧画不会被盖掉」。不加载模型，不用 GPU。
@MainActor
final class WishTests: XCTestCase {
    private var store: ArtStore!

    override func setUp() async throws {
        store = ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("wish-\(UUID().uuidString)"))
    }

    private func next(_ past: [Wish], walkers: [String] = ["cat", "dog", "rabbit"], color: String? = nil) -> Wish? {
        Wish.next(in: "forest", words: ["orange", "apple"], walkers: walkers, past: past, colorOf: { _ in color })
    }

    private func scribble(_ engine: PaperEngine, y: CGFloat = 300) {
        engine.tool = .pen
        engine.begin(at: CGPoint(x: 300, y: y))
        engine.move(to: CGPoint(x: 500, y: y))
        engine.end()
    }

    // MARK: 许什么

    func testFirstWishIsAFoodSheAlreadyMetHere() throws {
        let first = try XCTUnwrap(next([]))
        XCTAssertEqual(first.kind, .food)
        XCTAssertTrue(["apple", "orange"].contains(first.word ?? ""))
        XCTAssertNil(next([], walkers: []), "还没有涂好的动物就不许愿")
    }

    func testWishesTakeTurns() throws {
        var past: [Wish] = []
        for k in 0..<12 {
            var wish = try XCTUnwrap(next(past))
            wish.made = Date(timeIntervalSince1970: Double(k))
            if let last = past.last { XCTAssertNotEqual(wish.who, last.who, "同一只不连着许愿") }
            past.append(wish)
        }
        XCTAssertEqual(Set(past.map(\.kind)), [.food, .color, .surprise])
        XCTAssertEqual(Set(past.map(\.who)).count, 3)
        XCTAssertGreaterThan(Set(past.filter { $0.kind == .food }.map(\.word)).count, 4)
    }

    func testNobodyAsksForTheColorItAlreadyIs() throws {
        let food = try XCTUnwrap(next([]))
        for color in Wish.colors {
            let wish = try XCTUnwrap(next([food], color: color))
            XCTAssertEqual(wish.kind, .color)
            XCTAssertNotEqual(wish.word, color)
            XCTAssertNotNil(wish.tint)
        }
    }

    // MARK: 说什么

    func testWholeSentenceOnlyWhenTheWordIsKnown() {
        let apple = Wish(world: "forest", who: "rabbit", kind: .food, word: "apple")
        XCTAssertEqual(apple.asking(knows: false).en, "Apple!")
        XCTAssertEqual(apple.asking(knows: true).en, "I want an apple!")
        let blue = Wish(world: "forest", who: "cat", kind: .color, word: "blue")
        XCTAssertEqual(blue.key, Ladder.color("blue"), "颜色和东西分开记")
        XCTAssertEqual(apple.asking(knows: true, newFrame: true).key, "wish:want", "第一次听整句，中文按句式补，不按 apple")
        XCTAssertEqual(apple.asking(knows: true).key, "apple")
        XCTAssertEqual(blue.asking(knows: true).zh, "把我涂成蓝色吧！")
        XCTAssertEqual(blue.asking(knows: true).told(by: "小猫"), "小猫想变成蓝色！", "主播转述时说它的名字")
        XCTAssertEqual(apple.thanks.told(by: "兔子"), "兔子说真好吃！谢谢你！")
    }

    // MARK: 存

    func testEveryPictureHasItsOwnPlace() throws {
        let wishes = WishStore(works: store), sheet = try XCTUnwrap(Food.sheet(nil))
        for _ in 0..<3 {
            let wish = Wish(world: "forest", who: "rabbit", kind: .surprise, word: nil)
            wishes.add(wish)
            let engine = wishes.open(wish, sheet: sheet)
            XCTAssertTrue(engine.isBlank, "新的愿望是一张新纸")
            scribble(engine)
            wishes.save(wish, engine: engine, done: true)
            wishes.grant(wish)
            _ = wishes.picture(of: wish)      // 等后台写完
        }
        // 关掉再打开
        let again = WishStore(works: store)
        XCTAssertEqual(again.gallery(in: "forest").count, 3)
        for wish in again.gallery(in: "forest") { XCTAssertNotNil(again.picture(of: wish)) }
        XCTAssertNil(again.pending(in: "forest"))
    }

    func testUnfinishedWishWaitsForHer() throws {
        let sheet = try XCTUnwrap(Food.sheet(Food.find("apple"))), wish = Wish(world: "forest", who: "rabbit", kind: .food, word: "apple")
        let wishes = WishStore(works: store)
        wishes.add(wish)
        let engine = wishes.open(wish, sheet: sheet)
        engine.color = "#ff3b30"
        XCTAssertTrue(engine.fill(at: CGPoint(x: 400, y: 400)))
        wishes.save(wish, engine: engine)
        _ = wishes.picture(of: wish)      // 等后台写完
        let again = WishStore(works: store)
        XCTAssertEqual(again.pending(in: "forest")?.id, wish.id)
        XCTAssertEqual(again.open(wish, sheet: sheet).fills, engine.fills, "没画完的接着画")
    }

    func testOldLookIsKeptBeforeRepainting() throws {
        let sheet = try XCTUnwrap(Food.sheet(nil)), wishes = WishStore(works: store)
        let engine = store.open(world: "forest", element: "rabbit", sheet: sheet)
        scribble(engine)
        store.save(world: "forest", element: "rabbit", engine: engine, awake: true, texture: engine.textureImage(scale: 1))
        let wish = Wish(world: "forest", who: "rabbit", kind: .color, word: "blue")
        wishes.keep(for: wish)
        scribble(engine, y: 100)
        store.save(world: "forest", element: "rabbit", engine: engine, awake: true, texture: engine.textureImage(scale: 1))
        wishes.keep(for: wish)
        XCTAssertEqual(wishes.gallery(in: "forest").count, 1, "一个愿只收一次旧样子")
        store.flush()
        let old = try XCTUnwrap(WishStore(works: store).gallery(in: "forest").first)
        XCTAssertEqual(old.kind, .keepsake)
        XCTAssertNotNil(wishes.picture(of: old))
        XCTAssertEqual(ArtStore(root: store.root.appendingPathComponent("_wishes")).art(world: "forest", element: old.id)?.log.count, 1, "收起来的是重新涂之前的样子")
        XCTAssertEqual(store.art(world: "forest", element: "rabbit")?.log.count, 2)
    }

    /// 乌云送东西时：镜头不被挤近（乌云的脸在画面里），东西落在小动物旁边，不挡着它。
    func testDeliveryIsInFullView() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        for pack in WorldPack.bundled() {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let world = World3D(pack: pack, store: ArtStore(root: root))
            try await world.load()
            for _ in 0..<200 where !world.isMeasured { try await Task.sleep(nanoseconds: 100_000_000) }
            XCTAssertTrue(world.isMeasured, "\(pack.id) 没量好镜头能去哪")
            for (id, actor) in world.actors.sorted(by: { $0.key < $1.key }) where actor.medium == .land && !actor.staysOnSpots {      // 青蛙只在荷叶上跳，不许愿
                let (spot, yaw) = world.watchDelivery(to: actor, spots: actor.landings(right: world.right))
                let far = world.destination.distance, gap = World3D.gapAcross(spot, actor.center, yaw: yaw)
                print("送吃的 \(pack.id) \(id)：镜头 \(far) 米，左右错开 \(gap) 米，身体宽 \(actor.wide) 米")
                XCTAssertGreaterThan(far, World3D.deliveryDistance * WishScene.scale(for: actor) - 0.2, "\(pack.id) \(id)：镜头被挤近了")
                XCTAssertGreaterThan(gap, actor.wide / 2 + 0.2, "\(pack.id) \(id)：东西挡在它前面")
                // 跑过去吃时镜头跟着凑近，个子越小凑得越近
                world.watchEating(actor, at: spot)
                XCTAssertLessThan(world.destination.distance, max(far, 1.6 + actor.size * 2.2) + 0.1, "\(pack.id) \(id)：吃的时候镜头反而远了")
            }
        }
    }

    /// 花草挡没挡住：视线穿过外框才算。
    func testSmallThingsInTheWay() {
        let flower = BoundingBox(min: [-0.2, 0, -0.2], max: [0.2, 0.5, 0.2]), eye = SIMD3<Float>(0, 1, 3)
        XCTAssertTrue(World3D.crosses(eye, [0, 0.2, -0.6], flower))
        XCTAssertFalse(World3D.crosses(eye, [0, 0.2, 0.6], flower), "它在花的前面")
        XCTAssertFalse(World3D.crosses(eye, [1, 0.2, -0.6], flower), "它在花的旁边")
        XCTAssertFalse(World3D.crosses(eye, [0, 1, -3], flower), "从花的上面看过去")
    }

    func testClearingEverythingClearsWishes() {
        let wishes = WishStore(works: store)
        wishes.add(Wish(world: "forest", who: "rabbit", kind: .surprise, word: nil))
        wishes.forget()
        store.clearAll()
        XCTAssertTrue(wishes.all(in: "forest").isEmpty)
    }
}
