import Metal
import RealityKit
import XCTest
@testable import ColorWorld

/// 涂色、存档、贴图。用 Fixtures/rabbit 这张固定的兔子涂色纸，不依赖世界内容包。
@MainActor
final class PaintTests: XCTestCase {
    private var store: ArtStore!

    override func setUp() async throws {
        store = ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"))
    }

    private func sheet() throws -> Sheet {
        let folder = try XCTUnwrap(Bundle(for: PaintTests.self).url(forResource: "rabbit", withExtension: nil, subdirectory: "Fixtures"))
        return try XCTUnwrap(Sheet.load(id: "rabbit", folder: folder), "测试用的兔子涂色纸读不出来")
    }

    func testSheetKnowsWhatBelongsToTheElement() throws {
        let s = try sheet()
        XCTAssertFalse(s.inside.isEmpty)
        XCTAssertNil(s.region(at: CGPoint(x: 5, y: 5)), "纸角是元素外面")
        XCTAssertGreaterThan(s.frame.width, 100)
    }

    func testFillOnlyInsideTheElement() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        XCTAssertFalse(engine.fill(at: CGPoint(x: 5, y: 5)), "纸角是元素外面，不能填")
        let region = try XCTUnwrap(engine.sheet.inside.first)
        XCTAssertTrue(engine.fill(at: try XCTUnwrap(engine.sheet.point(in: region))))
        XCTAssertEqual(engine.fills[String(region)], engine.color)
        XCTAssertTrue(engine.undo())
        XCTAssertTrue(engine.fills.isEmpty)
    }

    func testBrushNeverLeavesTheElement() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        engine.tool = .pen
        engine.size = 46
        engine.stayInside = false
        engine.begin(at: CGPoint(x: 10, y: 300))
        engine.move(to: CGPoint(x: 790, y: 300))
        engine.end()
        let pixels = try XCTUnwrap(RGBA(try XCTUnwrap(engine.brushImage())))
        XCTAssertEqual(pixels.alpha(x: 20, y: 600), 0, "元素外面不能有笔迹")
        XCTAssertGreaterThan(pixels.alpha(x: Int(engine.sheet.frame.midX * 2), y: 600), 0, "画进元素的部分要留下")
    }

    func testStayInsideKeepsAStrokeInOneRegion() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        let regions = engine.sheet.inside.sorted()
        let a = try XCTUnwrap(engine.sheet.point(in: regions[0]))
        engine.tool = .pen
        engine.size = 46
        engine.begin(at: a)
        engine.move(to: CGPoint(x: a.x + 300, y: a.y))
        engine.end()
        let pixels = try XCTUnwrap(RGBA(try XCTUnwrap(engine.brushImage())))
        let labels = engine.sheet.art.labels
        for y in stride(from: 0, to: 1200, by: 3) {
            for x in stride(from: 0, to: 1600, by: 3) where pixels.alpha(x: x, y: y) > 0 {
                XCTAssertEqual(Int(labels[y * 1600 + x]), regions[0], "不出线时笔迹跑到了别的块")
                return
            }
        }
    }

    func testMainColorIsWhatSheUsedMost() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        engine.color = "#ff8fa3"
        for r in engine.sheet.inside { engine.fill(at: try XCTUnwrap(engine.sheet.point(in: r))) }
        XCTAssertEqual(engine.mainColor(), "#ff8fa3")
        XCTAssertEqual(Voice.describe(word: "rabbit", color: "#ff8fa3"), "A pink rabbit!")
        XCTAssertEqual(Voice.describe(word: "apple", color: "#ff9f0a"), "An orange apple!")
        XCTAssertEqual(Voice.describe(word: "rabbit", color: "#ffd9b8"), "Rabbit!", "没教过的颜色只念名字")
    }

    // MARK: 线稿

    /// 打包时改细的线：色块交界处处都有线盖着（不露白缝），线不粗，动物的眼睛里有高光（不是黑窟窿）。
    func testPackedLinesAreThinAndEyesHaveHighlights() throws {
        for pack in WorldPack.bundled() {
            for element in pack.elements {
                let sheet = try XCTUnwrap(pack.sheet(for: element)), labels = sheet.art.labels
                let line = try XCTUnwrap(RGBA(sheet.art.lines))
                var bare = 0, border = 0, dark = 0, light = 0
                for y in 1..<1200 {
                    for x in 1..<1600 {
                        let i = y * 1600 + x, a = line.data[i * 4 + 3]
                        if labels[i] != labels[i - 1] || labels[i] != labels[i - 1600] {
                            border += 1
                            if a < 60 { bare += 1 }
                        }
                        if a > 127 { dark += 1 }
                        if a > 200, line.data[i * 4] > 200, line.data[i * 4 + 1] > 200 { light += 1 }
                    }
                }
                XCTAssertLessThan(Double(bare), Double(border) * 0.002, "\(pack.id)/\(element.id) 有交界没被线盖住")
                if element.kind == .actor {
                    XCTAssertGreaterThan(light, 60, "\(pack.id)/\(element.id) 的眼睛没有高光")
                    XCTAssertLessThan(Double(dark) / Double(max(border, 1)), 19, "\(pack.id)/\(element.id) 的线太粗")
                }
            }
        }
    }

    /// 线稿换过以后，以前画的重新合成一次：颜色都在，下次不再重做。
    func testOldPaintingsGetTheNewLines() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        Demo.paint(engine)
        let image = try XCTUnwrap(engine.textureImage())
        store.save(world: "w", element: "rabbit", engine: engine, awake: true, texture: image)
        store.flush()
        let file = store.folder(world: "w", element: "rabbit").appendingPathComponent("art.json")
        var art = try XCTUnwrap(store.art(world: "w", element: "rabbit"))
        XCTAssertEqual(art.look, ElementArt.currentLook)
        art.look = nil
        try JSONEncoder().encode(art).write(to: file)
        var asked = 0
        let same = try sheet()
        let new = try XCTUnwrap(store.freshTexture(world: "w", element: "rabbit") { asked += 1; return same })
        store.flush()
        XCTAssertEqual(RGBA(new)?.data, RGBA(image)?.data)
        XCTAssertEqual(store.art(world: "w", element: "rabbit")?.isAwake, true)
        XCTAssertNotNil(store.freshTexture(world: "w", element: "rabbit") { asked += 1; return same })
        XCTAssertEqual(asked, 1)
    }

    /// 刚存完、还没写到盘上就去读，读到的也是新的：星星不少数，笔迹不丢，后面的自动存画不会把醒了的又变回没醒。
    func testArtIsReadableRightAfterSaving() throws {
        for k in 0..<12 {
            let id = "e\(k)", engine = PaperEngine(artID: id, sheet: try sheet())
            Demo.paint(engine)
            store.save(world: "w", element: id, engine: engine, awake: true, texture: engine.textureImage())
            XCTAssertEqual(store.art(world: "w", element: id)?.isAwake, true)
            store.save(world: "w", element: id, engine: engine)
            XCTAssertEqual(store.art(world: "w", element: id)?.isAwake, true)
            XCTAssertEqual(store.brush(world: "w", element: id) != nil, engine.hasBrush)
            XCTAssertNotNil(store.texture(world: "w", element: id))
        }
        store.clearAll()
        XCTAssertNil(store.art(world: "w", element: "e0"))
    }

    // MARK: M1 验收：贴图就是她画的那张，一笔不少

    /// 贴到模型上的图，和画板上看到的画（白纸 + 填色 + 笔迹 + 线条）逐像素一样。
    func testTextureIsExactlyHerPainting() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        Demo.paint(engine)
        let texture = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        let board = try XCTUnwrap(Paper.makeContext(scale: PaperEngine.scale))
        board.setFillColor(UIColor.white.cgColor)
        board.fill(Paper.bounds(board))
        for image in [engine.fillImage(), engine.brushImage(), engine.lineImage()].compactMap({ $0 }) {
            board.draw(image, in: Paper.bounds(board))
        }
        let expected = try XCTUnwrap(RGBA(try XCTUnwrap(board.makeImage())))
        XCTAssertEqual(texture.width, 1600)
        XCTAssertEqual(texture.data, expected.data)
        // 她画的那一笔红色波浪线确实在贴图里
        var red = 0
        for i in stride(from: 0, to: texture.data.count, by: 4) where texture.data[i] > 240 && texture.data[i + 1] < 90 && texture.data[i + 2] < 80 {
            red += 1
        }
        XCTAssertGreaterThan(red, 500, "笔迹没进贴图")
    }

    // MARK: 天空：每一笔都化成柔和的颜色

    private func sky() throws -> PaperEngine {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let sheet = try XCTUnwrap(pack.element("sky").flatMap { pack.sheet(for: $0) })
        XCTAssertNotNil(sheet.base, "天空要有 base.png")
        return PaperEngine(artID: "sky", sheet: sheet)
    }

    private func color(_ p: RGBA, _ x: Int, _ y: Int) -> [Int] { (0..<4).map { Int(p.data[(y * p.width + x) * 4 + $0]) } }

    /// 乱涂一通：没有硬边、没有黑框、不透明，每一笔的位置都看得出颜色，没碰到的地方不变。
    func testScribbledSkyStaysSoft() throws {
        let engine = try sky()
        let clean = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        let strokes: [(color: String, y: CGFloat)] = [("#ff3b30", 80), ("#34c759", 200), ("#1c1c1e", 320)]
        engine.tool = .pen
        engine.size = 26
        for s in strokes {
            engine.color = s.color
            engine.begin(at: CGPoint(x: 200, y: s.y))
            for i in 1...10 { engine.move(to: CGPoint(x: 200 + CGFloat(i) * 30, y: s.y + (i % 2 == 0 ? 0 : 50))) }
            engine.end()
        }
        let p = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        XCTAssertEqual([p.width, p.height], [1600, 1200])
        for s in strokes {
            let y = Int(s.y + 25) * 2, a = color(p, 700, y), b = color(clean, 700, y)
            XCTAssertGreaterThan(zip(a, b).map { abs($0 - $1) }.max() ?? 0, 30, "\(s.color) 这一笔在天上看不见")
        }
        for (a, b) in zip(color(p, 1500, 1150), color(clean, 1500, 1150)) { XCTAssertEqual(a, b, accuracy: 3, "没画到的地方要保持原样") }
        var jump = 0
        for y in stride(from: 0, to: 1200, by: 7) {
            for x in 4..<1600 {
                let i = (y * 1600 + x) * 4
                XCTAssertEqual(p.data[i + 3], 255)
                for c in 0..<3 { jump = max(jump, abs(Int(p.data[i + c]) - Int(p.data[i + c - 16]))) }
            }
        }
        XCTAssertLessThan(jump, 8, "天上有硬边")
    }

    /// 只点一小点也留下一点颜色；整片填色就是她选的颜色，上深下浅；撤销完回到原来的天空。
    func testSkyKeepsDotsAndFills() throws {
        let engine = try sky()
        let clean = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        engine.tool = .pen
        engine.color = "#ff3b30"
        engine.size = 26
        engine.begin(at: CGPoint(x: 400, y: 200))
        engine.end()
        let dot = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        XCTAssertGreaterThan(color(dot, 800, 400)[0] - color(clean, 800, 400)[0], 3)
        XCTAssertTrue(engine.undo())
        engine.tool = .fill
        engine.color = "#ff8fa3"
        XCTAssertTrue(engine.fill(at: CGPoint(x: 400, y: 300)))
        let pink = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        for x in [2, 800, 1597] {
            let top = color(pink, x, 2), bottom = color(pink, x, 1197)
            XCTAssertGreaterThan(top[0], 245, "天边也要是粉的，不露蓝边")
            XCTAssertLessThan(top[1], 175)
            XCTAssertGreaterThan(bottom[1], top[1])
        }
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(RGBA(try XCTUnwrap(engine.textureImage()))?.data, clean.data)
    }

    /// 40 笔六种颜色叠在一起：天空不能发灰、发脏，也没有硬边。直接平均时有四分之一发灰。
    func testCrowdedSkyIsNotMuddy() throws {
        for how in ["skymany", "skyrainbow"] {
            let engine = try sky()
            Demo.paintSky(engine, how: how)
            let p = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
            var muddy = 0, all = 0, jump = 0
            for y in stride(from: 0, to: p.height, by: 8) {
                for x in stride(from: 8, to: p.width, by: 8) {
                    let c = color(p, x, y), before = color(p, x - 8, y)
                    let top = max(c[0], c[1], c[2]), low = min(c[0], c[1], c[2])
                    all += 1
                    if top - low < 26, top < 217 { muddy += 1 }
                    for k in 0..<3 { jump = max(jump, abs(c[k] - before[k])) }
                }
            }
            XCTAssertLessThan(Double(muddy) / Double(all), 0.1, "\(how) 的天空发灰")
            XCTAssertLessThan(jump, 14, "\(how) 的天空有硬边")
        }
    }

    /// 天空已经涂满绿色，再点一小点红，也要看得出来。
    func testSmallDotShowsOnAPaintedSky() throws {
        let engine = try sky()
        engine.tool = .pen
        engine.size = 40
        engine.color = "#34c759"
        for i in 0..<9 {
            engine.begin(at: CGPoint(x: 100, y: 60 + i * 50))
            engine.move(to: CGPoint(x: 700, y: 60 + i * 50))
            engine.end()
        }
        let green = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        engine.size = 26
        engine.color = "#ff3b30"
        engine.begin(at: CGPoint(x: 400, y: 250))
        engine.end()
        let dotted = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage())))
        let change = zip(color(dotted, 800, 500), color(green, 800, 500)).map { abs($0 - $1) }.max() ?? 0
        XCTAssertGreaterThan(change, 6, "小小的一点被盖没了")
    }

    func testPaintingSurvivesRelaunch() throws {
        let s = try sheet()
        let engine = store.open(world: "forest", element: "rabbit", sheet: s)
        Demo.paint(engine)
        store.save(world: "forest", element: "rabbit", engine: engine, awake: true, texture: engine.textureImage())
        store.flush()

        let again = ArtStore(root: store.root)
        let art = try XCTUnwrap(again.art(world: "forest", element: "rabbit"))
        XCTAssertTrue(art.isAwake)
        XCTAssertEqual(art.fills, engine.fills)
        XCTAssertNotNil(art.mainColor)
        XCTAssertNotNil(again.texture(world: "forest", element: "rabbit"))
        let reopened = again.open(world: "forest", element: "rabbit", sheet: s)
        XCTAssertNotNil(reopened.brushImage(), "笔迹要能读回来")
        XCTAssertEqual(reopened.log.count, engine.log.count, "回放记录要能读回来")
    }

    func testReplayDrawsTheSamePicture() throws {
        let engine = PaperEngine(artID: "t", sheet: try sheet())
        Demo.paint(engine)
        let replay = try XCTUnwrap(Replay(engine))
        while replay.advance(1) {}
        XCTAssertEqual(replay.engine.fills, engine.fills)
        XCTAssertTrue(replay.engine.hasBrush)
    }
}

