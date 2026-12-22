import SwiftUI

/// 魔法笔的几种样子。
enum MagicKind: String, CaseIterable, Identifiable {
    case rainbow, glitter, heart, flower, star, bead, bubble, paw
    var id: String { rawValue }
    var name: String {
        switch self {
        case .rainbow: return "彩虹笔"
        case .glitter: return "闪光笔"
        case .heart: return "爱心笔"
        case .flower: return "小花笔"
        case .star: return "星星笔"
        case .bead: return "珠子笔"
        case .bubble: return "泡泡笔"
        case .paw: return "脚印笔"
        }
    }
}

/// 一笔魔法笔：先画底线，再沿着路隔一段盖一个花纹。
/// 和“原型/魔法笔试看.html”是同一套画法，调效果先在那边看。
struct MagicPen {
    private struct Stamp {
        let at: CGPoint
        let angle: CGFloat
        let distance: CGFloat
        let index: Int
    }

    private let kind: MagicKind
    private let color: String
    private let size: CGFloat
    /// 花纹的大小。
    private let r: CGFloat
    private let spacing: CGFloat
    /// 花纹晚一点盖，免得被后面的底线压住。
    private let lag: CGFloat
    private let hue: CGFloat
    private var seed: UInt32
    private var distance: CGFloat = 0
    private var nextAt: CGFloat = 0
    private var count = 0
    private var pending: [Stamp] = []

    init(kind: MagicKind, color: String, size: CGFloat, seed: UInt32 = .random(in: 0...UInt32.max)) {
        self.kind = kind
        self.color = color
        self.size = size
        self.seed = seed
        hue = CGFloat(seed % 360)
        let r = size * 0.5 + 6
        self.r = r
        switch kind {
        case .rainbow: spacing = .infinity
        case .glitter: spacing = size * 0.03 + 0.8
        case .heart, .star: spacing = r * 1.95
        case .flower: spacing = r * 1.25
        case .bead: spacing = r * 1.22
        case .bubble: spacing = r * 1.1
        case .paw: spacing = r * 1.5
        }
        switch kind {
        case .glitter: lag = size * 0.62
        case .flower: lag = r * 1.3
        case .bead: lag = r * 0.9
        default: lag = 0
        }
    }

    // MARK: 沿路走

