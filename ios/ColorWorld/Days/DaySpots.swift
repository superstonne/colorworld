import Foundation

/// 在能走的地图上找空地：花种在哪、新朋友住在哪。只有纯计算，同一个世界每次结果一样。
enum DaySpots {
    /// 花种在路边窄的地方，不挡小动物走路；朋友和礼物站在宽敞的地方（离障碍多少米）。
    static let beds: ClosedRange<Float> = 0.1...0.3, open: ClosedRange<Float> = 0.35...0.45

    /// 离 near 最近、宽窄合适、又离 taken 里每一处都够远的那块地。
    static func find(in grid: NavGrid, near: SIMD2<Float>, clear: ClosedRange<Float>, apart taken: [Crowd]) -> SIMD2<Float>? {
        var best: (far: Float, at: SIMD2<Float>)?
        for i in grid.clear.indices where grid.clear[i] + 0.0005 >= clear.lowerBound && grid.clear[i] <= clear.upperBound + 0.0005 {
            let p = grid.center(i), far = Geo.distance(p, near)
            guard far < best?.far ?? .infinity, taken.allSatisfy({ Geo.distance($0.at, p) >= $0.radius }) else { continue }
            best = (far, p)
        }
        return best?.at
    }
}
