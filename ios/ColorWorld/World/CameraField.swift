import Foundation

// 镜头不进东西里。把整座岛切成 0.1 米的小方块，记着每一处离最近的表面多远（物体里面是负数）；
// 镜头每动一下都按这张图走：碰到表面就停住，或者贴着滑过去。
// 只有纯计算，不碰 RealityKit。浏览器试玩版 playground/src/field.js 是同一套，两边保持一致。

/// 岛上所有不动的东西占着哪里。
struct CameraField {
    static let cell: Float = 0.1
    /// 地图的范围（米）：左下后角和三边长。
    static let origin = SIMD3<Float>(-7.5, -1, -7.5)
    static let count = SIMD3<Int>(150, 70, 150)
    /// 镜头离表面至少这么远。
    static let margin: Float = 0.18

    /// 一堆三角形（世界坐标，每 3 个点一个）。
    struct Piece {
        var corners: [SIMD3<Float>]
        /// 草地、沙地这种地面：它下面都算实心。
        var isGround: Bool
    }

    /// 到最近的表面多远，物体里面是负数。
    private let depth: [Float]
    /// 每一列地面多高，没有地面是负无穷。
    private let top: [Float]

    init(_ pieces: [Piece]) {
        let nx = Self.count.x, ny = Self.count.y, nz = Self.count.z, total = nx * ny * nz
        let o = Self.origin, size = Self.cell
        var solid = [Bool](repeating: false, count: total)
        var top = [Float](repeating: -.infinity, count: nx * nz)
        for piece in pieces {
            var q = 0
            while q + 2 < piece.corners.count {
                let a = piece.corners[q], u = piece.corners[q + 1] - a, v = piece.corners[q + 2] - a, w = u - v
                q += 3
                let long = max((u * u).sum(), (v * v).sum(), (w * w).sum()).squareRoot()
                guard long.isFinite else { continue }
                let m = min(400, max(1, Int((long / (size * 0.6)).rounded(.up))))
                for i in 0...m {
                    for j in 0...(m - i) {
                        let p = a + u * (Float(i) / Float(m)) + v * (Float(j) / Float(m))
                        let g = ((p - o) / size).rounded(.down)
                        guard g.x >= 0, g.z >= 0, g.x < Float(nx), g.z < Float(nz) else { continue }
                        let x = Int(g.x), z = Int(g.z)
                        if piece.isGround { top[z * nx + x] = max(top[z * nx + x], p.y) }
                        if g.y >= 0, g.y < Float(ny) { solid[(z * ny + Int(g.y)) * nx + x] = true }
                    }
                }
            }
        }
        // 地面以下都算实心
        for z in 0..<nz {
            for x in 0..<nx where top[z * nx + x] > o.y {
                let high = min(Int((top[z * nx + x] - o.y) / size), ny - 1)
                for y in 0...high { solid[(z * ny + y) * nx + x] = true }
            }
        }
        // 从最高一层往里灌：灌不到的空腔（树冠、屋子里面）也算实心
        var open = [Bool](repeating: false, count: total)
        var stack: [Int] = []
        func visit(_ c: Int) {
            if !open[c], !solid[c] {
                open[c] = true
                stack.append(c)
            }
        }
        for z in 0..<nz { for x in 0..<nx { visit((z * ny + ny - 1) * nx + x) } }
        while let c = stack.popLast() {
            let x = c % nx, y = (c / nx) % ny, z = c / (nx * ny)
            if x > 0 { visit(c - 1) }
            if x < nx - 1 { visit(c + 1) }
            if y > 0 { visit(c - nx) }
            if y < ny - 1 { visit(c + nx) }
            if z > 0 { visit(c - nx * ny) }
            if z < nz - 1 { visit(c + nx * ny) }
        }
        let outside = Self.spread(open, to: false), inside = Self.spread(open, to: true)
        depth = (0..<total).map { (open[$0] ? outside[$0].squareRoot() - 0.5 : 0.5 - inside[$0].squareRoot()) * size }
        self.top = top
    }