    mutating func segment(in g: CGContext, from: CGPoint, control: CGPoint, to: CGPoint, width: CGFloat) {
        func line(_ lineWidth: CGFloat, _ color: CGColor) {
            g.setLineCap(.round)
            g.setLineWidth(lineWidth)
            g.setStrokeColor(color)
            g.move(to: from)
            g.addQuadCurve(to: to, control: control)
            g.strokePath()
        }
        switch kind {
        case .rainbow:
            let now = (hue + distance * 0.9).truncatingRemainder(dividingBy: 360) / 360
            line(size * width, UIColor(hue: now, saturation: 0.84, brightness: 0.965, alpha: 1).cgColor)
        case .glitter: line(size * width, tint(color, 0))
        case .flower: line(max(3, r * 0.2), tint(Self.green, 0))
        case .bead: line(max(2, r * 0.12), tint("#b9b9c2", 0))
        default: break
        }

        let steps = max(1, Int(hypot(to.x - from.x, to.y - from.y).rounded(.up)))
        var a = from
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps), q = 1 - t
            let b = CGPoint(x: q * q * from.x + 2 * q * t * control.x + t * t * to.x,
                            y: q * q * from.y + 2 * q * t * control.y + t * t * to.y)
            let d = hypot(b.x - a.x, b.y - a.y)
            // 刚落笔还不知道往哪走，先朝上
            let angle = distance + d > 0.5 && d > 0.001 ? atan2(b.y - a.y, b.x - a.x) : -CGFloat.pi / 2
            while nextAt <= distance + d {
                let k = d > 0 ? (nextAt - distance) / d : 0
                let at = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
                pending.append(Stamp(at: at, angle: angle, distance: nextAt, index: count))
                count += 1
                nextAt += spacing
            }
            distance += d
            a = b
        }
        flush(in: g, until: distance - lag)
    }

    /// 抬笔时把还没盖的都盖上。
    mutating func finish(in g: CGContext) { flush(in: g, until: .infinity) }

    private mutating func flush(in g: CGContext, until limit: CGFloat) {
        guard kind != .rainbow else {
            pending = []
            return
        }
        let ready = pending.prefix { $0.distance <= limit }
        pending.removeFirst(ready.count)
        for stamp in ready {
            g.saveGState()
            g.translateBy(x: stamp.at.x, y: stamp.at.y)
            draw(stamp, in: g)
            g.restoreGState()
        }
    }

    // MARK: 花纹

    private static let green = "#34c759"

    private mutating func draw(_ stamp: Stamp, in g: CGContext) {
        let isEven = stamp.index.isMultiple(of: 2)
        switch kind {
        case .rainbow:
            break
        case .glitter:
            glitter(stamp, in: g)
        case .heart:
            g.rotate(by: isEven ? -0.18 : 0.2)
            heart(isEven ? r : r * 0.7, tint(color, isEven ? 0 : 0.45), in: g)
        case .star:
            g.rotate(by: random(-0.45, 0.45))
            star(isEven ? r * 1.08 : r * 0.7, tint(color, isEven ? 0 : 0.45), in: g)
        case .flower:
            if isEven {
                g.rotate(by: random(0, 6))
                let k = r * 0.98, petal = tint(color, stamp.index.isMultiple(of: 4) ? 0 : 0.4)
                for i in 0..<5 {
                    let a = CGFloat(i) * .pi * 0.4
                    dot(cos(a) * k * 0.55, sin(a) * k * 0.55, k * 0.43, petal, in: g)
                }
                dot(0, 0, k * 0.33, tint(color == "#ffd60a" ? "#ff9f0a" : "#ffd60a", 0), in: g)
            } else {
                g.rotate(by: stamp.angle + (stamp.index % 4 == 1 ? 0.9 : -0.9))
                dot(r * 0.42, 0, r * 0.44, tint(Self.green, 0), ry: r * 0.2, in: g)
            }
        case .bead:
            let k = r * 0.6, turn = stamp.index % 3
            let body = [tint(color, 0), tint(color, 0.5), tint("#fff6ea", 0)][turn]
            let rim = [tint(color, -0.18), tint(color, 0.25), tint("#e6d3b8", -0.18)][turn]
            dot(0, 0, k, rim, in: g)
            dot(-k * 0.05, -k * 0.07, k * 0.88, body, in: g)
            dot(-k * 0.32, -k * 0.36, k * 0.24, tint(Paper.white, 0, alpha: 0.9), ry: k * 0.17, turn: -0.7, in: g)
        case .bubble:
            let k = r * random(0.28, 0.78), x = random(-0.75, 0.75) * r, y = random(-0.75, 0.75) * r
            dot(x, y, k, tint(color, 0.7, alpha: 0.6), in: g)
            g.setStrokeColor(tint(color, 0.1))
            g.setLineWidth(max(1.4, k * 0.12))
            g.strokeEllipse(in: CGRect(x: x - k * 0.94, y: y - k * 0.94, width: k * 1.88, height: k * 1.88))
            dot(x - k * 0.36, y - k * 0.38, k * 0.2, tint(Paper.white, 0), ry: k * 0.14, turn: -0.7, in: g)
        case .paw:
            g.rotate(by: stamp.angle + .pi / 2)
            let k = r * 0.62, fill = tint(color, 0)
            g.translateBy(x: (isEven ? -0.5 : 0.5) * r, y: 0) // 左一脚，右一脚
            dot(0, k * 0.32, k * 0.56, fill, ry: k * 0.46, in: g)
            for (x, y, q) in [(-0.68, -0.2, 0.2), (-0.27, -0.62, 0.23), (0.27, -0.62, 0.23), (0.68, -0.2, 0.2)] as [(CGFloat, CGFloat, CGFloat)] {
                dot(x * k, y * k, q * k, fill, ry: q * k * 1.25, in: g)
            }
        }
    }

    /// 亮粉：很多小点，隔一会儿一颗四角的闪光。
    private mutating func glitter(_ stamp: Stamp, in g: CGContext) {
        g.rotate(by: stamp.angle)
        let isBig = stamp.index % (size < 20 ? 13 : 10) == 4
        let across = random(-1, 1) * (isBig ? 0.62 : 0.46), along = random(-0.2, 0.2) * size
        if isBig {
            let k = size * random(0.13, 0.26) + 1.5, center = CGPoint(x: along, y: across * size)
            g.setFillColor(abs(across) > 0.42 ? tint(color, 0.25) : tint(Paper.white, 0)) // 伸到线外面的用彩色，白纸上才看得见
            g.move(to: CGPoint(x: center.x, y: center.y - k))
            for (dx, dy) in [(1, 0), (0, 1), (-1, 0), (0, -1)] as [(CGFloat, CGFloat)] {
                g.addQuadCurve(to: CGPoint(x: center.x + dx * k, y: center.y + dy * k), control: center)
            }
            g.fillPath()
            return
        }
        let tone = random(0, 1), fill: CGColor
        if tone < 0.45 {
            fill = tint(Paper.white, 0, alpha: 0.95)
        } else if tone < 0.75 {
            fill = tint(color, 0.6)
        } else if tone < 0.9 {
            fill = tint(color, -0.22)
        } else {
            fill = tint("#ffe37a", 0)
        }
        let grain = size * random(0.018, 0.046) + 0.5
        dot(along, across * size, grain, fill, in: g)
    }

    private func heart(_ k: CGFloat, _ fill: CGColor, in g: CGContext) {
        g.setFillColor(fill)
        g.move(to: CGPoint(x: 0, y: k * 0.85))
        g.addCurve(to: CGPoint(x: 0, y: -k * 0.38), control1: CGPoint(x: -k * 1.35, y: -k * 0.1),
                   control2: CGPoint(x: -k * 0.75, y: -k * 1.05))
        g.addCurve(to: CGPoint(x: 0, y: k * 0.85), control1: CGPoint(x: k * 0.75, y: -k * 1.05),
                   control2: CGPoint(x: k * 1.35, y: -k * 0.1))
        g.fillPath()
    }

    private func star(_ k: CGFloat, _ fill: CGColor, in g: CGContext) {
        let points = (0..<10).map { i -> CGPoint in
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5, q = (i.isMultiple(of: 2) ? 0.86 : 0.46) * k
            return CGPoint(x: cos(a) * q, y: sin(a) * q)
        }
        g.setFillColor(fill)
        g.setStrokeColor(fill)
        g.setLineJoin(.round)
        g.setLineWidth(k * 0.24)
        g.addLines(between: points)
        g.closePath()
        g.drawPath(using: .fillStroke)
    }

    private func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ fill: CGColor, ry: CGFloat? = nil,
                     turn: CGFloat = 0, in g: CGContext) {
        let ry = ry ?? rx
        g.setFillColor(fill)
        g.saveGState()
        g.translateBy(x: x, y: y)
        if turn != 0 { g.rotate(by: turn) }
        g.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
        g.restoreGState()
    }

    // MARK: 小工具

    private mutating func random(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return low + (high - low) * CGFloat(seed) / 4_294_967_296
    }

    /// amount 大于 0 往白里调，小于 0 往黑里调。
    private func tint(_ hex: String, _ amount: CGFloat, alpha: CGFloat = 1) -> CGColor {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        let target: CGFloat = amount > 0 ? 1 : 0, k = abs(amount)
        func part(_ shift: UInt32) -> CGFloat {
            let old = CGFloat((value >> shift) & 0xff) / 255
            return old + (target - old) * k
        }
        return UIColor(red: part(16), green: part(8), blue: part(0), alpha: alpha).cgColor
    }
}

/// 按钮上的样子：在一小张白纸上真的画一笔。
struct MagicIcon: View {
    let kind: MagicKind
    let color: String
    let size: CGFloat

    var body: some View {
        Canvas { context, canvas in
            context.withCGContext { g in
                g.scaleBy(x: canvas.width / 100, y: canvas.width / 100)
                // 白色画在白纸上看不见，图标里换成浅灰
                var pen = MagicPen(kind: kind, color: color == Paper.white ? "#c7c7cc" : color, size: 22, seed: 5)
                let a = CGPoint(x: 18, y: 64), middle = CGPoint(x: 50, y: 50), b = CGPoint(x: 84, y: 38)
                pen.segment(in: g, from: a, control: CGPoint(x: 36, y: 78), to: middle, width: 1)
                pen.segment(in: g, from: middle, control: CGPoint(x: 64, y: 22), to: b, width: 1)
                pen.finish(in: g)
            }
        }
        .frame(width: size, height: size)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .accessibilityHidden(true)
    }
}
