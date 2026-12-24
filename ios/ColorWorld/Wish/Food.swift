import Foundation

/// 小动物会想吃的东西。线稿和色块都由几块形状叠起来，后面的盖住前面的；和界面无关，可以单独测试。
/// 坐标是 1600×1200 的画纸，原点在左上角，形状和浏览器试玩版 playground/src/food.js 一致。
struct Food {
    let word: String
    let zh: String
    /// 每块一条封闭的线：M 起点、L 直线、C 三次曲线、Q 二次曲线、Z 收口，E cx cy rx ry 是椭圆。都是绝对坐标。
    let parts: [String]

    static let width = 1600, height = 1200

    static func find(_ word: String) -> Food? { all.first { $0.word == word } }

    static let all: [Food] = [
        Food(word: "apple", zh: "苹果", parts: [
            "M800 430C700 330 440 330 400 600C370 850 560 1080 700 1070C750 1068 770 1045 800 1045C830 1045 850 1068 900 1070C1040 1080 1230 850 1200 600C1160 330 900 330 800 430Z",
            "M775 440C770 330 740 250 690 180L750 150C810 230 835 330 830 440Z",
            "M840 300C880 170 1010 120 1130 160C1090 290 960 350 840 300Z",
        ]),
        Food(word: "banana", zh: "香蕉", parts: [
            "M380 330C400 760 700 1010 1130 960C1210 940 1220 880 1170 850C880 830 660 640 560 300C520 240 390 250 380 330Z",
            "M385 320C370 250 380 200 400 150L500 130C510 190 530 240 562 300C510 270 430 280 385 320Z",
            "M1110 963C1200 960 1260 930 1250 880C1240 840 1190 840 1160 850C1205 880 1190 935 1110 963Z",
        ]),
        Food(word: "orange", zh: "橙子", parts: [
            "E 800 690 400 380",
            "M762 340C762 280 748 225 715 180L785 150C822 205 838 270 838 340Z",
            "M845 262C895 145 1040 105 1170 165C1110 290 965 345 845 262Z",
        ]),
        Food(word: "carrot", zh: "胡萝卜", parts: [
            "M740 410C640 300 600 200 640 110C730 150 770 230 780 330C770 220 790 130 840 60C900 140 890 250 850 330C880 240 940 170 1030 150C1040 260 970 340 880 410Z",
            "M560 480C560 360 1040 360 1040 480C1040 700 900 1000 800 1130C700 1000 560 700 560 480Z",
            "M570 590C650 640 740 640 790 610C780 570 660 540 562 540Z",
            "M1005 720C930 760 850 755 815 730C830 690 930 670 1022 672Z",
        ]),
        Food(word: "cake", zh: "蛋糕", parts: [
            "M400 720L1200 720L1200 1060Q1200 1100 1160 1100L440 1100Q400 1100 400 1060Z",
            "M520 460L1080 460L1080 760L520 760Z",
            "M480 440Q480 380 540 380L1060 380Q1120 380 1120 440C1120 560 1020 570 1010 490C990 610 880 610 860 500C840 640 720 630 710 500C690 600 590 600 580 500C560 570 480 550 480 440Z",
            "M360 740Q360 690 420 690L1180 690Q1240 690 1240 740C1240 840 1130 850 1110 770C1090 880 960 880 940 780C920 890 780 890 760 780C740 880 610 880 590 780C570 860 360 850 360 740Z",
            "M765 210L835 210L835 385L765 385Z",
            "M800 60C850 120 860 200 800 205C740 200 750 120 800 60Z",
        ]),
        Food(word: "strawberry", zh: "草莓", parts: [
            "M800 1100C620 1020 400 760 430 540C450 380 640 340 800 400C960 340 1150 380 1170 540C1200 760 980 1020 800 1100Z",
            "M800 440C740 520 660 530 600 500C640 460 640 430 560 400C640 330 720 340 770 370L750 240L850 240L830 370C880 340 960 330 1040 400C960 430 960 460 1000 500C940 530 860 520 800 440Z",
            // 籽画大一点，小手指点得中
            "E 590 690 46 58", "E 800 670 46 58", "E 1010 690 46 58", "E 700 855 46 58", "E 900 855 46 58",
        ]),
    ]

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
