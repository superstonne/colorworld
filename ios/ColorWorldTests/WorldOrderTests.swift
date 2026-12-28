import XCTest
@testable import ColorWorld

/// 九个世界的先后换过以后：旧存档里开过的、画过的、学过的都还在；门和家长填的单元打开的是对的那个。单元数字是编的。
@MainActor
final class WorldOrderTests: XCTestCase {
    private let order = ["castle", "toyroom", "rainbow", "park", "ocean", "farm", "forest", "seaside", "stars"]
    private var folder = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func saved(_ json: String) throws -> ProgressStore {
        let file = folder.appendingPathComponent("progress.json")
        try Data(json.utf8).write(to: file)
        return ProgressStore(file: file, first: order.first)
    }

    func testTheWorldsAreInOrder() {
        XCTAssertEqual(WorldPack.bundled().map(\.id), order)
        XCTAssertEqual(UniverseMap.bundled.map(\.art), order.map { "island-" + $0 })
    }

    /// 换先后以前的存档：什么都不少，只多开了现在的第一个；再读一次也一样。
    func testAnOldSaveLosesNothing() throws {
        let store = try saved(#"{"unlocked":["forest","rainbow","farm"],"guarded":["forest"],"attempts":{"forest":2,"rainbow":1},"current":"farm","sawIntro":true}"#)
        XCTAssertEqual(Set(store.progress.unlocked), ["castle", "forest", "rainbow", "farm"])
        XCTAssertEqual(store.progress.guarded, ["forest"])
        XCTAssertEqual(store.progress.attempts, ["forest": 2, "rainbow": 1])
        XCTAssertEqual(store.progress.current, "farm")
        XCTAssertTrue(store.progress.sawIntro)
        let again = ProgressStore(file: folder.appendingPathComponent("progress.json"), first: order.first)
        XCTAssertEqual(again.progress, store.progress)
    }

    /// 一份完整的旧存档交给 App：画、词、进度都在，回到她上次待的世界。
    func testAnOldSaveOpensInTheApp() throws {
        let file = folder.appendingPathComponent("progress.json"), words = folder.appendingPathComponent("language.json"), art = folder.appendingPathComponent("forest/tree1")
        try Data(#"{"unlocked":["forest","rainbow"],"guarded":["forest"],"attempts":{"forest":1},"current":"forest","sawIntro":true}"#.utf8).write(to: file)
        try Data(#"{"rabbit":{"level":4,"heard":9,"contexts":["tap","paint"],"independentDays":[20812],"misses":0,"successes":2,"trials":[]}}"#.utf8).write(to: words)
        try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
        let drawing = Data(##"{"fills":{"1":"#34c759"},"painted":["1"],"hasBrush":false,"isAwake":true,"mainColor":"#34c759","updated":788000000,"look":5,"log":[{"tool":"fill","color":"#34c759","size":26,"stay":true,"path":[400,400,2600]}]}"##.utf8)
        try drawing.write(to: art.appendingPathComponent("art.json"))
        let model = AppModel(store: ArtStore(root: folder), book: LanguageBook(file: words), packs: WorldPack.bundled(), progressFile: file)
        for id in ["castle", "forest", "rainbow"] { XCTAssertTrue(model.progress.isUnlocked(id), id) }
        XCTAssertEqual(model.progress.progress.current, "forest")
        XCTAssertTrue(model.hasArt(in: "forest"))
        XCTAssertEqual(model.store.art(world: "forest", element: "tree1")?.isAwake, true)
        XCTAssertEqual(model.book.level("rabbit"), .m4)
        XCTAssertEqual(try Data(contentsOf: art.appendingPathComponent("art.json")), drawing, "只是打开 App，画的文件不动")
    }

    /// 从头玩：一扇门开一个，正好按先后走完。
    func testPlayingOpensThemOneByOne() {
        var p = Progress()
        p.unlocked = ["castle"]
        for k in 1..<order.count {
            let next = WorldOrder.next(after: order[k - 1], in: order, progress: p)
            XCTAssertEqual(next, order[k])
            p.unlocked.append(order[k])
            p.doors = (p.doors ?? []) + [order[k - 1]]
        }
        XCTAssertNil(WorldOrder.next(after: "stars", in: order, progress: p), "后面没有了")
        XCTAssertEqual(WorldOrder.next(after: "castle", in: order, progress: p), "toyroom", "都开了以后，去下一个")
    }

    func testTheSameDoorOpensOnlyOne() {
        var p = Progress()
        p.unlocked = ["castle", "toyroom", "farm"]
        p.doors = ["castle", "farm"]
        XCTAssertEqual(WorldOrder.next(after: "castle", in: order, progress: p), "toyroom", "再走一次，去开着的下一个")
        XCTAssertNil(WorldOrder.next(after: "farm", in: order, progress: p), "森林还没开，不能这样溜进去")
        XCTAssertEqual(WorldOrder.next(after: "toyroom", in: order, progress: p), "rainbow")
    }

    /// 旧存档里八个都走完了：新来的玩具房照样打得开。
    func testNobodyGetsStuck() {
        var p = Progress()
        p.unlocked = order.filter { $0 != "toyroom" }
        p.guarded = p.unlocked
        XCTAssertEqual(WorldOrder.next(after: "stars", in: order, progress: p), "toyroom")
    }

    func testTheUnitOpensEverythingUpToIt() {
        let starts = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0 * 10 + 30) })
        XCTAssertEqual(WorldOrder.learned(nil, starts: starts, in: order), [])
        XCTAssertEqual(WorldOrder.learned(29, starts: starts, in: order), [])
        XCTAssertEqual(WorldOrder.learned(30, starts: starts, in: order), ["castle"])
        XCTAssertEqual(WorldOrder.learned(59, starts: starts, in: order), ["castle", "toyroom", "rainbow"])
        XCTAssertEqual(WorldOrder.learned(200, starts: starts, in: order), order)
        XCTAssertEqual(WorldOrder.learned(200, starts: [:], in: order), [], "没有对照表就不多开")
    }

    /// 填大了再改小：开过的不收回。
    func testALowerUnitClosesNothing() {
        let model = AppModel(store: ArtStore(root: folder), book: LanguageBook(file: nil), packs: WorldPack.bundled(), progressFile: nil)
        let starts = ["castle": 30, "toyroom": 40, "rainbow": 50, "park": 60]
        model.openLearned(unit: 55, starts: starts)
        XCTAssertTrue(["castle", "toyroom", "rainbow"].allSatisfy { model.progress.isUnlocked($0) })
        XCTAssertFalse(model.progress.isUnlocked("park"))
        model.openLearned(unit: 30, starts: starts)
        model.openLearned(unit: nil, starts: starts)
        XCTAssertTrue(["castle", "toyroom", "rainbow"].allSatisfy { model.progress.isUnlocked($0) })
    }
}