/// 语言引擎：掌握度、任务、挑战、解锁（SPEC 5.5、5.6、6.1）。
@MainActor
final class LanguageTests: XCTestCase {
    private var book: LanguageBook!
    private var day = 100

    override func setUp() async throws {
        book = LanguageBook(file: nil)
        day = 100
        book.today = { [unowned self] in self.day }
    }

    func testHearingRaisesToFamiliarOnlyAcrossContexts() {
        book.heard("rabbit", in: "tap")
        XCTAssertEqual(book.level("rabbit"), .m1)
        book.heard("rabbit", in: "tap")
        book.heard("rabbit", in: "tap")
        XCTAssertEqual(book.level("rabbit"), .m1, "同一种情境听再多也只是听过")
        book.heard("rabbit", in: "paint")
        XCTAssertEqual(book.level("rabbit"), .m2)
    }

    func testPaintingAloneNeverMeansMastered() {
        for _ in 0..<20 { book.heard("rabbit", in: "paint") }
        XCTAssertLessThan(book.level("rabbit"), .m3)
    }

    func testIndependentNeedsAnotherDay() {
        book.heard("rabbit", in: "tap")
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(book.level("rabbit"), .m3, "第一次接触当天点对，不算独立理解")
        day += 1
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(book.level("rabbit"), .m4)
        day += 3
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(book.level("rabbit"), .m5, "两个不同日子独立点对就是稳定理解")
    }

