import XCTest
@testable import ColorWorld

/// 小动物许愿时画的东西：食物画纸，和把画鼓成立体。不用 GPU。
@MainActor
final class WishFoodTests: XCTestCase {
    private let columns = Puff.columns, rows = Puff.rows

    private func mask(_ isInside: (Int, Int) -> Bool) -> [Float] {
        (0..<columns * rows).map { isInside($0 % columns, $0 / columns) ? 1 : 0 }
    }

    // MARK: 内容

    /// 内容文件打包进来了，每样都齐全：读不出来时别的测试一样都不查，也会算过。
    func testContentIsBundled() {
        let content = WishContent.bundled
        XCTAssertGreaterThanOrEqual(content.foods.count, 6)
        XCTAssertEqual(Set(content.foods.map(\.word)).count, content.foods.count, "词重复")
        for food in content.foods {
            XCTAssertFalse(food.word.isEmpty || food.zh.isEmpty || food.parts.isEmpty, food.word)
        }
        XCTAssertGreaterThanOrEqual(content.colors.count, 2)
        for color in content.colors { XCTAssertTrue(PaintColor.all.contains { $0.en == color }, "没有这个颜色：\(color)") }
    }

    // MARK: 画纸

    func testEveryPartCanBeTapped() {
        for food in Food.all {
            let labels = food.labels()
            XCTAssertEqual(labels.first, 1, food.word + "：纸角是外面")
            var area = [Int](repeating: 0, count: food.parts.count + 2)
            for label in labels { area[Int(label)] += 1 }
            for part in 2..<area.count { XCTAssertGreaterThan(area[part], 6000, "\(food.word) 第 \(part) 块太小，点不中") }
        }
    }

    func testFoodSheetsFillPartByPart() throws {
        for food in Food.all {
            let sheet = try XCTUnwrap(Food.sheet(food))
            XCTAssertFalse(sheet.brushOnly)
            XCTAssertEqual(sheet.inside.count, food.parts.count, food.word)
            let engine = PaperEngine(artID: "t", sheet: sheet), points = sheet.points()
            for region in sheet.inside {
                XCTAssertTrue(engine.fill(at: try XCTUnwrap(points[region])), "\(food.word) 第 \(region) 块填不上")
            }
            XCTAssertEqual(engine.fills.count, food.parts.count, food.word)
            XCTAssertFalse(engine.fill(at: CGPoint(x: 5, y: 5)), "纸角是外面")
            let lines = try XCTUnwrap(RGBA(sheet.art.lines))
            XCTAssertEqual(lines.alpha(x: 5, y: 5), 0)
            XCTAssertGreaterThan(lines.data.lazy.filter { $0 > 0 }.count, 1000, food.word + " 没有线")
        }
    }

    func testBlankPageTakesStrokesAnywhere() throws {
        let sheet = try XCTUnwrap(Food.sheet(nil))
        XCTAssertTrue(sheet.brushOnly)
        let engine = PaperEngine(artID: "t", sheet: sheet)
        engine.tool = .pen
        XCTAssertNil(Toy.mask(of: engine).flatMap { Puff.make(mask: $0, size: 0.6) }, "什么都没画")
        // 在最左上角轻轻点一下也要变成东西
        engine.size = 12
        engine.begin(at: CGPoint(x: 3, y: 3))
        engine.end()
        XCTAssertNotNil(Puff.make(mask: try XCTUnwrap(Toy.mask(of: engine)), size: 0.6))
    }

    /// 图片不能上下颠倒：苹果的叶子在上面。
    func testMaskIsUpright() throws {
        let engine = PaperEngine(artID: "t", sheet: try XCTUnwrap(Food.sheet(Food.find("apple"))))
        let mask = try XCTUnwrap(Toy.mask(of: engine))
        func isOn(_ x: Int, _ y: Int) -> Bool { mask[y / 8 * columns + x / 8] > 0.5 }
        XCTAssertTrue(isOn(1000, 220), "叶子")
        XCTAssertTrue(isOn(800, 700), "果子")
        XCTAssertFalse(isOn(1000, 1150))
    }

