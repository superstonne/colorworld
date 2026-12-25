import Foundation

/// 一颗魔法宝石的大小怎么变：像挂在弹簧上，冒出来时弹一下，收走时缩回去，点到时鼓一下。
/// 只记现在多大、多快，所以正在缩回去时又要出来，也从现在的样子接着动，不会跳。和界面无关，可以单独测试。
struct GemMotion {
    /// 弹簧多硬、多快停下来；一圈转多久（秒）。
    private static let pull: Float = 170, drag: Float = 14, spin: Float = 0.9

    /// 现在几倍大，1 是原来的大小。
    private(set) var size: Float = 0
    private(set) var isOut = false
    private var speed: Float = 0
    private var delay: Float = 0
    private var turning: Float?

    /// 转到第几圈（弧度）。
    var angle: Float {
        guard let turning else { return 0 }
        let k = min(turning / Self.spin, 1)
        return k * k * (3 - 2 * k) * 2 * .pi
    }
    /// 收完了，可以藏起来。
    var isGone: Bool { !isOut && size <= 0.02 }

    /// after：等几秒再冒出来，一颗接一颗。
    mutating func show(after seconds: Float = 0) {
        guard !isOut else { return }
        isOut = true
        guard size <= 0.02 else { return }
        size = 0
        speed = 0
        turning = nil
        delay = seconds
    }

    mutating func hide() {
        isOut = false
        delay = 0
    }

    /// 答对了、要她注意：鼓一下，转一圈。正在转就不重来。
    mutating func cheer() {
        guard isOut, delay <= 0 else { return }
        speed = max(speed, 4)
        if turning == nil { turning = 0 }
    }

    /// 点到了：轻轻按一下再弹回来。
    mutating func press() {
        guard isOut, delay <= 0 else { return }
        speed = min(speed, -2.4)
    }

    /// 减弱动态效果：直接到位。
    mutating func settle() {
        size = isOut ? 1 : 0
        speed = 0
        delay = 0
        turning = nil
    }

    mutating func step(_ dt: Float) {
        if delay > 0 {
            delay -= dt
            return
        }
        if let now = turning { turning = now + dt < Self.spin ? now + dt : nil }
        let goal: Float = isOut ? 1 : 0
        // 掉帧时分几小步算，弹簧才不会越弹越大
        var left = min(dt, 0.1)
        while left > 0 {
            let h = min(left, 1.0 / 120)
            speed += ((goal - size) * Self.pull - speed * Self.drag) * h
            size = max(size + speed * h, 0)
            left -= h
        }
    }
}
