import Foundation

/// 自动收音时，只看响度判断：她开口了没有、说完了没有。不碰麦克风，可以单独测试。
/// 孩子想得慢，句子中间会停，所以宁可多等一会儿；一直响着的（电视、风扇）慢慢当成背景，不会永远听下去。
struct BuddyGate {
    /// paused：停了一下，也许说完了；resumed：又接着说了。
    enum Event { case none, began, paused, resumed, ended }

    /// 刚打开的一小会儿不算：屋里可能还有它自己的回声。
    static let grace = 0.25
    /// 连着响这么久才算开口，关门、碰一下桌子不算。
    static let need = 0.2
    /// 停这么久算说完；才说了一点点的，多等一会儿。
    static let pause = 1.6, longPause = 2.4, little = 0.7
    /// 停这么久，就先把听到的认出来。
    static let think = 0.8
    /// 一句最多这么长。
    static let longest = 15.0
    /// 比这还轻的都不算说话。
    static let least: Float = 0.004

    /// 背景有多响。下一次打开时接着用。
    private(set) var floor: Float
    /// 打开了多久；开口以后多久；其中真的有声音的多久；最响多少。
    private(set) var time = 0.0, length = 0.0, spoken = 0.0
    private(set) var peak: Float = 0
    private(set) var isTalking = false
    private var run = 0.0, hush = 0.0, isPaused = false

    init(floor: Float = 0.002) { self.floor = floor }

    mutating func hear(_ loud: Float, _ seconds: Double) -> Event {
        time += seconds
        guard time > Self.grace else { return .none }
        peak = max(peak, loud)
        let isVoice = loud > max(Self.least, floor * (isTalking ? 2 : 3))
        // 安静下来马上跟着变轻；响着的时候只慢慢往上，不会把她的话当成背景
        let speed: Double = loud < floor ? 3 : isVoice ? 0.08 : 1
        floor += (loud - floor) * Float(min(1, seconds * speed))
        guard isTalking else {
            run = isVoice ? run + seconds : max(0, run - seconds)
            guard run >= Self.need else { return .none }
            isTalking = true
            spoken = run
            length = run
            return .began
        }
        length += seconds
        if isVoice {
            spoken += seconds
            hush = 0
        } else {
            hush += seconds
        }
        if isTooLong || hush >= (spoken < Self.little ? Self.longPause : Self.pause) { return .ended }
        guard isPaused != (hush >= Self.think) else { return .none }
        isPaused.toggle()
        return isPaused ? .paused : .resumed
    }

    var isTooLong: Bool { length >= Self.longest }

    /// 记进听写记录的，只有时间和响度。
    var brief: String { String(format: "等了 %.1f 秒，说了 %.1f 秒（有声音 %.1f 秒），最响 %.4f，背景 %.4f", max(0, time - length), length, spoken, peak, floor) }
}
