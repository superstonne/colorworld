import Foundation

/// 小动物会要什么：吃的（词、中文、画纸上的形状）和颜色。在 Resources/wishes.json 里，加一样吃的只改那里，不改代码。
struct WishContent: Decodable {
    let foods: [Food]
    let colors: [String]

    static let bundled: WishContent = {
        guard let url = Bundle.main.url(forResource: "wishes", withExtension: "json") else { return WishContent(foods: [], colors: []) }
        do { return try JSONDecoder().decode(WishContent.self, from: Data(contentsOf: url)) } catch {
            print("许愿的内容读不出来：\(error)")
            return WishContent(foods: [], colors: [])
        }
    }()
}

/// 小动物会想吃的东西。线稿和色块都由几块形状叠起来，后面的盖住前面的；和界面无关，可以单独测试。
/// 坐标是 1600×1200 的画纸，原点在左上角，形状和浏览器试玩版 playground/src/food.js 一致。
struct Food: Decodable {
    let word: String
    let zh: String
    /// 每块一条封闭的线：M 起点、L 直线、C 三次曲线、Q 二次曲线、Z 收口，E cx cy rx ry 是椭圆。都是绝对坐标。
    let parts: [String]
    /// 吃完了说什么；没写就说好吃。
    var taste: Taste?

    struct Taste: Decodable {
        let en: String
        let zh: String
    }

    static let width = 1600, height = 1200

    static func find(_ word: String) -> Food? { all.first { $0.word == word } }
    static var all: [Food] { WishContent.bundled.foods }

    // MARK: 形状

    /// 一块形状的轮廓，曲线已经切成很短的直线。写错了就到写错的地方为止。
    static func outline(_ path: String) -> [SIMD2<Double>] {
        var tokens = Tokens(path)
        var points: [SIMD2<Double>] = []
        while let command = tokens.command() {
            switch command {
            case "M", "L":
                guard let p = tokens.point() else { return points }
                points.append(p)
            case "C":
                guard let a = points.last, let b = tokens.point(), let c = tokens.point(), let d = tokens.point() else { return points }
                points += curve { t in
                    let s = 1 - t
                    let start = a * (s * s * s) + b * (3 * s * s * t)
                    return start + c * (3 * s * t * t) + d * (t * t * t)
                }
            case "Q":
                guard let a = points.last, let b = tokens.point(), let c = tokens.point() else { return points }
                points += curve { t in
                    let s = 1 - t
                    return a * (s * s) + b * (2 * s * t) + c * (t * t)
                }
            case "E":
                guard let center = tokens.point(), let radius = tokens.point() else { return points }
                points += (0..<96).map { k in
                    let angle = Double(k) / 96 * 2 * Double.pi
                    return center + radius * SIMD2<Double>(cos(angle), sin(angle))
                }
            default:
                break       // Z：填色和描线时都会自己收口
            }
        }
        return points
    }

    private static func curve(_ at: (Double) -> SIMD2<Double>) -> [SIMD2<Double>] { (1...32).map { at(Double($0) / 32) } }

    private struct Tokens {
        private var rest: Substring
        init(_ s: String) { rest = s[...] }

        mutating func command() -> Character? {
            while let c = rest.first {
                rest.removeFirst()
                if c.isLetter { return c }
            }
            return nil
        }

        mutating func point() -> SIMD2<Double>? {
            guard let x = number(), let y = number() else { return nil }
            return SIMD2(x, y)
        }

        private mutating func number() -> Double? {
            rest = rest.drop { $0 == " " || $0 == "," }
            let digits = rest.prefix { $0.isNumber || $0 == "." || $0 == "-" }
            rest = rest.dropFirst(digits.count)
            return Double(digits)
        }
    }

    /// 每个像素属于哪一块：外面是 1，形状从 2 起，后面的盖住前面的。
    func labels() -> [UInt16] {
        var labels = [UInt16](repeating: 1, count: Self.width * Self.height)
        for (k, part) in parts.enumerated() { Self.fill(Self.outline(part), with: UInt16(k + 2), into: &labels) }
        return labels
    }

    /// 一行一行地填。线自己绕过来重叠的地方也算里面。
    private static func fill(_ shape: [SIMD2<Double>], with value: UInt16, into labels: inout [UInt16]) {
        guard shape.count > 2, let low = shape.map(\.y).min(), let high = shape.map(\.y).max() else { return }
        let first = max(0, Int(low)), last = min(height - 1, Int(high))
        guard first <= last else { return }
        for row in first...last {
            let y = Double(row) + 0.5
            var hits: [(x: Double, turn: Int)] = []
            for i in shape.indices {
                let a = shape[i], b = shape[(i + 1) % shape.count]
                guard (a.y <= y) != (b.y <= y) else { continue }
                hits.append((a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y), a.y < b.y ? 1 : -1))
            }
            hits.sort { $0.x < $1.x }
            var winding = 0
            for (k, hit) in hits.enumerated() {
                winding += hit.turn
                guard winding != 0, k + 1 < hits.count else { continue }
                let from = max(0, Int((hit.x - 0.5).rounded(.up))), to = min(width - 1, Int((hits[k + 1].x - 0.5).rounded(.down)))
                guard from <= to else { continue }
                for x in from...to { labels[row * width + x] = value }
            }
        }
    }
}
