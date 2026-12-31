import Foundation
import simd

/// 守护者的门：长出来、找对一个飞去一颗星星、都亮了门打开。数字照着 iPad 的 World/DoorScene.swift，画在 Kotlin 那边。
@MainActor
final class Door {
    static let id = "door:guardian"
    /// 每帧交回去几个数：门多大（0 是还没有）、打开了几成、几颗星星，后面每颗五个：位置、多大、哪一种。
    static let most = 20, width = 3 + most * 5
    private static let growTime: Float = 0.9, flyTime: Float = 0.95, swellTime: Float = 1.6, starSize: Float = 0.19

    let place: SIMD3<Float>
    private(set) var isShown = false
    private var growing: Float?
    private var opening: Float?
    private var time: Float = 0
    /// 每颗亮了多久，没亮是 nil。
    private var stars: [Float?] = []
    private var flyers: [(from: SIMD3<Float>, index: Int, time: Float)] = []
    var onLit: () -> Void = {}

    init(at place: SIMD3<Float>) { self.place = place }

    func show(growing isNew: Bool) {
        isShown = true
        if isNew, !UIAccessibility.isReduceMotionEnabled { growing = 0 }
    }

    func prepare(_ count: Int) {
        close()
        stars = Array(repeating: nil, count: min(count, Self.most / 2))
    }

    /// 找对了一个：一颗星星从它那儿飞到门框上。
    func collect(_ index: Int, from start: SIMD3<Float>) {
        guard stars.indices.contains(index) else { return }
        guard !UIAccessibility.isReduceMotionEnabled else { return light(index) }
        flyers.append((start, index, 0))
    }

    private func light(_ index: Int) {
        guard stars.indices.contains(index), stars[index] == nil else { return }
        stars[index] = 0
        onLit()
    }

    func open() {
        guard opening == nil else { return }
        opening = 0
        for flyer in flyers { light(flyer.index) }
        flyers = []
    }

    func close() {
        (stars, flyers, opening) = ([], [], nil)
    }

    var lit: Int { stars.filter { $0 != nil }.count }

    /// 星星在门框外面排成一道拱，从左到右一颗颗亮。
    private func slot(_ k: Int) -> SIMD3<Float> {
        let t = stars.count > 1 ? Float(k) / Float(stars.count - 1) : 0.5, a = Float.pi * (1 - t)
        return place + SIMD3<Float>(Float(cos(Double(a))) * 1.3, 1.15 + Float(sin(Double(a))) * 1.45, 0.5)
    }

    /// 回到门边的站成一个半圆，朝着孩子那边敞开。
    func waiting(_ index: Int, of count: Int) -> SIMD3<Float> {
        let t = count > 1 ? Float(min(max(index, 0), count - 1)) / Float(count - 1) : 0.5, a = Double((t - 0.5) * 2.5)
        return place + SIMD3<Float>(Float(sin(a)) * 1.7, 0, 0.35 + Float(cos(a)) * 1.15)
    }

    func step(_ dt: Float) -> [Float] {
        time += dt
        var size: Float = isShown ? 1 : 0
        if let t = growing.map({ $0 + dt }) {
            growing = t < Self.growTime ? t : nil
            // 先冲过头一点，再收回来
            let x = min(t / Self.growTime, 1) - 1
            size = max(0.01, 1 + 2.7 * x * x * x + 1.7 * x * x)
        }
        if let t = opening { opening = t + dt }
        for i in stars.indices { stars[i] = stars[i].map { $0 + dt } }
        for i in flyers.indices { flyers[i].time = min(1, flyers[i].time + dt / Self.flyTime) }
        for flyer in flyers where flyer.time >= 1 { light(flyer.index) }
        flyers.removeAll { $0.time >= 1 }

        let still = UIAccessibility.isReduceMotionEnabled
        var out: [Float] = [size, opening.map { still ? 1 : Ease.smooth($0 / Self.swellTime) } ?? 0, Float(stars.count + flyers.count)]
        for (i, lit) in stars.enumerated() {
            let p = slot(i)
            var big = Self.starSize * 0.7
            if let t = lit {
                big = Self.starSize * (still ? 1 : 1 + 0.9 * max(0, 1 - t / 0.45))
                if opening != nil, !still { big *= 1 + 0.22 * max(0, Float(sin(Double(time * 5 - Float(i) * 0.7)))) }
            }
            out += [p.x, p.y, p.z, big, lit == nil ? 0 : 1]
        }
        for f in flyers {
            let k = Ease.smooth(f.time), to = slot(f.index)
            var p = f.from + (to - f.from) * k
            p.y += Float(sin(Double(k) * .pi)) * min(max(simd_distance(f.from, to) * 0.3, 0.4), 1.6)
            out += [p.x, p.y, p.z, Self.starSize, 2]
        }
        return out + Array(repeating: 0, count: Self.width - out.count)
    }
}