    func testHintedAnswerIsOnlyM3() {
        book.heard("bird", in: "tap")
        day += 2
        book.answered("bird", correct: true, firstTry: true, hinted: true, picked: nil, inChallenge: false)
        XCTAssertEqual(book.level("bird"), .m3)
    }

    func testTwoMissesInARowDropOneLevelButNotBelowFamiliar() {
        book.heard("fish", in: "tap")
        day += 1
        book.answered("fish", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(book.level("fish"), .m4)
        book.answered("fish", correct: false, firstTry: true, hinted: false, picked: "duck", inChallenge: false)
        XCTAssertEqual(book.level("fish"), .m4, "错一次不降级")
        book.answered("fish", correct: false, firstTry: true, hinted: false, picked: "duck", inChallenge: false)
        XCTAssertEqual(book.level("fish"), .m3)
        for _ in 0..<10 { book.answered("fish", correct: false, firstTry: true, hinted: false, picked: "duck", inChallenge: false) }
        XCTAssertEqual(book.level("fish"), .m2)
        XCTAssertEqual(book.words["fish"]?.trials.last?.picked, "duck", "记下她点的是什么，给家长看")
    }

    func testMostDueComesFirst() {
        for w in ["rabbit", "bird"] { book.heard(w, in: "tap") }
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        day += 1
        XCTAssertEqual(book.mostDue(among: ["rabbit", "bird", "never"]).first, "bird")
        XCTAssertFalse(book.mostDue(among: ["never"]).contains("never"), "没听过的词不出题")
    }

    private func quest(_ words: [String]) -> Quest {
        let qs = words.map { Quest.Question(word: $0, prompt: Quest.prompt(for: $0, variant: 0), targets: [$0 + "1", $0 + "2"]) }
        return Quest(kind: .challenge, world: "forest", questions: qs, book: book)
    }

    func testWrongTapSaysWhatSheTappedAndHints() {
        let q = quest(["rabbit"])
        XCTAssertEqual(q.answer(element: "duck1", word: "duck"), .other(word: "duck"))
        XCTAssertTrue(q.hinted)
        XCTAssertEqual(q.answer(element: "rabbit2", word: "rabbit"), .correct(word: "rabbit"), "同一个词的任何一个都算对")
        XCTAssertTrue(q.isOver)
        XCTAssertEqual(q.firstTry, [false], "只看第一下")
    }

    /// 帮助一层层加：刚学的词马上有小图，会了的先只听声音；靠提示点对的不算自己会。
    func testHelpFadesAsSheLearns() {
        XCTAssertEqual(Quest.plan(for: nil, kind: .task).first?.help, .picture)
        XCTAssertEqual(Quest.plan(for: nil, kind: .task).first?.after, 0)
        XCTAssertEqual(Quest.plan(for: nil, kind: .challenge).first?.help, .slowly, "考核时不马上给图")
        var known = WordRecord()
        known.level = .m4
        let first = Quest.plan(for: known, kind: .task).first { $0.help == .picture }?.after ?? 0
        XCTAssertGreaterThanOrEqual(first, 10)
        XCTAssertGreaterThan(Quest.plan(for: nil, kind: .challenge).first { $0.help == .picture }?.after ?? 0, 15, "挑战不限时，想久一点也算自己会")
        for plan in [Quest.plan(for: nil, kind: .task), Quest.plan(for: known, kind: .task)] {
            XCTAssertEqual(plan.last?.help, .finger, "最后总能找到")
            XCTAssertEqual(plan.map(\.after), plan.map(\.after).sorted())
        }

        let q = quest(["rabbit", "duck"])
        q.give(.slowly)
        XCTAssertFalse(q.hinted, "再说一遍不算提示")
        q.give(.picture)
        XCTAssertTrue(q.hinted)
        XCTAssertEqual(q.answer(element: "rabbit1", word: "rabbit"), .correct(word: "rabbit"))
        XCTAssertEqual(q.firstTry, [false], "看了图才点对，不算自己会")
        XCTAssertEqual(q.help, .none, "下一题从头来")
        XCTAssertEqual(q.answer(element: "duck1", word: "duck"), .correct(word: "duck"))
        XCTAssertEqual(q.firstTry, [false, true])
    }

    /// 中文帮助：头两次跟着说，之后等几秒，会了就不说，忘了自己回来。
    func testChineseFadesAndComesBack() {
        func timing(_ help: ChineseHelp = .needed, again: Bool = false) -> ChineseTiming {
            WordRecord.chinese(for: book.words["rabbit"], help: help, again: again)
        }
        XCTAssertEqual(timing(), .now)
        book.introduced("rabbit")
        XCTAssertEqual(timing(), .now)
        book.introduced("rabbit")
        XCTAssertEqual(timing(), .later)
        XCTAssertEqual(timing(again: true), .now, "再点一下就是想听中文")
        XCTAssertEqual(timing(.always), .now)
        XCTAssertEqual(timing(.off, again: true), .silent)
        XCTAssertEqual(book.level("rabbit"), .m0, "说中文不算学会")

        book.heard("rabbit", in: "tap")
        day += 1
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(timing(), .silent, "会了只说英文")
        XCTAssertEqual(timing(.always), .now)
        day += 5
        book.answered("rabbit", correct: false, firstTry: true, hinted: false, picked: "duck", inChallenge: false)
        XCTAssertEqual(timing(), .later, "忘了，中文自动回来")
        book.answered("rabbit", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        XCTAssertEqual(timing(), .silent)
    }

    /// 任务里英文先说几秒才补中文，听了中文点对算有提示；挑战里没有中文。
    func testChineseInQuests() {
        var known = WordRecord(), tried = WordRecord()
        known.level = .m4
        tried.successes = 1
        for help in [ChineseHelp.needed, .always] {
            for record in [nil, tried, known] {
                let plan = Quest.plan(for: record, kind: .task, chinese: help)
                XCTAssertEqual(plan.filter { $0.help == .chinese }.count, 1)
                XCTAssertGreaterThanOrEqual(plan.first { $0.help == .chinese }?.after ?? 0, 2, "先给孩子时间想")
                XCTAssertEqual(plan.last?.help, .finger)
                XCTAssertEqual(plan.map(\.after), plan.map(\.after).sorted())
                XCTAssertFalse(Quest.plan(for: record, kind: .challenge, chinese: help).contains { $0.help == .chinese })
            }
        }
        XCTAssertFalse(Quest.plan(for: nil, kind: .task, chinese: .off).contains { $0.help == .chinese })
        let q = quest(["rabbit"])
        q.give(.chinese)
        XCTAssertTrue(q.hinted)
    }

    /// 旧存档没有新加的那一项，也要读得出来，不能丢孩子的学习记录。
    func testOldLanguageFileStillLoads() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"rabbit":{"level":4,"heard":9,"contexts":["tap"],"independentDays":[],"misses":0,"successes":2,"trials":[]}}"#.utf8).write(to: file)
        XCTAssertEqual(LanguageBook(file: file).level("rabbit"), .m4)
    }

