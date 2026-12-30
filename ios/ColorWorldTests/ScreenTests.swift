import XCTest
@testable import ColorWorld

/// 手机和平板各按多大画：iPad 和以前一样，手机上按钮点得准、画板摆得下。
final class ScreenTests: XCTestCase {
    /// iOS 26 能装的手机：宽、高、横着时左右安全区。
    private let phones: [(String, CGFloat, CGFloat, CGFloat)] = [
        ("SE", 667, 375, 0), ("12 mini", 812, 375, 50), ("11", 896, 414, 48), ("15", 852, 393, 59), ("17", 874, 402, 62), ("17 Pro Max", 956, 440, 62),
    ]

    func testPadIsUnchanged() {
        for (w, h) in [(1194, 834), (1180, 820), (1024, 768), (1376, 1032)] as [(CGFloat, CGFloat)] {
            let s = Screen(size: CGSize(width: w, height: h), inset: 0, isPhone: false), u = min(w / 1194, h / 834)
            XCTAssertEqual([s.unit, s.map, s.board], [u, u, u])
            XCTAssertEqual(s.side, 0)
        }
    }

    func testPhoneButtonsAreBigEnough() {
        for (name, w, h, inset) in phones {
            let s = Screen(size: CGSize(width: w, height: h), inset: inset, isPhone: true)
            XCTAssertGreaterThanOrEqual(Style.secondary * s.unit, 40, name)
            XCTAssertGreaterThanOrEqual(82 * s.board, 44, "\(name) 的颜色")
            XCTAssertGreaterThanOrEqual(80 * s.board, 44, "\(name) 的工具")
        }
    }

    func testPhoneBoardFits() {
        for (name, w, h, inset) in phones {
            let s = Screen(size: CGSize(width: w, height: h), inset: inset, isPhone: true)
            // 颜色：7 排圆、一排换盒子、上下留白
            XCTAssertLessThanOrEqual((7 * 82 + 58 + 20 + 28) * s.board, h + 0.5, name)
            // 左边：返回和撤销、五样工具加粗细、预览和画好了
            XCTAssertLessThanOrEqual((80 + (3 * 84 + 84 + 6 + 16) + 96 + 2 * 14 + 28) * s.board, h, name)
            let edge = s.side + Style.margin * s.unit
            XCTAssertGreaterThanOrEqual(edge, inset, "\(name) 不躲灵动岛")
            let paper = min(w - 2 * edge - 404 * s.board, (h - 28 * s.board) * 4 / 3)
            XCTAssertGreaterThan(paper * 3 / 4, h * 0.75, "\(name) 的纸太小")
        }
    }
}
