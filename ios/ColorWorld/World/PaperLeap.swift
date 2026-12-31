import Foundation
import simd

/// 画好的小动物从画纸里跳进岛上：先从纸上鼓起来，蹲一下，跳出去，落到自己的位置。
/// 只管什么时候、在哪、多大，不碰画面；iPad 和安卓用同一份。
///
/// 「纸的坐标」：原点是涂色镜头看着的地方，x 朝右、y 朝上、z 朝着孩子。线稿就是照这个方向画的，
/// 所以立体的它压扁了贴在纸上，和画上的正好对得上。
struct PaperLeap {
    /// 一样东西摆在哪、朝哪、三个方向各多大。
    struct Stand {
        var at: SIMD3<Float>
        var turn: simd_quatf
        var size: SIMD3<Float>
    }

    /// 镜头和屏幕上的那张纸。
    struct View {
        var eye: SIMD3<Float>
        /// 镜头的朝向：它的 x 是屏幕右边，y 是屏幕上边，z 朝着孩子。
        var turn: simd_quatf
        /// 竖直视角的一半（弧度）。
        var halfView: Float
        /// 画面多高；纸的中心离画面正中多远（右、上是正的）；纸多高。都是点。
        var height: Float
        var paper: SIMD2<Float>
        var paperHeight: Float
    }

    // 什么时候（秒）
    /// 画板在淡掉，它贴着纸不动。
    static let swells: Float = 0.3
    /// 鼓好了，蹲下去。
    static let crouches: Float = 0.9
    static let takesOff: Float = 1.15
    static let lands: Float = 2.05
    /// 跳到一半，镜头才跟过去：先看见它越跳越远，跳进岛里。
    static let follows: Float = 1.6

    /// 纸离镜头多远（米）。
    static let away: Float = 1.2
    /// 贴在纸上时有多厚（几成）。
    static let flat: Float = 0.03

    /// 整张纸的高度在世界里是几米（涂色镜头的 orthoHeight）。
    let span: Float
    /// 它往纸背后、纸前面各伸出去多少（米）。鼓起来时纸往后让这么多，不从它身上穿过去。
    let back: Float
    let front: Float

    // MARK: 它在哪

    /// home：落地时纸的坐标摆在世界的哪里。
    func body(at t: Float, view: View, home: Stand) -> Stand {
        let small = shrink(view), start = spot(view, away: Self.away)
        let v = Self.part(t, Self.takesOff, Self.lands)
        guard v > 0 else {
            let swell = Self.part(t, Self.swells, Self.crouches), low = Self.crouch(t)
            let puff = 1 + 0.07 * sin(.pi * swell)
            let shape = SIMD3<Float>(puff * (1 + 0.1 * low), puff * (1 - 0.18 * low), Self.thickness(t))
            // 蹲下去时脚不动，身子往下
            let sink = view.turn.act([0, -0.4 * span * small * 0.18 * low, 0])
            return Stand(at: start + sink, turn: view.turn, size: shape * small)
        }
        // 先慢后快地离开镜头：近大远小，看起来才是匀的
        let k = pow(v, 1.4), q = pow(v, 1.2), size = small + (1 - small) * k
        let stretch = 0.16 * sin(.pi * min(v / 0.4, 1))
        let up = SIMD3<Float>(0, high(from: start, to: home.at) * 4 * q * (1 - q), 0)
        // 起跳时往后仰，快落地时往前探
        let lean = simd_quatf(angle: -0.3 * sin(2 * .pi * v), axis: [1, 0, 0])
        return Stand(at: start + (home.at - start) * k + up,
                     turn: Self.mix(view.turn, home.turn, v * v * (3 - 2 * v)) * lean,
                     size: SIMD3(1 - stretch * 0.5, 1 + stretch, 1 - stretch * 0.5) * size)
    }