    func testChineseSaysTheSameAsEnglish() throws {
        XCTAssertEqual(Voice.describeChinese(name: "兔子", color: "#ff8fa3"), "粉色的兔子")
        XCTAssertEqual(Voice.describeChinese(name: "兔子", color: "#ffd9b8"), "兔子", "英文没说颜色，中文也不说")
        let forest = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        XCTAssertEqual(forest.element("apple")?.chinese, "苹果", "apple 是苹果，不是苹果树")
        XCTAssertEqual(forest.element("rabbit")?.chinese, "兔子")
    }

    /// 只听过一次的词不拿来问。
    func testNewWordsAreNotAskedTooEarly() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        book.heard("duck", in: "tap")
        XCTAssertNil(Quest.task(world: pack, book: book, variant: 0))
        book.heard("duck", in: "paint")
        book.heard("duck", in: "wake")
        XCTAssertEqual(Quest.task(world: pack, book: book, variant: 0)?.current?.word, "duck")
    }

    // MARK: 语言阶梯

    /// 让这些词都到「独立理解」。
    private func learn(_ words: [String]) {
        for w in words { book.heard(w, in: "tap") }
        day += 1
        for w in words { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
    }

    private func pack(_ id: String) throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == id }) }

    private func ask(_ rung: Ladder.Rung, _ world: WorldPack, _ painted: [String: Ladder.Painted] = [:]) -> [Quest.Question] {
        Ladder.questions(rung, in: world, book: book, painted: painted)
    }

    /// 森林有名字、动作、颜色、喂食；彩虹王国一级一级开，不会跳到三个特征一起考。
    func testLadderOpensOneStepAtATime() throws {
        let forest = try pack("forest"), rainbow = try pack("rainbow")
        XCTAssertEqual(Ladder.Rung.allCases.filter { Ladder.isOpen($0, in: forest, book: book) }, [.word, .act, .color, .give])
        func open() -> [Ladder.Rung] { Ladder.Rung.allCases.filter { Ladder.isOpen($0, in: rainbow, book: book) } }
        XCTAssertEqual(open(), [.word, .act, .size, .give])
        learn(["size:big", "size:small"])
        XCTAssertEqual(open(), [.word, .act, .size, .color, .give, .shape])
        learn(["shape:heart", "shape:star", "shape:circle"])
        XCTAssertEqual(open(), [.word, .act, .size, .color, .give, .shape, .pair])
        learn(Ladder.keys(.pair, in: rainbow).suffix(3))
        XCTAssertEqual(open(), rainbow.lesson.rungs)
    }

    func testSizeQuestionsUseWordsSheKnows() throws {
        let rainbow = try pack("rainbow")
        XCTAssertTrue(ask(.size, rainbow).isEmpty, "名字还不会，不问大小")
        learn(["bird", "tree"])
        let qs = ask(.size, rainbow)
        XCTAssertEqual(Set(qs.map(\.phrase)), ["big bird", "small bird", "big tree", "small tree"])
        let big = try XCTUnwrap(qs.first { $0.phrase == "big bird" })
        XCTAssertEqual(big.targets, ["bird_big"])
        XCTAssertEqual(big.chinese, "大鸟")
        XCTAssertEqual(qs.first { $0.phrase == "big tree" }?.targets, ["tree_big", "apple_tree"], "苹果树也是大树")
        XCTAssertEqual(Ladder.tapped(try XCTUnwrap(rainbow.element("bird_small")), for: big, painted: nil), "small bird")
        XCTAssertEqual(Set(Ladder.keys(.size, in: rainbow)), ["size:big", "size:small", "size:long", "size:short"])
    }

    /// 颜色问的是她自己涂的；点哪个都说得通的时候不问。
    func testColorQuestionsAreNeverAmbiguous() throws {
        let rainbow = try pack("rainbow")
        learn(["bird"])
        func phrases(_ painted: [String: Ladder.Painted]) -> [String] { ask(.color, rainbow, painted).map(\.phrase) }
        XCTAssertEqual(phrases([:]), [])
        let blue = Ladder.Painted(main: "blue", used: ["blue"])
        XCTAssertEqual(phrases(["bird_big": blue]), ["blue bird"], "另一只还是白的，分得清")
        XCTAssertEqual(phrases(["bird_big": blue, "bird_small": blue]), [], "两只都是蓝的")
        XCTAssertEqual(phrases(["bird_big": blue, "bird_small": .init(main: "red", used: ["red", "blue"])]), ["red bird"], "小鸟身上也有蓝色，不问蓝的")
        XCTAssertEqual(phrases(["bird_big": blue, "bird_small": .init(main: nil, used: ["blue"])]), [], "小鸟涂了一半，已经看得到蓝色")
        XCTAssertEqual(PaintColor.find("#b5e8f7")?.looksLike, ["blue"], "冰蓝没有英文名，看着也是蓝的")
        for c in ColorBox.all.flatMap(\.colors) where c.name != "灰" { XCTAssertFalse(c.looksLike.isEmpty, c.name) }
        XCTAssertEqual(phrases(["bird_big": .init(main: "white", used: ["white"])]), [], "没涂的也是白的")
    }

    /// 独立点对一题，里面的词一起算会；靠提示点对的不算。
    func testOneAnswerTeachesEveryWordInIt() throws {
        let rainbow = try pack("rainbow")
        func answer(hinted: Bool) throws {
            let q = Quest(kind: .task, world: "rainbow", questions: [try XCTUnwrap(ask(.pair, rainbow).first { $0.phrase == "red heart" })], book: book)
            if hinted { q.give(.glow) }
            XCTAssertEqual(q.answer(element: "gem:gem_heart_red_big", word: "big red heart"), .correct(word: "red heart"))
        }
        try answer(hinted: true)
        XCTAssertEqual(book.level("color:red"), .m0)
        XCTAssertFalse(book.didAlone(Ladder.phrase("red heart")))
        try answer(hinted: false)
        XCTAssertEqual(book.level("color:red"), .m3)
        XCTAssertEqual(book.level("shape:heart"), .m3)
    }

    /// 宝石没有小图，也就不能过了几秒就算给过提示。
    func testGemsAreNotMarkedHintedWithoutAHint() throws {
        let rainbow = try pack("rainbow")
        let q = Quest(kind: .challenge, world: "rainbow", questions: [try XCTUnwrap(ask(.trio, rainbow).first)], book: book)
        let plan = q.helpPlan(chinese: .needed)
        XCTAssertFalse(plan.contains { $0.help == .picture || $0.help == .chinese })
        XCTAssertEqual(plan.first { $0.help > .slowly }?.help, .glow, "第一个真提示是宝石发光")
        for step in plan where step.after < 20 { q.give(step.help) }
        XCTAssertFalse(q.hinted)
        let word = quest(["rabbit"])
        XCTAssertTrue(word.helpPlan(chinese: .off).contains { $0.help == .picture }, "有画的东西照旧出小图")
    }

    /// 彩虹王国换成「先学会、考宝石」的门：现在的世界都不用，规则还留着，内容包里能选。
    private func strictRainbow() throws -> WorldPack {
        let url = try pack("rainbow").folder.appendingPathComponent("world.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var lesson = try XCTUnwrap(json["lesson"] as? [String: Any])
        lesson["door"] = ["opens": "mastered", "asks": "gems", "questions": 10] as [String: Any]
        json["lesson"] = lesson
        return try JSONDecoder().decode(WorldPack.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// 考宝石的门：考什么就先练过什么。森林只看名字。
    func testDoorWaitsUntilEverythingTestedWasPractised() throws {
        let forest = try pack("forest"), rainbow = try strictRainbow()
        learn(forest.coreWords + rainbow.coreWords)
        XCTAssertTrue(Ladder.isReadyForChallenge(forest, book: book))
        XCTAssertFalse(Ladder.isReadyForChallenge(rainbow, book: book))
        learn(Ladder.keys(.size, in: rainbow) + Ladder.keys(.color, in: rainbow) + Ladder.keys(.shape, in: rainbow))
        XCTAssertFalse(Ladder.isReadyForChallenge(rainbow, book: book), "三个一起听还没练过")
        learn(Ladder.keys(.trio, in: rainbow).suffix(5))
        XCTAssertTrue(Ladder.isReadyForChallenge(rainbow, book: book))
    }

    /// 一个听得懂的孩子，光靠小任务就能从头走到彩虹的门打开，中间不会卡住；什么都没涂也行。
    func testPractisingAloneReachesTheDoor() throws {
        let rainbow = try strictRainbow()
        for paints in [false, true] {
            book = LanguageBook(file: nil)
            book.today = { [unowned self] in self.day }
            for w in rainbow.coreWords { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
            let painted: [String: Ladder.Painted] = paints
                ? ["bird_big": .init(main: "blue", used: ["blue"]), "balloon_big1": .init(main: "red", used: ["red"])] : [:]
            if paints { learn(["bird", "balloon"]) }      // 涂过的两样先认得，颜色才问得出来
            var asked: [Ladder.Rung] = [], days = 0, variant = 0
            while !Ladder.isReadyForChallenge(rainbow, book: book), days < 60 {
                for _ in 0..<9 { // 玩半小时
                    guard let q = Quest.task(world: rainbow, book: book, painted: painted, variant: variant), let now = q.current else { break }
                    variant += 1
                    asked.append(now.rung)
                    if book.words[now.word]?.trials.isEmpty ?? true, !now.usesGems { q.give(.picture) }
                    _ = q.answer(element: try XCTUnwrap(now.targets.first), word: nil)
                }
                day += 1
                days += 1
            }
            print("彩虹的门：\(days) 天，\(asked.count) 题，涂了色：\(paints)")
            XCTAssertLessThan(days, 15)
            for rung in [Ladder.Rung.word, .size, .shape, .pair, .trio] { XCTAssertTrue(asked.contains(rung), "\(rung)") }
            XCTAssertEqual(asked.contains(.color), paints)
            XCTAssertLessThan(try XCTUnwrap(asked.firstIndex(of: .size)), try XCTUnwrap(asked.firstIndex(of: .pair)))
            XCTAssertLessThan(try XCTUnwrap(asked.firstIndex(of: .pair)), try XCTUnwrap(asked.firstIndex(of: .trio)))
        }
    }

    /// 涂了很多颜色、颜色题又老是先点错的孩子：颜色不能一直占着位置，几天内也要听到「大的红色爱心」。
    func testMissedColorsDoNotHoldBackGems() throws {
        let rainbow = try pack("rainbow")
        for w in rainbow.coreWords { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        let paints = ["bird_big": "blue", "balloon_big1": "red", "kite_long": "yellow", "tree_big": "green", "flower1": "pink", "flag1": "purple"]
        let painted = paints.mapValues { Ladder.Painted(main: $0, used: [$0]) }
        var asked: [Ladder.Rung] = [], days = 0, variant = 0
        while !asked.contains(.trio), days < 60 {
            for _ in 0..<9 {
                guard let q = Quest.task(world: rainbow, book: book, painted: painted, variant: variant), let now = q.current else { break }
                variant += 1
                asked.append(now.rung)
                if now.rung == .color { _ = q.answer(element: "x", word: "x") }
                _ = q.answer(element: try XCTUnwrap(now.targets.first), word: nil)
            }
            day += 1
            days += 1
        }
        XCTAssertTrue(asked.contains(.color))
        XCTAssertLessThan(days, 12)
    }

    /// 隔四天才玩一次、每次只问几题：到期的复习再多，也要能走到最后一级。
    func testRarePlayStillMovesUp() throws {
        let rainbow = try strictRainbow()
        for w in rainbow.coreWords { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        var visits = 0, variant = 0
        while !Ladder.isReadyForChallenge(rainbow, book: book), visits < 60 {
            for _ in 0..<6 {
                guard let q = Quest.task(world: rainbow, book: book, variant: variant), let now = q.current else { break }
                variant += 1
                if !book.didAlone(now.word), variant % 2 == 0 { q.give(.glow) }
                _ = q.answer(element: try XCTUnwrap(now.targets.first), word: nil)
            }
            day += 4
            visits += 1
        }
        XCTAssertLessThan(visits, 30)
    }

    /// 平时先把大小说给她听，一次只加一个新东西。
    func testNamingAddsOneThingAtATime() throws {
        let bird = try XCTUnwrap(try pack("rainbow").element("bird_big")), pink = "#ff8fa3"
        func says(waking: Bool = false) -> String {
            let n = Ladder.naming(bird, color: pink, waking: waking, book: book)
            return Voice.describe(word: "bird", color: n.color, size: n.size)
        }
        XCTAssertEqual(says(), "A pink bird!")
        learn(["bird"])
        XCTAssertEqual(says(), "A big bird!")
        XCTAssertEqual(says(waking: true), "A pink bird!", "刚涂好一定说她涂的颜色")
        learn(["size:big"])
        XCTAssertEqual(says(), "A big pink bird!")
        XCTAssertEqual(Voice.describeChinese(name: "鸟", color: pink, size: "big"), "粉色的大鸟")
        XCTAssertEqual(Voice.article("unicorn"), "a unicorn")
        XCTAssertEqual(Voice.article("apple"), "an apple")
        XCTAssertEqual(Voice.article("milk"), "some milk")
        XCTAssertEqual(Voice.article("green grass"), "green grass")
        XCTAssertEqual(Count.thats("water"), "That's water!")
        XCTAssertEqual(Voice.article("sky"), "the sky")
        XCTAssertEqual(Count.thats("bubbles"), "Those are bubbles!")
        XCTAssertEqual(Count.plural("steps"), "steps")
        XCTAssertEqual(Voice.article("blue sky"), "a blue sky")
    }

    /// 10 分钟最多 3 题；过一会儿自己恢复，不用重开 App。
    func testTaskPaceComesBackByItself() {
        var pace = TaskPace()
        let start = Date()
        for i in 0..<3 {
            XCTAssertTrue(pace.allows(start + Double(i) * 70))
            pace.ask(start + Double(i) * 70)
        }
        XCTAssertFalse(pace.allows(start + 210))
        XCTAssertTrue(pace.allows(start + 601))
    }

    /// 今天独立点对过、已经学会的，没到复习日子就不再问。
    func testLearnedWordsRestUntilDue() {
        learn(["bird"])
        XCTAssertFalse(book.isWorthAsking("bird"))
        day += 1
        XCTAssertTrue(book.isWorthAsking("bird"))
        XCTAssertTrue(book.isWorthAsking("never"))
    }

    func testSentencesWaitForTheirWords() throws {
        let forest = try pack("forest")
        func whole(_ word: String) -> Bool { Ladder.canHearSentence(with: [word], frame: "wish:want", in: forest, book: book) }
        for c in ["tap", "paint", "wake"] { for w in ["apple", "color:blue"] { book.heard(w, in: c) } }
        XCTAssertFalse(whole("apple"), "森林会问 apple，答对过才算")
        XCTAssertTrue(whole("color:blue"), "颜色听熟了就行，不用先答对")
        XCTAssertFalse(whole("cake"))
        learn(["apple"])
        XCTAssertTrue(whole("apple"))
        for _ in 0..<3 { book.heard("wish:want", in: "wish") }
        XCTAssertTrue(whole("cake"), "句式熟了，可以带出新词")
    }

    /// 点错以后再点对，不能抵消那次错：今天还会再问一次，连错两次降一级；同一个一天最多问两次。
    func testMissesAreNotErasedByTheSecondTap() {
        learn(["bird"])
        day += 5
        func miss() {
            book.answered("bird", correct: false, firstTry: true, hinted: false, picked: "duck", inChallenge: false)
            book.answered("bird", correct: true, firstTry: false, hinted: true, picked: nil, inChallenge: false)
        }
        miss()
        XCTAssertEqual(book.level("bird"), .m4)
        XCTAssertTrue(book.isWorthAsking("bird"))
        miss()
        XCTAssertEqual(book.level("bird"), .m3)
        XCTAssertFalse(book.isWorthAsking("bird"), "不追着问")
        day += 1
        XCTAssertTrue(book.isWorthAsking("bird"))
    }

    /// 塔和城门也是城堡的一部分，点了不算错。
    func testPartsOfTheCastleCount() throws {
        XCTAssertEqual(try pack("rainbow").elements(for: "castle"), ["castle_hall", "castle_wall", "tower_tall", "tower_short", "gate"])
        XCTAssertEqual(try pack("rainbow").elements(for: "tower"), ["tower_tall", "tower_short"])
    }

    func testChallengePassesAtEightyPercent() {
        let words = (1...10).map { "w\($0)" }
        let pass = quest(words)
        for (i, w) in words.enumerated() {
            if i < 2 { _ = pass.answer(element: "x", word: "x") }
            _ = pass.answer(element: w + "1", word: w)
        }
        XCTAssertTrue(pass.passed)
        let fail = quest(words)
        for (i, w) in words.enumerated() {
            if i < 3 { _ = fail.answer(element: "x", word: "x") }
            _ = fail.answer(element: w + "1", word: w)
        }
        XCTAssertFalse(fail.passed)
    }

    func testUnlockedWorldsNeverRelock() {
        let p = ProgressStore(file: nil, first: "forest")
        p.unlock("rainbow")
        p.passed("forest")
        XCTAssertTrue(p.isUnlocked("rainbow"))
        let book = LanguageBook(file: nil)
        book.reset()
        XCTAssertTrue(p.isUnlocked("rainbow"), "语言退步也不收回世界")
    }
}

/// App 自带的 3D 世界内容包。
@MainActor
final class PackTests: XCTestCase {
    // MARK: 精致的模型

    /// 家长开着就用 fine 里的，关了用原来的；没有的那几份照旧。涂色纸永远只有一套。
    func testFineModelsSwitch() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        XCTAssertEqual(pack.model("scene.usdz", isFine: true).path, pack.url("fine/scene.usdz").path)
        XCTAssertEqual(pack.model("scene.usdz", isFine: false).path, pack.url("scene.usdz").path)
        XCTAssertEqual(pack.model("没有这个.usdz", isFine: true).path, pack.url("没有这个.usdz").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pack.url("fine/elements").path), "涂色纸不能有第二套，旧画会错位")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "fine-models-test"))
        defaults.removePersistentDomain(forName: "fine-models-test")
        let giga: UInt64 = 1_073_741_824
        XCTAssertTrue(FineModels.isWanted(defaults, memory: 8 * giga))
        XCTAssertFalse(FineModels.isWanted(defaults, memory: 2 * giga), "iPad 6 默认用原来的模型")
        defaults.set(false, forKey: FineModels.key)
        XCTAssertFalse(FineModels.isWanted(defaults, memory: 8 * giga))
        defaults.set(true, forKey: FineModels.key)
        XCTAssertTrue(FineModels.isWanted(defaults, memory: 2 * giga), "家长打开了就用")
    }

    /// 精致的模型要能替原来的：名字、位置、大小、骨头和动作都对得上。
    @MainActor
    func testFineModelsStandInForTheOld() async throws {
        func size(_ e: Entity) -> BoundingBox { e.visualBounds(relativeTo: nil) }
        func bones(_ e: Entity) -> Set<String> {
            var all = Set((e as? ModelEntity)?.jointNames ?? [])
            for child in e.children { all.formUnion(bones(child)) }
            return all
        }
        for pack in WorldPack.bundled() where FileManager.default.fileExists(atPath: pack.url("fine").path) {
            let old = try await Entity(contentsOf: pack.model(pack.scene, isFine: false)), new = try await Entity(contentsOf: pack.model(pack.scene, isFine: true))
            for name in pack.elements.compactMap(\.entity) {
                let a = size(try XCTUnwrap(old.findEntity(named: name), name)), b = size(try XCTUnwrap(new.findEntity(named: name), "精致的场景里没有 \(name)"))
                XCTAssertLessThan(simd_distance(a.center, b.center), max(0.05, simd_length(a.extents) * 0.04), name)
                XCTAssertLessThan(simd_distance(a.extents, b.extents), max(0.05, simd_length(a.extents) * 0.06), name)
            }
            for file in pack.elements.compactMap(\.file) where FileManager.default.fileExists(atPath: pack.url("fine/" + file).path) {
                let old = try await Entity(contentsOf: pack.model(file, isFine: false)), new = try await Entity(contentsOf: pack.model(file, isFine: true))
                XCTAssertEqual(bones(old), bones(new), file)
                XCTAssertFalse(bones(new).isEmpty, file)
                XCTAssertFalse(new.availableAnimations.isEmpty, file)
                XCTAssertLessThan(simd_distance(size(old).extents, size(new).extents), simd_length(size(old).extents) * 0.08, file)
            }
        }
    }

    // MARK: 长毛的动物

    private func furryOnes() -> [(pack: WorldPack, element: WorldPack.Element, file: URL)] {
        var all: [(pack: WorldPack, element: WorldPack.Element, file: URL)] = []
        for pack in WorldPack.bundled() {
            for element in pack.elements { if let file = pack.furry(element) { all.append((pack, element, file)) } }
        }
        return all
    }

    /// 旧 iPad 默认用光滑的，家长能改；没做毛的照旧。
    func testFurSwitch() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        XCTAssertEqual(try XCTUnwrap(pack.furry(XCTUnwrap(pack.element("rabbit")))).path, pack.url("fur/actors/rabbit.usdz").path)
        XCTAssertNil(pack.furry(try XCTUnwrap(pack.element("tree1"))))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "furry-test"))
        defaults.removePersistentDomain(forName: "furry-test")
        let giga: UInt64 = 1_073_741_824
        XCTAssertTrue(FurryAnimals.isWanted(defaults, memory: 8 * giga))
        XCTAssertFalse(FurryAnimals.isWanted(defaults, memory: 2 * giga), "iPad 6 默认不长毛")
        defaults.set(false, forKey: FurryAnimals.key)
        XCTAssertFalse(FurryAnimals.isWanted(defaults, memory: 8 * giga))
    }

    /// 长毛的要能替光滑的：骨头、动作都在，个头差不多，贴图坐标里带的数读进来没有变。
    @MainActor
    func testFurryAnimalsStandInForTheSmooth() async throws {
        func meshes(_ e: Entity) -> [ModelEntity] { ((e as? ModelEntity).map { [$0] } ?? []) + e.children.flatMap(meshes) }
        func bones(_ e: Entity) -> Set<String> { Set(meshes(e).flatMap(\.jointNames)) }
        XCTAssertGreaterThan(furryOnes().count, 20)
        for (pack, element, file) in furryOnes() {
            let name = "\(pack.id)/\(element.id)"
            let old = try await Entity(contentsOf: pack.model(try XCTUnwrap(element.file), isFine: true)), new = try await Entity(contentsOf: file)
            let more = bones(new).subtracting(bones(old))
            XCTAssertTrue(bones(old).isSubset(of: bones(new)), name)
            XCTAssertEqual(more.map { $0.split(separator: "/").last.map(String.init) ?? "" }.sorted(), ["eye1", "eye2"], name)
            XCTAssertFalse(new.availableAnimations.isEmpty, name)
            let a = old.visualBounds(relativeTo: nil).extents, b = new.visualBounds(relativeTo: nil).extents
            XCTAssertLessThan(simd_distance(a, b), simd_length(a) * 0.3, name)

            Toon.apply(to: new, hasFur: true)
            var hairs = 0, balls = 0
            for model in meshes(new).compactMap({ $0.components[ModelComponent.self] }) {
                let kinds = model.materials.map { ($0 as? CustomMaterial).flatMap(Toon.coat(of:)) }
                for part in model.mesh.contents.models.flatMap({ Array($0.parts) }) where kinds.indices.contains(part.materialIndex) {
                    guard let kind = kinds[part.materialIndex], let spots = part.textureCoordinates?.elements else { continue }
                    if kind == .fur {
                        hairs += spots.count / 3
                        XCTAssertTrue(spots.allSatisfy { (0...1023).contains(floor($0.x)) && (0...159).contains(floor($0.y)) }, name)
                        XCTAssertGreaterThan(Set(spots.map { floor($0.x) }).count, 1, "\(name) 的毛没有根和尖")
                    } else if kind == .eye {
                        balls += spots.count
                        for s in spots {
                            let whole = floor(s), big = floor(whole / 64), ball = (whole - big * 64 - 31) / 31
                            XCTAssertLessThan(simd_length(ball), 1.5, name)
                            XCTAssertGreaterThan(big.min(), 0, "\(name) 的眼睛没有大小")
                        }
                    }
                }
            }
            XCTAssertGreaterThan(hairs, 3000, name)
            XCTAssertGreaterThan(balls, 20, name)
            XCTAssertTrue(meshes(new).allSatisfy { ($0.model?.materials ?? []).allSatisfy { !(($0 as? CustomMaterial).map(Toon.isInk) ?? false) } }, "\(name) 长了毛还有描边")
        }
    }

    /// 身上只印鼻子和嘴的线，她画的一笔不少：除了印的线，和原来那张一模一样。
    func testFurKeepsEveryStroke() throws {
        for (pack, element, _) in furryOnes() where pack.id == "forest" {
            let sheet = try XCTUnwrap(pack.sheet(for: element)), lines = try XCTUnwrap(pack.furLines(element)), engine = PaperEngine(artID: element.id, sheet: sheet)
            XCTAssertEqual([lines.width, lines.height], [sheet.art.lines.width, sheet.art.lines.height], element.id)
            Demo.paint(engine, scribble: true)
            let full = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage()))), few = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage(coat: lines))))
            let bare = try XCTUnwrap(RGBA(try XCTUnwrap(PaperEngine(artID: element.id, sheet: sheet).textureImage())))
            var wrong = 0, seen = 0
            for i in stride(from: 0, to: full.data.count, by: 4) where bare.data[i] == 255 && bare.data[i + 1] == 255 && bare.data[i + 2] == 255 {
                seen += 1
                if (0..<3).contains(where: { full.data[i + $0] != few.data[i + $0] }) { wrong += 1 }
            }
            XCTAssertGreaterThan(seen, 100_000, element.id)
            XCTAssertEqual(wrong, 0, element.id)
        }
    }

    /// 草木的纹路按点的位置对回模型：精致的场景要配自己那一套，不然木纹石纹对不上。
    func testFineLushFitsItsPlan() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let plan = try XCTUnwrap(LushPlan.load(pack.model("lush.json", isFine: true))), bin = try Data(contentsOf: pack.model("lush-form.bin", isFine: true))
        for (id, span) in try XCTUnwrap(plan.skins) { XCTAssertGreaterThan(try XCTUnwrap(LushForm.marks(span, in: bin), id).count, 0, id) }
    }

    func testForestPackLoadsAndEveryElementHasASheet() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }, "生命森林内容包读不出来")
        XCTAssertNoThrow(try pack.validate())
        XCTAssertGreaterThanOrEqual(pack.elements.count, 48)
        for e in pack.elements {
            let s = try XCTUnwrap(pack.sheet(for: e), "\(e.id) 的涂色纸读不出来")
            XCTAssertFalse(s.inside.isEmpty, "\(e.id) 没有可涂的块")
        }
        let actors = pack.elements.filter { $0.kind == .actor }
        XCTAssertEqual(Set(actors.map(\.id)), ["rabbit", "cat", "dog", "bird", "fish", "duck", "frog", "butterfly"])
        for a in actors {
            XCTAssertEqual(a.anims?["idle"], [1, 69])
            XCTAssertEqual(a.anims?["move"], [70, 99])
            XCTAssertEqual(a.anims?["happy"], [100, 130])
            // 第 4 版起还有睡觉和两段小动作；旧包没有
            for (name, range) in ["sleep": [131, 199], "idle2": [200, 268], "idle3": [269, 337]] {
                if let got = a.anims?[name] { XCTAssertEqual(got, range, "\(a.id) \(name)") }
            }
            // 会开口许愿的有下巴：说话和嚼东西是接在后面的两段，长短要对上
            if ["rabbit", "cat", "dog"].contains(a.id) {
                XCTAssertEqual(a.anims?["talk"], [338, 406], a.id)
                XCTAssertEqual(a.anims?["chew"], [408, 420], a.id)
            }
        }
        XCTAssertEqual(pack.element("rabbit")?.behavior, "walk", "拟人角色双脚走路")
        XCTAssertTrue(pack.coreWords.contains("rabbit"))
    }

    /// 星星先只数主角，主角涂完再数全部；推荐也先按顺序推荐主角。
    func testHeroesComeFirst() throws {
        let heroes = ["rabbit", "cat"], all = ["rabbit", "cat", "tree1", "sky"]
        func stars(_ awake: Set<String>) -> [Int] {
            let s = AppModel.stars(heroes: heroes, all: all, awake: awake)
            return [s.done, s.total]
        }
        XCTAssertEqual(stars([]), [0, 2])
        XCTAssertEqual(stars(["cat", "tree1"]), [1, 2], "树不算主角")
        XCTAssertEqual(stars(["cat", "rabbit"]), [2, 4])
        XCTAssertEqual(stars(["cat", "rabbit", "sky", "tree1"]), [4, 4])

        for pack in WorldPack.bundled() {
            XCTAssertEqual(pack.heroes.count, pack.heroIDs.count, "\(pack.id) 的主角都要找得到")
            XCTAssertGreaterThanOrEqual(pack.heroes.count, 3)
            let sky = try XCTUnwrap(pack.sky, "天空按钮要有东西可涂").id
            let first = try XCTUnwrap(pack.heroIDs.first)
            XCTAssertEqual(AppModel.next(in: pack, awake: [])?.id, first)
            XCTAssertEqual(AppModel.next(in: pack, awake: [first])?.id, pack.heroIDs[1])
            let rest = try XCTUnwrap(AppModel.next(in: pack, awake: Set(pack.heroIDs)))
            XCTAssertFalse(pack.isHero(rest.id))
            XCTAssertNil(AppModel.next(in: pack, awake: Set(pack.elements.map(\.id))))
            let wordless = Set(pack.elements.filter { $0.word != nil }.map(\.id)).union(pack.heroIDs)
            XCTAssertNotEqual(AppModel.next(in: pack, awake: wordless)?.id, sky, "天空最后才推荐")
            XCTAssertEqual(AppModel.next(in: pack, awake: Set(pack.elements.map(\.id)).subtracting([sky]))?.id, sky)
        }
    }

    /// 点空白的天上，小画笔离手指远一点：在原地连着点不会进天空画板，也不跑出画面。
    func testSkyPenStaysAwayFromTheFinger() {
        let size = CGSize(width: 1180, height: 820)
        for x in stride(from: CGFloat(0), through: size.width, by: 20) {
            let pen = AppModel.aside(CGPoint(x: x, y: 60), in: size)
            XCTAssertGreaterThan(abs(pen.x - x), 100)
            XCTAssertTrue((60...size.width - 60).contains(pen.x))
        }
    }

    /// 新字段都是可选的：旧包（没有地图、速度、睡觉动作）照样能读。
    func testOldAndNewPackFieldsDecode() throws {
        func world(_ extra: String, _ nav: String) throws -> WorldPack {
            let json = """
            {"id":"t","version":1,"name":"t","en":"t","level":1,"scene":"scene.usdz",
             "camera":{"target":[0,0,0],"distance":15,"pitch":-28,"yaw":0},
             "elements":[{"id":"dog","kind":"actor","name":"小狗","sheet":"elements/dog","file":"actors/dog.usdz","home":[0,0,0],
               "paintCamera":{"position":[1,0,0],"lookAt":[0,0,0],"up":[0,1,0],"orthoHeight":1},
               "behavior":"walk","moveRate":2,"anims":{"idle":[1,69],"move":[70,99]\(extra)}]\(nav)}
            """
            return try JSONDecoder().decode(WorldPack.self, from: Data(json.utf8))
        }
        let old = try world("}", "")
        XCTAssertNil(old.nav)
        let dog = try XCTUnwrap(old.element("dog"))
        XCTAssertNil(dog.speed)
        XCTAssertEqual(dog.seconds(of: "sleep"), 0)
        XCTAssertEqual(dog.moveCycle, 30.0 / 24 / 2, accuracy: 0.001)
        XCTAssertEqual(Actor.usualSpeed(dog.behavior), 0.45)
        let new = try world(#","sleep":[131,199]},"speed":0.34"#, #","nav":{"origin":[0,0],"cell":0.1,"unit":0.05,"land":["99"],"water":["00"]}"#)
        XCTAssertEqual(new.nav?.land.width, 2)
        XCTAssertEqual(new.element("dog")?.speed, 0.34)
        XCTAssertEqual(new.element("dog")?.seconds(of: "sleep") ?? 0, 69.0 / 24, accuracy: 0.001)
    }

    /// 大块背景点一下只冒小画笔；其他景物和动物照旧自己进画板。两个世界都要认得对。
    func testBackdropsInBothWorlds() throws {
        let wanted: [String: Set<String>] = ["forest": ["sky", "sand", "grass1", "grass2", "grass3", "river", "pond"],
                                             "rainbow": ["sky", "cloud_base", "grass1", "grass2", "grass3"]]
        for pack in WorldPack.bundled() {
            XCTAssertFalse(pack.elements.filter(\.isBackdrop).isEmpty, "\(pack.id) 没有一块大背景")
            if let want = wanted[pack.id] { XCTAssertEqual(Set(pack.elements.filter(\.isBackdrop).map(\.id)), want, pack.id) }
            for id in ["cloud1", "tuft1", "path", "rainbow", "mountain1", "rabbit", "lily"] {
                if let e = pack.element(id) { XCTAssertFalse(e.isBackdrop, id) }
            }
        }
    }

    /// 东西在天上还是地上，看内容包写的，不看名字：向日葵、海星不会被当成太阳、星星。
    func testPlacesComeFromThePack() throws {
        func thing(_ extra: String) throws -> WorldPack.Element {
            let json = """
            {"id":"starfish","kind":"scenery","name":"海星","sheet":"elements/starfish","entity":"el_starfish",
             "paintCamera":{"position":[1,0,0],"lookAt":[0,0,0],"up":[0,1,0],"orthoHeight":1}\(extra)}
            """
            return try JSONDecoder().decode(WorldPack.Element.self, from: Data(json.utf8))
        }
        let plain = try thing("")
        XCTAssertFalse(plain.isInTheSky)
        XCTAssertFalse(plain.isBackdrop)
        XCTAssertEqual(Mood.quiet(plain).amount, 1)
        let star = try thing(#","place":"aloft","tone":[0.98,0.965,0.93]"#)
        XCTAssertTrue(star.isInTheSky)
        XCTAssertEqual(Mood.quiet(star).tone.x, 0.98, accuracy: 0.001)

        let wanted: [String: Set<String>] = [
            "forest": ["sky", "sun", "moon", "star1", "star2", "star3", "star4", "star5", "cloud1", "cloud2", "cloud3", "mountain1", "mountain2"],
            "rainbow": ["sky", "sun", "cloud1", "cloud2", "cloud3"],
        ]
        for pack in WorldPack.bundled() {
            XCTAssertEqual(pack.elements.filter { $0.place == .sky }.count, 1, pack.id)
            if let want = wanted[pack.id] { XCTAssertEqual(Set(pack.elements.filter(\.isInTheSky).map(\.id)), want, pack.id) }
        }
    }

    /// 每个做好的世界在宇宙地图上都有一座岛、有图；前后连得上，通关后才去得了下一个。
    func testEveryWorldHasAnIsland() {
        let planets = UniverseMap.bundled, packs = WorldPack.bundled()
        XCTAssertEqual(planets.map(\.level), Array(1...planets.count), "第一座在正中间")
        for p in planets {
            XCTAssertNotNil(Art.image(p.art), p.art)
            XCTAssertTrue((0.05...0.95).contains(p.spot.x) && (0.05...0.95).contains(p.spot.y), p.name)
        }
        XCTAssertEqual(packs.map(\.level), Array(1...packs.count))
        for pack in packs { XCTAssertNotNil(UniverseView.art(level: pack.level), pack.id) }
    }

    /// 首页铺满 2 倍屏不用再放大：背景至少 2360 宽；正中间那座岛和飞过去的那座有 1000 多宽的大图（tools/sharp-ui.py 出的）。
    func testUniverseArtIsSharp() throws {
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(Art.image("universe-bg")?.cgImage).width, 2360)
        for p in UniverseMap.bundled {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(Art.big(p.art)?.cgImage, p.art).width, 1000, p.art)
        }
        Art.leaveUniverse()
    }

    /// 有地图的包：走的、游的家门口要有地方可去（青蛙待在荷叶上，不算）。
    func testAnimalsCanLeaveHome() throws {
        for pack in WorldPack.bundled() {
            guard let nav = pack.nav else { continue }
            for a in pack.elements where a.kind == .actor && ["walk", "swim", "float"].contains(a.behavior ?? "") {
                let home = try XCTUnwrap(a.home), grid = a.behavior == "walk" ? nav.land : nav.water
                let spot = SIMD2<Float>(home[0], home[2])
                XCTAssertGreaterThan(grid.clearance(spot), 0, "\(pack.id) \(a.id) 的家在障碍里")
                XCTAssertGreaterThan(grid.reachable(from: spot, radius: 0.15).count, 100, "\(pack.id) \(a.id) 走不出去")
            }
        }
    }

    func testRainbowKingdomPack() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "rainbow" }, "彩虹王国内容包读不出来")
        XCTAssertEqual(pack.level, 3)
        XCTAssertEqual(pack.gems.count, 10, "小任务用 10 颗魔法宝石")
        let rainbow = try XCTUnwrap(pack.element("rainbow").flatMap { pack.sheet(for: $0) })
        XCTAssertEqual(rainbow.bands.count, 7, "彩虹七条色带")
        let quest = Quest.challenge(world: pack, book: LanguageBook(file: nil))
        XCTAssertEqual(Set(quest.questions.map(\.word)), Set(pack.heroes.compactMap(\.word)), "门考的是她涂活的主角")
        XCTAssertEqual(WorldPack.bundled().prefix(3).map(\.id), ["castle", "toyroom", "rainbow"], "按阶梯排序")
    }

    func testWorldLoadsInRealityKit() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "这台云端 Mac 的模拟器不能跑 RealityKit，跳过 3D 加载")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let store = ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("pack-\(UUID().uuidString)"))
        let world = World3D(pack: pack, store: store)
        try await world.load()
        XCTAssertEqual(world.entities.count, pack.elements.count, "每个元素都要在场景里找到实体")
    }
}

/// 读像素用：RGBA 预乘，原点在左上。
struct RGBA {
    let data: [UInt8]
    let width, height: Int

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        width = w
        height = h
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        data = bytes
    }

    func alpha(x: Int, y: Int) -> Int { Int(data[(y * width + x) * 4 + 3]) }
}
