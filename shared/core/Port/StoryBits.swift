import Foundation
import RealityKit

/// 小故事里的小东西：水花、水圈、睡觉冒的泡泡、问好的爱心。数字照着 iPad 的 World/StoryBits.swift，画在 Kotlin 的 HintView。
@MainActor
final class StoryBits {
    private struct Drop {
        var at = SIMD3<Float>.zero, speed = SIMD3<Float>.zero
        var left: Float = 0, last: Float = 1, size: Float = 0
        /// 往下掉多快；泡泡是 0，慢慢往上飘。
        var pull: Float = 0
    }
    private struct Ring { var at = SIMD3<Float>.zero, time: Float = 9, big: Float = 1 }
    private struct Heart { var at = SIMD3<Float>.zero, time: Float = 9, size: Float = 0, side: Float = 0 }

    private static let ringTime: Float = 1.3, heartTime: Float = 1.5
    /// 每个六个数：哪一种（0 没有、1 水珠、2 泡泡、3 水圈、4 爱心）、位置、多大、多实。
    static let width = (24 + 4 + 9) * 6
    private(set) var numbers = [Float](repeating: 0, count: StoryBits.width)
    private var drops = [Drop](repeating: Drop(), count: 24)
    private var rings = [Ring](repeating: Ring(), count: 4)
    private var hearts = [Heart](repeating: Heart(), count: 9)
    private var next = 0

    init(root: Entity, isLush: @escaping () -> Bool) {}

    func splash(at p: SIMD3<Float>, big: Float) {
        for k in 0..<10 {
            let a = Float(k) * 2.39996, out: Float = 0.35 + Float(k % 4) * 0.12, up: Float = 1.1 + Float(k * 7 % 5) * 0.22
            let speed = SIMD3<Float>(cos(a) * out, up, sin(a) * out) * big
            add(at: p, speed: speed, size: 0.024 + Float(k % 3) * 0.009, last: 0.75, pull: 4.2)
        }
        for k in 0..<2 {
            guard let i = rings.indices.max(by: { rings[$0].time < rings[$1].time }) else { return }
            rings[i] = Ring(at: p + SIMD3<Float>(0, 0.01, 0), time: -Float(k) * 0.22, big: big)
        }
    }

    func bubble(at p: SIMD3<Float>, size: Float) { add(at: p, speed: [0.05, 0.2, 0], size: size, last: 2.2, pull: 0) }

    /// 头顶冒几颗爱心。eye 是镜头：远处看也不能太小。
    func cheer(at p: SIMD3<Float>, size: Float, eye: SIMD3<Float>) {
        let big = max(size * 0.13, simd_distance(p, eye) * 0.0105)
        for k in 0..<3 {
            guard let i = hearts.indices.max(by: { hearts[$0].time < hearts[$1].time }) else { return }
            hearts[i] = Heart(at: p, time: -Float(k) * 0.16, size: big * (1 - Float(k) * 0.2), side: Float(k - 1) * big * 1.4)
        }
    }

    private func add(at p: SIMD3<Float>, speed: SIMD3<Float>, size: Float, last: Float, pull: Float) {
        drops[next % drops.count] = Drop(at: p, speed: speed, left: last, last: last, size: size, pull: pull)
        next += 1
    }

    /// camera 是镜头的朝向，爱心左右摆的时候用。
    func update(dt: Float, camera: simd_quatf) {
        var k = 0
        func put(_ kind: Float, _ p: SIMD3<Float>, _ size: Float, _ solid: Float) {
            numbers.replaceSubrange(k..<(k + 6), with: [kind, p.x, p.y, p.z, size, solid])
            k += 6
        }
        for i in drops.indices {
            drops[i].left = max(0, drops[i].left - dt)
            guard drops[i].left > 0 else { continue }
            drops[i].speed.y -= drops[i].pull * dt
            drops[i].at += drops[i].speed * dt
            let drop = drops[i], t = drop.left / drop.last
            let grown: Float = drop.pull > 0 ? min(1, t * 2.5) * min(1, (1 - t) * 12) : min(1, (1 - t) * 4) * min(1, t * 6)
            put(drop.pull > 0 ? 1 : 2, drop.at, drop.size * grown, 1)
        }
        for i in rings.indices where rings[i].time <= Self.ringTime {
            rings[i].time += dt
            let ring = rings[i], t = ring.time
            guard t > 0, t < Self.ringTime else { continue }
            put(3, ring.at, 0.08 + t * 0.36 * ring.big, 0.75 * (1 - t / Self.ringTime) * min(1, t * 6))
        }
        for i in hearts.indices where hearts[i].time <= Self.heartTime {
            hearts[i].time += dt
            let heart = hearts[i], t = heart.time
            guard t > 0, t < Self.heartTime else { continue }
            let grown: Float = min(1, t * 6) * min(1, (Self.heartTime - t) * 3)
            let sway: Float = heart.side + sin(t * 5) * heart.size * 0.4
            var p = heart.at + camera.act(SIMD3<Float>(sway, 0, 0))
            p.y += t * heart.size * 3.2
            put(4, p, heart.size * grown, 1)
        }
        while k < Self.width { put(0, .zero, 0, 0) }
    }
}