    /// 到最近的「值等于 target 的格子」的距离平方（格）。三个方向各扫一遍。
    private static func spread(_ cells: [Bool], to target: Bool) -> [Float] {
        let nx = count.x, ny = count.y, nz = count.z
        var g = cells.map { $0 == target ? Float(0) : 1e6 }
        let most = max(nx, ny, nz)
        var f = [Double](repeating: 0, count: most), z = [Double](repeating: 0, count: most + 1), v = [Int](repeating: 0, count: most)
        func line(_ start: Int, _ step: Int, _ n: Int) {
            for q in 0..<n { f[q] = Double(g[start + q * step]) }
            func cross(_ q: Int, _ k: Int) -> Double {
                let r = v[k]
                return (f[q] + Double(q * q) - f[r] - Double(r * r)) / Double(2 * (q - r))
            }
            var k = 0
            v[0] = 0
            z[0] = -.infinity
            z[1] = .infinity
            for q in 1..<n {
                var x = cross(q, k)
                while x <= z[k] {
                    k -= 1
                    x = cross(q, k)
                }
                k += 1
                v[k] = q
                z[k] = x
                z[k + 1] = .infinity
            }
            k = 0
            for q in 0..<n {
                while z[k + 1] < Double(q) { k += 1 }
                let d = Double(q - v[k])
                g[start + q * step] = Float(d * d + f[v[k]])
            }
        }
        for c in 0..<nz { for b in 0..<ny { line((c * ny + b) * nx, 1, nx) } }
        for c in 0..<nz { for a in 0..<nx { line(c * ny * nx + a, nx, ny) } }
        for b in 0..<ny { for a in 0..<nx { line(b * nx + a, nx * ny, nz) } }
        return g
    }

    /// 离最近的表面多远，物体里面是负数。图外面按最近的边上算，再加出去的距离。
    func distance(_ p: SIMD3<Float>) -> Float {
        let nx = Self.count.x, ny = Self.count.y
        let last = SIMD3<Float>(Float(Self.count.x), Float(Self.count.y), Float(Self.count.z)) - 1.001
        let q = (p - Self.origin) / Self.cell - 0.5
        let c = q.clamped(lowerBound: .zero, upperBound: last), g = c.rounded(.down), w = c - g, over = q - c
        let i = (Int(g.z) * ny + Int(g.y)) * nx + Int(g.x), up = nx, back = nx * ny
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        let low = mix(mix(depth[i], depth[i + 1], w.x), mix(depth[i + up], depth[i + up + 1], w.x), w.y)
        let high = mix(mix(depth[i + back], depth[i + back + 1], w.x), mix(depth[i + back + up], depth[i + back + up + 1], w.x), w.y)
        return mix(low, high, w.z) + (over * over).sum().squareRoot() * Self.cell
    }

    /// 这一处地面多高，没有地面当成 0。
    func ground(x: Float, z: Float) -> Float {
        let i = ((x - Self.origin.x) / Self.cell).rounded(.down), k = ((z - Self.origin.z) / Self.cell).rounded(.down)
        guard i >= 0, k >= 0, i < Float(Self.count.x), k < Float(Self.count.z) else { return 0 }
        return min(max(top[Int(k) * Self.count.x + Int(i)], 0), 0.8)
    }
}

/// 镜头的姿态：围着 target 转，distance 远，pitch 俯仰，yaw 水平角（弧度）。
struct CameraPose: Equatable {
    var target: SIMD3<Float>
    var distance: Float
    var pitch: Float
    var yaw: Float

    var eye: SIMD3<Float> {
        target + SIMD3<Float>(cos(pitch) * sin(yaw), -sin(pitch), cos(pitch) * cos(yaw)) * distance
    }

    func mixed(_ b: CameraPose, _ t: Float) -> CameraPose {
        CameraPose(target: target + (b.target - target) * t, distance: distance + (b.distance - distance) * t,
                   pitch: pitch + (b.pitch - pitch) * t, yaw: yaw + (b.yaw - yaw) * t)
    }

    func shifted(_ by: SIMD3<Float>) -> CameraPose {
        var p = self
        p.target += by
        return p
    }

    /// 从自己飞到 b，途中的姿态：两头缓、中间抬高 arch 米。t 0–1。
    func flying(to b: CameraPose, arch: Float, _ t: Float) -> CameraPose {
        let k = t * t * (3 - 2 * t)
        return mixed(b, k).shifted(SIMD3<Float>(0, arch * sin(.pi * k), 0))
    }
}

/// 镜头周围有什么：岛上不动的东西，加上会动的动物。
struct Surroundings {
    /// 动物的身体：竖着的胶囊，中轴从 low 到 high。
    struct Body {
        let x: Float, z: Float, low: Float, high: Float, radius: Float
    }

    let field: CameraField?
    var bodies: [Body] = []
    static let bodyMargin: Float = 0.15
    private static let step: Float = 0.06

    /// 镜头还能靠近多少：0 正好在该停的地方，负数是太近或者已经在里面。
    func room(_ p: SIMD3<Float>) -> Float {
        var d = field.map { $0.distance(p) - CameraField.margin } ?? 9
        for b in bodies {
            let v = SIMD3<Float>(p.x - b.x, p.y - min(max(p.y, b.low), b.high), p.z - b.z)
            d = min(d, Self.length(v) - b.radius - Self.bodyMargin)
        }
        return d
    }

