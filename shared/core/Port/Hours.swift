import Foundation

/// 现在天有多黑，和 iPad 的 Days/DayLight.swift 同一套规则：跟着设备的钟一点一点变，从来不跳。
/// 几点由 Kotlin 每隔一会儿说一次，家长定的几样也从那边来；都是整个 App 一份，换世界不丢。
@MainActor
final class Hours {
    enum Preview: Int32 { case now, dusk, night }

    /// 几点了，0 到 24。家长选了一直白天、自动试玩时，isDay 是 true。
    static var hour = 12.0, isDay = false
    /// 几点以后小动物开始困；0 是关掉，负数是用内容里写的。
    static var bed = -1.0
    static var preview = Preview.now

    /// 交给 Kotlin 几个数：夜里几成、晚霞几成。
    static let width = 2
    /// 从白天到全黑最快走几秒的倒数。
    private static let rate = 0.25

    private let clock = DayContent.bundled?.clock
    private(set) var look = DayClock.Look.day

    /// 刚打开世界，直接就是现在的天色。
    init() { look = goal }

    private var goal: DayClock.Look {
        guard let clock else { return .day }
        switch Self.preview {
        case .dusk: return DayClock.Look(night: 0.3, glow: 1)
        case .night: return DayClock.Look(night: 1, glow: 0)
        case .now: return Self.isDay ? .day : clock.look(at: Self.hour)
        }
    }

    /// 该睡觉了。
    var isBedtime: Bool {
        if Self.preview == .night { return true }
        let bed = Self.bed < 0 ? DayContent.bundled?.bedtime.hour ?? 20 : Self.bed
        guard Self.preview == .now, !Self.isDay, bed > 0 else { return false }
        return clock?.isBedtime(Self.hour, bed: bed) ?? false
    }

    func step(_ dt: Float) -> [Float] {
        look = look.step(to: goal, rate: Self.rate, dt: Double(dt))
        return [Float(look.night), Float(look.glow)]
    }
}
