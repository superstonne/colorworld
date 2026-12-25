import Foundation
import SwiftUI

/// 现在天有多黑。跟着 iPad 的钟，一点一点变，从来不跳：开灯关灯、家长点预览、早上醒来，都是慢慢过去的。
@MainActor
final class DayLight: ObservableObject {
    enum Mode: String { case auto, day }
    /// 家长先看看某个时候的样子，不存。
    enum Preview: String, CaseIterable { case now, dusk, night }

    @Published var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "dayMode") ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "dayMode") }
    }
    @Published var preview = Preview.now
    /// 几点以后小动物开始困；0 是关掉。
    @Published var bed: Double {
        didSet { UserDefaults.standard.set(bed, forKey: "bedHour") }
    }

    let clock: DayClock?
    private(set) var look = DayClock.Look.day
    /// 夜里几成（0–1），每帧都是平滑的。音乐也看它。
    var night: Float { Float(look.night) }

    /// 从白天到全黑最快走几秒的倒数；给着色器送一次新数最少隔几秒。
    private static let rate = 0.25, beat = 0.05
    /// 启动参数 -dayHour 20.5：演示和截图时当成这个钟点。
    private static let fixed = UserDefaults.standard.object(forKey: "dayHour") == nil ? nil : UserDefaults.standard.double(forKey: "dayHour") as Double?
    private var sent = 0.0

    init(content: DayContent?) {
        clock = content?.clock
        bed = UserDefaults.standard.object(forKey: "bedHour") as? Double ?? content?.bedtime.hour ?? 20
    }

    var hour: Double { Self.fixed ?? DayClock.hour(of: Date()) }

    private var goal: DayClock.Look {
        guard let clock else { return .day }
        switch preview {
        case .dusk: return DayClock.Look(night: 0.3, glow: 1)
        case .night: return DayClock.Look(night: 1, glow: 0)
        case .now: break
        }
        guard mode == .auto, !Demo.isOn || Self.fixed != nil else { return .day }
        return clock.look(at: hour)
    }

    /// 该睡觉了。
    var isBedtime: Bool {
        if preview == .night { return true }
        guard preview == .now, mode == .auto, bed > 0, !Demo.isOn || Self.fixed != nil else { return false }
        return clock?.isBedtime(hour, bed: bed) ?? false
    }

    /// 刚打开世界：幕布还盖着，直接就是现在的天色。
    func settle() {
        look = goal
        LightVolume.shine(night: look.night, glow: look.glow)
    }

    func update(dt: Double) {
        let next = look.step(to: goal, rate: Self.rate, dt: min(dt, 0.1))
        sent += dt
        guard next != look else { return }
        look = next
        guard sent >= Self.beat || next == goal else { return }
        sent = 0
        LightVolume.shine(night: look.night, glow: look.glow)
    }
}