    func testCurvesAndEllipses() {
        let curve = Food.outline("M0 0C0 100 100 100 100 0Z")
        XCTAssertEqual(curve.first, SIMD2(0, 0))
        XCTAssertEqual(curve.last?.x ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(curve.map(\.y).max() ?? 0, 75, accuracy: 0.1)
        let ellipse = Food.outline("E 50 60 10 20")
        XCTAssertEqual(ellipse.map(\.x).max() ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(ellipse.map(\.y).min() ?? 0, 40, accuracy: 0.001)
    }

    // MARK: 鼓起来

    func testHolesAreFilledButOpenBaysAreNot() {
        let ring = mask { x, y in max(abs(x - 100), abs(y - 75)) == 20 }
        XCTAssertEqual(Puff.fillHoles(ring)[75 * columns + 100], 1)
        XCTAssertEqual(Puff.fillHoles(ring)[75 * columns + 50], 0)
        let open = mask { x, y in max(abs(x - 100), abs(y - 75)) == 20 && !(x == 120 && abs(y - 75) < 4) }
        XCTAssertEqual(Puff.fillHoles(open)[75 * columns + 100], 0)
    }

    func testDiscPuffsIntoABall() throws {
        let disc = mask { x, y in (x - 100) * (x - 100) + (y - 75) * (y - 75) <= 40 * 40 }
        let puff = try XCTUnwrap(Puff.make(mask: disc, size: 0.6))
        check(puff, "圆")
        XCTAssertEqual(puff.height, 0.6, accuracy: 0.02)
        XCTAssertEqual(puff.positions.map(\.x).max() ?? 0, 0.3, accuracy: 0.02)
        let thick = puff.positions.map(\.z).max() ?? 0
        XCTAssertGreaterThan(thick, 0.12)
        XCTAssertLessThan(thick, 0.33)
    }

    /// 侧面是她涂的颜色，不是被拉宽的黑线，也不是纸的白。两块相接的地方（香蕉和它的把）里面的线正好碰到边，躲不开，所以不要求全部。
    func testSidesTakeThePaintNotTheOutline() throws {
        for food in Food.all {
            let sheet = try XCTUnwrap(Food.sheet(food)), engine = PaperEngine(artID: "t", sheet: sheet)
            engine.color = "#ff3b30"
            for (region, point) in sheet.points() where sheet.inside.contains(region) { engine.fill(at: point) }
            let puff = try XCTUnwrap(Puff.make(mask: try XCTUnwrap(Toy.mask(of: engine)), size: 0.6, skip: Toy.skip(sheet)))
            check(puff, food.word)
            let image = try XCTUnwrap(RGBA(try XCTUnwrap(engine.textureImage(scale: 1))))
            let rim = puff.positions.indices.filter { puff.positions[$0].z == 0 }
            let red = rim.filter { i in
                let x = min(Int(puff.uvs[i].x * Float(image.width)), image.width - 1), y = min(Int((1 - puff.uvs[i].y) * Float(image.height)), image.height - 1)
                let at = (y * image.width + x) * 4
                return image.data[at] > 200 && image.data[at + 1] < 120
            }
            XCTAssertGreaterThan(Double(red.count), Double(rim.count) * 0.85, food.word + "：侧面露出黑线或白边")
        }
    }

    func testAnyMarkBecomesSomething() throws {
        XCTAssertNil(Puff.make(mask: mask { _, _ in false }, size: 0.6))
        for (x, y) in [(100, 75), (0, 0), (columns - 1, rows - 1)] {
            let puff = try XCTUnwrap(Puff.make(mask: mask { $0 == x && $1 == y }, size: 0.6), "\(x),\(y)")
            check(puff, "点 \(x),\(y)")
            XCTAssertLessThan(puff.height, 0.1, "一个小点变成小球，不是大球")
        }
        XCTAssertNotNil(Puff.make(mask: mask { $0 == 9 && $1 == 9 }.map { $0 * 0.2 }, size: 0.6), "很淡的点")
        check(try XCTUnwrap(Puff.make(mask: mask { _, _ in true }, size: 0.6)), "整张纸")
    }

    /// 点都是正常的数、站在地上、画是正的、三角形朝外（合起来体积是正的）。
    private func check(_ puff: Puff, _ name: String) {
        XCTAssertEqual(puff.positions.count, puff.uvs.count, name)
        XCTAssertEqual(puff.positions.count, puff.normals.count, name)
        XCTAssertTrue(puff.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, name)
        XCTAssertTrue(puff.normals.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, name)
        XCTAssertTrue(puff.uvs.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 }, name)
        XCTAssertTrue(puff.indices.allSatisfy { Int($0) < puff.positions.count }, name)
        XCTAssertEqual(puff.positions.map(\.y).min() ?? 1, 0, accuracy: 1e-5, name)
        let top = puff.positions.indices.max { puff.positions[$0].y < puff.positions[$1].y } ?? 0
        let bottom = puff.positions.indices.min { puff.positions[$0].y < puff.positions[$1].y } ?? 0
        XCTAssertGreaterThan(puff.uvs[top].y, puff.uvs[bottom].y, name + "：画倒了")
        var volume: Float = 0
        for t in stride(from: 0, to: puff.indices.count, by: 3) {
            let a = puff.positions[Int(puff.indices[t])], b = puff.positions[Int(puff.indices[t + 1])], c = puff.positions[Int(puff.indices[t + 2])]
            volume += (a * Puff.cross(b, c)).sum() / 6
        }
        XCTAssertGreaterThan(volume, 0, name + "：里外翻了")
        let front = puff.positions.indices.max { puff.positions[$0].z < puff.positions[$1].z } ?? 0
        XCTAssertGreaterThan(puff.normals[front].z, 0.5, name + "：正面没朝前")
    }
}