    /// 跳多高。
    private func high(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float { min(max(simd_distance(a, b) * 0.11, 0.3), 0.95) }

    // MARK: 纸在哪

    /// 一张高 1、宽 4/3 的纸。跳出去以后往后一弹，掉到画面下面；掉出去了是 nil。
    func sheet(at t: Float, view: View, home: Stand) -> Stand? {
        let swell = Self.part(t, Self.swells, Self.crouches), fall = Self.part(t, Self.takesOff, Self.takesOff + 0.5)
        guard fall < 1 else { return nil }
        // 它往远处跳，纸也退到它身后，不会挡在它前面
        let far = simd_distance(spot(view, away: Self.away), home.at) * pow(Self.part(t, Self.takesOff, Self.lands), 1.4) * 1.3
        let small = shrink(view), depth = Self.away + far + (back * Self.thickness(t) + 0.004) * small + 0.02 * Self.spring(swell)
        let tall = view.paperHeight * Self.metres(view, away: depth)
        let whole = 2 * depth * tan(view.halfView)
        let kick = sin(.pi * min(fall / 0.3, 1)) * 0.05, drop = fall * fall * (whole + tall) * 1.05
        let turn = view.turn * simd_quatf(angle: 0.35 * fall, axis: [0, 0, 1])
        return Stand(at: spot(view, away: depth) + view.turn.act([0, -drop, -kick]), turn: turn, size: SIMD3(repeating: tall))
    }

    /// 孩子画的那张，盖在最前面，和纸一样大：立体的从底下透出来，它就淡掉。share 是还剩几成，淡完了是 nil。
    func drawing(at t: Float, view: View) -> (spot: Stand, share: Float)? {
        let gone = Self.part(t, 0.15, 0.55)
        guard gone < 1 else { return nil }
        let depth = Self.away - (front * Self.thickness(t) + 0.004) * shrink(view)
        return (Stand(at: spot(view, away: depth), turn: view.turn, size: SIMD3(repeating: view.paperHeight * Self.metres(view, away: depth))), 1 - gone)
    }

    // MARK: 落地

    /// 落地后身子一扁一弹，脚不动。t 从落地算起，返回三个方向各放大几倍。
    static func landing(_ t: Float) -> SIMD3<Float> {
        guard t > 0, t < 0.5 else { return .one }
        let y: Float = t < 0.18 ? -0.26 * sin(.pi * t / 0.18) : 0.1 * sin(.pi * (t - 0.18) / 0.16) * (t < 0.34 ? 1 : 0.4)
        return SIMD3(1 - y * 0.5, 1 + y, 1 - y * 0.5)
    }

    // MARK: 算法

    /// 离镜头 away 米的地方，屏幕上一点是几米。
    private static func metres(_ view: View, away: Float) -> Float { 2 * away * tan(view.halfView) / max(view.height, 1) }

    /// 摆在纸的位置时，要缩到几成才和画上一样大。
    private func shrink(_ view: View) -> Float { view.paperHeight * Self.metres(view, away: Self.away) / max(span, 0.01) }

    /// 屏幕上纸的正中，离镜头 away 米的那一点。
    private func spot(_ view: View, away: Float) -> SIMD3<Float> {
        let m = Self.metres(view, away: away)
        return view.eye + view.turn.act([view.paper.x * m, view.paper.y * m, -away])
    }

    private static func part(_ t: Float, _ a: Float, _ b: Float) -> Float { min(max((t - a) / (b - a), 0), 1) }

    /// 鼓到几成厚。
    private static func thickness(_ t: Float) -> Float { flat + (1 - flat) * spring(part(t, swells, crouches)) }

    private static func crouch(_ t: Float) -> Float { sin(.pi * 0.5 * min(part(t, crouches, takesOff) / 0.6, 1)) }

    /// 0 到 1，过头一点再回来。
    private static func spring(_ k: Float) -> Float {
        let b = k - 1
        return 1 + 2.4 * b * b * b + 1.4 * b * b
    }

    /// 两个朝向之间，走近的那一边。
    static func mix(_ a: simd_quatf, _ b: simd_quatf, _ k: Float) -> simd_quatf {
        let near = simd_dot(a.vector, b.vector) < 0 ? -b.vector : b.vector
        return simd_quatf(vector: simd_normalize(a.vector + (near - a.vector) * k))
    }

    /// 涂色镜头的朝向：right、up、back 三根轴（互相垂直、长度是 1）变成四元数。
    static func turn(right r: SIMD3<Float>, up u: SIMD3<Float>, back b: SIMD3<Float>) -> simd_quatf {
        // 四个数里挑最大的先算，不会除以接近 0 的数
        let w = 1 + r.x + u.y + b.z, x = 1 + r.x - u.y - b.z, y = 1 - r.x + u.y - b.z, z = 1 - r.x - u.y + b.z
        let v: SIMD4<Float>
        if w >= max(x, max(y, z)) {
            v = SIMD4(u.z - b.y, b.x - r.z, r.y - u.x, w)
        } else if x >= max(y, z) {
            v = SIMD4(x, r.y + u.x, b.x + r.z, u.z - b.y)
        } else if y >= z {
            v = SIMD4(r.y + u.x, y, u.z + b.y, b.x - r.z)
        } else {
            v = SIMD4(b.x + r.z, u.z + b.y, z, r.y - u.x)
        }
        return simd_quatf(vector: simd_normalize(v))
    }

    /// 从 eye 看着 target 的朝向，up 大概朝上就行。
    static func turn(from eye: SIMD3<Float>, to target: SIMD3<Float>, up: SIMD3<Float>) -> simd_quatf {
        let back = simd_normalize(eye - target), right = simd_normalize(simd_cross(up, back))
        return turn(right: right, up: simd_cross(back, right), back: back)
    }
}
