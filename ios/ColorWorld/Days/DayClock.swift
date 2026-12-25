import Foundation

/// 几点天亮、几点天黑。只有纯计算。用 iPad 自己的钟，不查天气和位置，哪天都一样，孩子好记。
struct DayClock: Decodable, Equatable {
    /// 天亮、天黑各从几点到几点；几点全黑。
    let dawn: [Double], dusk: [Double]
    let dark: Double

    /// 天色：夜里几成、晚霞（朝霞）几成，都是 0 到 1。
    struct Look: Equatable {
        var night = 0.0, glow = 0.0
        static let day = Look()

        /// 往 to 那边走一小步，每秒最多走 rate。看不出跳。
        func step(to: Look, rate: Double, dt: Double) -> Look {
            func near(_ a: Double, _ b: Double) -> Double { a + min(max(b - a, -rate * dt), rate * dt) }
            return Look(night: near(night, to.night), glow: near(glow, to.glow))
        }
    }

    /// hour：0 到 24，带小数。
    func look(at hour: Double) -> Look {
        guard dawn.count == 2, dusk.count == 2, dawn[0] < dawn[1], dawn[1] <= dusk[0], dusk[0] < dusk[1], dusk[1] < dark else { return .day }
        func ease(_ from: Double, _ to: Double) -> Double {
            let k = min(max((hour - from) / (to - from), 0), 1)
            return k * k * (3 - 2 * k)
        }
        if hour < dawn[1] {
            return Look(night: 1 - ease(dawn[0], dawn[1]), glow: hour > dawn[0] ? sin((hour - dawn[0]) / (dawn[1] - dawn[0]) * .pi) * 0.7 : 0)
        }
        let first = 0.4      // 天黑分两段：先有晚霞，暗四成；晚霞退了再黑透
        let peak = dusk[0] + (dusk[1] - dusk[0]) * 0.6
        return Look(night: first * ease(dusk[0], dusk[1]) + (1 - first) * ease(dusk[1], dark), glow: ease(dusk[0], peak) * (1 - ease(dusk[1], dark)))
    }

    static func hour(of date: Date, in calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
    }

    /// 该睡觉了没有：从 bed 点到天亮。bed 是 nil 就是关掉了。
    func isBedtime(_ hour: Double, bed: Double?) -> Bool {
        guard let bed, let morning = dawn.first else { return false }
        return hour >= bed || hour < morning
    }
}
