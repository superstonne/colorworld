import XCTest
@testable import ColorWorld

/// 孩子 iPad 上已经有的存档（89efe31 那一版写的）以后每一版都要读得出来。
/// 这里的 JSON 是照那一版的格式原样写死的：新加的存档字段必须是可选的，不能为了让测试过去改这些 JSON。
@MainActor
final class SavedFilesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func put(_ json: String, _ path: String) throws -> URL {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: file)
        return file
    }

    func testWordsSurviveTheUpdate() throws {
        let file = try put(#"""
        {"rabbit":{"level":4,"heard":9,"contexts":["tap","paint","wake"],"firstDay":20810,"lastDay":20813,"independentDays":[20812],"misses":0,"successes":2,"nextDue":20816,
          "trials":[{"day":20812,"hinted":false,"correct":true,"inChallenge":false},{"day":20813,"hinted":true,"correct":false,"picked":"duck","inChallenge":true}],"introduced":3},
         "duck":{"level":1,"heard":2,"contexts":["tap"],"independentDays":[],"misses":0,"successes":0,"trials":[]}}
        """#, "language.json")
        let book = LanguageBook(file: file)
        XCTAssertEqual(book.words.count, 2)
        XCTAssertEqual(book.level("rabbit"), .m4)
        XCTAssertEqual(book.words["rabbit"]?.trials.count, 2)
        XCTAssertEqual(book.words["rabbit"]?.introduced, 3)
    }

    func testUnlockedWorldsSurviveTheUpdate() throws {
        let file = try put(#"{"unlocked":["forest","rainbow"],"guarded":["forest"],"attempts":{"forest":2},"current":"rainbow","sawIntro":true}"#, "progress.json")
        let store = ProgressStore(file: file, first: "forest")
        XCTAssertEqual(store.progress.unlocked, ["forest", "rainbow"])
        XCTAssertEqual(store.progress.guarded, ["forest"])
        XCTAssertEqual(store.progress.current, "rainbow")
        XCTAssertTrue(store.progress.sawIntro)
    }

    func testTalkingSurvivesTheUpdate() throws {
        let file = try put(#"{"turns":{"jump":3},"spoken":{"jump":2},"lessons":{"red":1},"visits":4}"#, "talk.json")
        XCTAssertEqual(TalkStore(file: file).record, TalkRecord(turns: ["jump": 3], spoken: ["jump": 2], lessons: ["red": 1], visits: 4))
    }

    func testDrawingsWishesAndGiftsSurviveTheUpdate() throws {
        _ = try put(#"""
        {"fills":{"1":"#34c759","2":"#8e5a3c"},"painted":["1","2"],"hasBrush":false,"isAwake":true,"mainColor":"#34c759","updated":788000000,"look":5,
         "log":[{"tool":"fill","color":"#34c759","size":26,"stay":true,"path":[400,400,2600]}]}
        """#, "forest/tree1/art.json")
        _ = try put(#"{"id":"w1","world":"forest","who":"rabbit","kind":"food","word":"carrot","made":788000000,"granted":788000100}"#, "_wishes/forest/w1/wish.json")
        _ = try put(#"{"id":"g1","kind":"egg","shape":"egg","inside":"chick","world":"forest","made":788000000,"opened":788000100,"at":[0.5,-0.2],"seen":1}"#, "_days/gifts/g1/gift.json")
        let store = ArtStore(root: folder)
        let art = try XCTUnwrap(store.art(world: "forest", element: "tree1"))
        XCTAssertTrue(art.isAwake, "活过来的还是活的")
        XCTAssertEqual(art.fills, ["1": "#34c759", "2": "#8e5a3c"], "她选的颜色一样不变")
        XCTAssertEqual(art.log.count, 1)
        XCTAssertEqual(DayStore(works: store).gifts.map(\.id), ["g1"])
        XCTAssertEqual(WishStore(works: store).all(in: "forest").map(\.id), ["w1"])
        XCTAssertNoThrow(try JSONDecoder().decode(KidLook.self, from: Data(##"{"hair":"bun","outfit":"star","fills":{"3":"#ff8fa3"},"isReady":true}"##.utf8)))
    }

    /// 重涂后没点「画好了」就退出：新颜色和贴图都在，活着的还活着。
    func testAnUnfinishedRepaintStaysAwake() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }), element = try XCTUnwrap(pack.element("tree1"))
        let sheet = try XCTUnwrap(pack.sheet(for: element)), store = ArtStore(root: folder)
        let engine = store.open(world: "forest", element: "tree1", sheet: sheet)
        store.save(world: "forest", element: "tree1", engine: engine, awake: true)
        store.save(world: "forest", element: "tree1", engine: engine, awake: nil, texture: engine.textureImage())
        store.flush()
        let again = ArtStore(root: folder)
        XCTAssertEqual(again.art(world: "forest", element: "tree1")?.isAwake, true)
        XCTAssertNotNil(again.texture(world: "forest", element: "tree1"))
    }
}