    /// 往哪边走离开得最快。
    func outward(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let h: Float = 0.06
        let x = SIMD3<Float>(h, 0, 0), y = SIMD3<Float>(0, h, 0), z = SIMD3<Float>(0, 0, h)
        let g = SIMD3<Float>(room(p + x) - room(p - x), room(p + y) - room(p - y), room(p + z) - room(p - z))
        let n = Self.length(g)
        return n > 1e-5 ? g / n : SIMD3<Float>(0, 1, 0)
    }

    /// 从姿态 a 走到 b：碰到东西就贴着滑，正对着撞上就停。每一小步都不跳。
    func travel(from a: CameraPose, to b: CameraPose) -> CameraPose {
        var eye = a.eye
        let way = Self.length(b.eye - eye) + abs(b.yaw - a.yaw) * a.distance * 0.5
        guard way.isFinite else { return a }
        let n = min(400, max(1, Int((way / Self.step).rounded(.up))))
        var last = a, carry = SIMD3<Float>.zero, hold = min(0, room(eye))
        for k in 1...n {
            var pose = a.mixed(b, Float(k) / Float(n)).shifted(carry)
            let start = pose.eye
            var e = start, r = room(e)
            if r < hold {
                for _ in 0..<4 where r < hold {
                    e += outward(e) * (hold - r + 0.002)
                    r = room(e)
                }
                let push = e - start
                if r < hold - 0.01 || Self.length(push) > Self.length(start - eye) * 0.9 { return last }
                carry += push
                pose = pose.shifted(push)
            }
            last = pose
            eye = e
            hold = max(hold, min(0, r))
        }
        return last
    }

    /// 从镜头看得到 look 吗。离 look 不到 slack 的地方是它自己，不算挡住。
    func sees(from eye: SIMD3<Float>, _ look: SIMD3<Float>, slack: Float) -> Bool {
        guard let field else { return true }
        let d = look - eye, n = Self.length(d)
        var s: Float = 0
        while s < n - slack {
            if field.distance(eye + d * (s / n)) < 0 { return false }
            s += 0.1
        }
        return true
    }

    /// 从镜头往 way 看 far 米，跟前是不是空的。贴着东西走也算不空：树叶比模型蓬出来一点。地面不算挡。
    func isOpen(from eye: SIMD3<Float>, along way: SIMD3<Float>, for far: Float) -> Bool {
        guard let field else { return true }
        var s: Float = 0.1
        while s < far {
            let p = eye + way * s
            if p.y > field.ground(x: p.x, z: p.z) + 0.25, field.distance(p) < 0.2 { return false }
            s += 0.08
        }
        return true
    }

    /// 想把镜头放到 pose：那里在东西里面或者被挡住时，换个角度、换个远近；都不行就停在最近的空处。
    /// tidy 把每个候选收进正常范围。
    func place(_ pose: CameraPose, slack: Float, tidy: (CameraPose) -> CameraPose = { $0 }) -> CameraPose {
        for lift: Float in [0, -0.25, -0.5, -0.8, -1.1] {
            for turn: Float in [0, 0.35, -0.35, 0.8, -0.8, 1.4, -1.4, 2.2, -2.2, .pi] {
                for near: Float in [1, 0.75, 1.3] {
                    let p = tidy(CameraPose(target: pose.target, distance: pose.distance * near, pitch: max(pose.pitch + lift, -1.4), yaw: pose.yaw + turn))
                    let e = p.eye
                    if room(e) >= 0, sees(from: e, p.target, slack: slack) { return p }
                }
            }
        }
        return tidy(escape(pose))
    }

    /// 在东西里面时，沿着离开得最快的方向挪出来。
    func escape(_ pose: CameraPose) -> CameraPose {
        let from = pose.eye
        var e = from
        for _ in 0..<80 {
            let r = room(e)
            if r >= 0 { break }
            e += outward(e) * min(0.15, 0.01 - r)
        }
        return pose.shifted(e - from)
    }

    /// 从 a 飞到 b 要抬多高才不穿过东西。
    func arch(from a: CameraPose, to b: CameraPose) -> Float {
        let floor = min(0, room(a.eye), room(b.eye)) - 0.001
        // 近处飞一小段别抬太高，不然半路上只看得到天空；都绕不开就挑碰得最少的，剩下的从旁边让过去（见 escape）
        let most = max(0.8, Self.length(a.eye - b.eye) * 0.6)
        var best: Float = 0, clear = -Float.infinity
        for h: Float in [0, 0.8, 1.6, 2.6, 4, 6, 9, 14] where h <= most {
            let least = (1..<40).map { room(a.flying(to: b, arch: h, Float($0) / 40).eye) }.min() ?? 0
            if least >= floor { return h }
            if least > clear {
                clear = least
                best = h
            }
        }
        return best
    }

    private static func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }
}
