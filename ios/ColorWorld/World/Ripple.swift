import CoreGraphics
import simd

/// 颜色从她下笔的地方一圈圈晕开，走到哪了。和 RippleMath.h 一样，改了要一起改；这一份给天空的小图和测试用。
struct Ripple: Equatable {
    /// 一共几步，每步几秒。
    static let steps = 10, stepTime: Float = 0.078

    /// 中心在纸上哪里，0 到 1，从左上角数。
    let center: SIMD2<Float>
    /// 走到第几步，中间的小数是两步之间。
    var turn: Float = 0

    /// point 是第一笔在纸上的位置；没有就从正中间开始。
    init(from point: CGPoint?) {
        center = point.map { SIMD2(Float($0.x / Paper.size.width), Float($0.y / Paper.size.height)) } ?? [0.5, 0.5]
    }

    /// 全是新的了，旧的那张可以放掉。
    var isOver: Bool { turn >= Float(Self.steps) }
    /// 放掉旧的以后再多留两步才归零：万一材质晚一帧才变，看到的也还是新的，不会闪一下旧的。
    var isDone: Bool { turn >= Float(Self.steps) + 2 }
    /// 告诉着色器的三个数。
    var told: SIMD3<Float> { SIMD3(center.x, center.y, min(turn, Float(Self.steps))) }

    mutating func step(_ dt: Float) { turn += dt / Self.stepTime }

    /// 纸上这一点，新画占几成。
    func share(at p: SIMD2<Float>) -> Float {
        let page = SIMD2<Float>(4, 3), far = simd_length(simd_max(center, 1 - center) * page), d = simd_length((p - center) * page) / far
        let n = min(turn, Float(Self.steps)).rounded(.down), k = Ease.smooth(min(turn, Float(Self.steps)) - n)
        let a = Self.left(d, n), b = Self.left(d, n + 1)
        return 1 - (a + (b - a) * k)
    }

    private static func reach(_ n: Float) -> Float { 1 - (1 - n / 10) * (1 - n / 10) }
    private static func edge(_ x: Float) -> Float { Ease.smooth((x + 0.0015) / 0.003) }
    private static func left(_ d: Float, _ n: Float) -> Float {
        if n < 0.5 { return 1 }
        if n > 9.5 { return 0 }
        var left = 1 - edge(reach(n) - d)
        for k in 1...Int(n) { left *= 1 - 0.45 * edge(reach(Float(k)) * 1.1 - d) }
        return left
    }
}
