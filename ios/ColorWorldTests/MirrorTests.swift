import XCTest
@testable import ColorWorld

/// 照镜子：点到的是哪里、轮到问什么、怎么说、她涂成了什么颜色。不加载模型，不用 GPU。
final class MirrorTests: XCTestCase {
    private func part(_ word: String, _ name: String, _ zh: String, _ regions: [Int], _ spots: [[Double]]) -> Looks.Part {
        Looks.Part(word: word, name: name, count: spots.count > 1 ? spots.count : nil, zh: zh, regions: regions, spots: spots)
    }
    private lazy var ears = part("ear", "耳朵", "两只耳朵", [2, 7], [[100, 50, 30], [200, 50, 30]])
    private lazy var head = part("head", "头", "一个头", [4], [[150, 150, 80]])
    private lazy var nose = part("nose", "鼻子", "一个鼻子", [], [[150, 160, 20]])
    private lazy var feet = part("foot", "脚", "两只脚", [5], [[120, 300, 30], [180, 300, 30]])
    private let pink = PaintChat.Tint(en: "pink", zh: "粉色")

    @MainActor
    func testTheMirrorAndItsGuests() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.mirror != nil })
        XCTAssertNil(try XCTUnwrap(pack.mirror).mistake)
        let guests = pack.elements.filter { $0.kind == .actor && $0.behavior == "walk" }
        XCTAssertFalse(guests.isEmpty)
        for guest in guests {
            let parts = Looks.parts(of: guest), sheet = try XCTUnwrap(pack.sheet(for: guest))
            XCTAssertGreaterThan(parts.count, Looks.asks, guest.id)
            // 每一处点它的正中间，说的就是它
            for one in parts {
                for (k, place) in one.places.enumerated() {
                    XCTAssertEqual(Looks.touch(place.at, region: sheet.region(at: place.at), parts: parts), Looks.Touch(part: one, spot: k), "\(guest.id) 的 \(one.word) \(k)")
                }
            }
        }
    }

    func testSmallPartsComeFirst() {
        let all = [ears, head, nose]
        XCTAssertEqual(Looks.touch(CGPoint(x: 155, y: 165), region: 4, parts: all), Looks.Touch(part: nose, spot: 0))
        XCTAssertEqual(Looks.touch(CGPoint(x: 100, y: 120), region: 4, parts: all), Looks.Touch(part: head, spot: 0))
        XCTAssertEqual(Looks.touch(CGPoint(x: 190, y: 60), region: 7, parts: all), Looks.Touch(part: ears, spot: 1))
        XCTAssertNil(Looks.touch(CGPoint(x: 400, y: 400), region: 9, parts: all))
        XCTAssertNil(Looks.touch(CGPoint(x: 400, y: 400), region: nil, parts: all))
    }

    func testAsksEachPartOnce() {
        var asked: Set<String> = [], kinds: [String] = []
        for round in 0..<10 {
            guard let ask = Looks.next([ears, head, nose, feet], asked: asked, round: round) else { break }
            XCTAssertTrue(asked.insert(ask.part.word).inserted)
            if case .count = ask { kinds.append("count") } else { kinds.append("find") }
        }
        XCTAssertEqual(asked.count, 4)
        XCTAssertEqual(kinds, ["count", "find", "count", "find"])
        XCTAssertNil(Looks.next([], asked: [], round: 0))
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Looks.question(.count(feet)).en, "How many feet does it have?")
        XCTAssertEqual(Looks.question(.count(ears)).zh, "它有几只耳朵呀？")
        XCTAssertEqual(Looks.question(.find(nose)).en, "Where's its nose?")
        XCTAssertEqual(Looks.tell(ears, tint: pink).en, "It has two pink ears!")
        XCTAssertEqual(Looks.tell(ears, tint: pink).zh, "它有两只粉色的耳朵！")
        XCTAssertEqual(Looks.tell(nose, tint: nil).en, "It has a nose!")
        XCTAssertEqual(Looks.tell(head, tint: PaintChat.Tint(en: "orange", zh: "橙色")).en, "It has an orange head!")
        XCTAssertEqual(Looks.number(2), "Two!")
    }

    func testColorOnlyWhenItIsMostlyOne() {
        let palette = [(hex: "#ff3b30", en: "red"), (hex: "#5ac8fa", en: "blue"), (hex: "#0a84ff", en: "blue"), (hex: "#ffffff", en: "white")]
        let red = SIMD3(250, 62, 50), sky = SIMD3(90, 200, 250), blue = SIMD3(10, 132, 255), white = SIMD3(255, 255, 255)
        XCTAssertEqual(Looks.color(of: Array(repeating: red, count: 8) + [white, white], in: palette), "#ff3b30")
        XCTAssertEqual(Looks.color(of: Array(repeating: sky, count: 3) + Array(repeating: blue, count: 5), in: palette), "#0a84ff", "深浅两种蓝都算蓝")
        XCTAssertNil(Looks.color(of: Array(repeating: red, count: 5) + Array(repeating: blue, count: 5), in: palette))
        XCTAssertNil(Looks.color(of: Array(repeating: white, count: 9), in: palette))
        XCTAssertNil(Looks.color(of: [], in: palette))
    }
}
