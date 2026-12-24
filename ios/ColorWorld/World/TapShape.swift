import simd

/// 点选用的真实外形：一个模型的所有三角形（模型自己的坐标）。
/// 不用 RealityKit 的 generateCollisionShapes：它给每个模型一个方盒子，小路、小桥、城墙的盒子会盖住旁边一大片东西。
/// 只有纯计算，不碰 RealityKit。
struct TapShape {
    private var corners: [SIMD3<Float>] = []
    private var indices: [UInt32] = []
    private var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)

    var isEmpty: Bool { indices.isEmpty }

    /// 加一块。triangles 每 3 个是一个三角形；nil 就是 points 每 3 个点一个。
    mutating func add(points: [SIMD3<Float>], triangles: [UInt32]?) {
        let list = triangles ?? Array(0..<UInt32(points.count)), base = UInt32(corners.count)
        var q = 0
        while q + 2 < list.count {
            let one = [list[q], list[q + 1], list[q + 2]]
            q += 3
            guard one.allSatisfy({ Int($0) < points.count }) else { continue }
            for i in one {
                indices.append(base + i)
                low = simd_min(low, points[Int(i)])
                high = simd_max(high, points[Int(i)])
            }
        }
        corners.append(contentsOf: points)
    }

    /// 从 origin 沿 way 看过去，最先碰到它是在 origin + way × 几（要大于 nearest）；碰不到是 nil。两面都算。
    /// way 不用是单位长度：换到模型坐标以后不归一化，算出来的倍数在世界里一样。
    func hit(from origin: SIMD3<Float>, along way: SIMD3<Float>, beyond nearest: Float = 0) -> Float? {
        guard !isEmpty, crossesBox(origin, way) else { return nil }
        var best = Float.infinity
        corners.withUnsafeBufferPointer { p in
            indices.withUnsafeBufferPointer { n in
                var q = 0
                while q + 2 < n.count {
                    let a = p[Int(n[q])], u = p[Int(n[q + 1])] - a, v = p[Int(n[q + 2])] - a
                    q += 3
                    let h = simd_cross(way, v), det = simd_dot(u, h)
                    guard det != 0 else { continue }
                    let s = origin - a, x = simd_dot(s, h) / det
                    guard x >= 0, x <= 1 else { continue }
                    let k = simd_cross(s, u), y = simd_dot(way, k) / det
                    guard y >= 0, x + y <= 1 else { continue }
                    let t = simd_dot(v, k) / det
                    if t > nearest, t < best { best = t }
                }
            }
        }
        return best.isFinite ? best : nil
    }

    /// 先看外框，碰不到就不用一个个三角形算。
    private func crossesBox(_ origin: SIMD3<Float>, _ way: SIMD3<Float>) -> Bool {
        var from: Float = 0, to = Float.infinity
        for i in 0..<3 {
            if way[i] == 0 {
                if origin[i] < low[i] || origin[i] > high[i] { return false }
                continue
            }
            let a = (low[i] - origin[i]) / way[i], b = (high[i] - origin[i]) / way[i]
            from = max(from, min(a, b))
            to = min(to, max(a, b))
        }
        // 扁平的东西（路面）外框没有厚度，留一点误差
        return from <= to * 1.0001 + 1e-5
    }
}
