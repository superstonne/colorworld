// 安卓和 Linux 没有苹果的 simd，规则里用到的这几样自己写。向量类型 SIMD2/3/4 是 Swift 自带的。

#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif

private extension Double {
    var sine: Double { sin(self) }
    var cosine: Double { cos(self) }
}

public func simd_dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * b).sum() }
public func simd_length_squared<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_dot(v, v) }
public func simd_length<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_length_squared(v).squareRoot() }
public func simd_distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_length(a - b) }
public func simd_normalize<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint { v / simd_length(v) }
public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { a.replacing(with: b, where: b .< a) }
public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { a.replacing(with: b, where: b .> a) }

public func simd_mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * t }
public func simd_cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

/// 4×4 的矩阵，一列一列存，和苹果的一样。
public struct simd_float4x4: Equatable, Sendable {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    public init(columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) { self.columns = columns }
    public init(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>, _ d: SIMD4<Float>) { columns = (a, b, c, d) }

    public static func == (a: Self, b: Self) -> Bool {
        a.columns.0 == b.columns.0 && a.columns.1 == b.columns.1 && a.columns.2 == b.columns.2 && a.columns.3 == b.columns.3
    }

    public static func * (m: Self, v: SIMD4<Float>) -> SIMD4<Float> {
        let left = m.columns.0 * v.x + m.columns.1 * v.y
        return left + m.columns.2 * v.z + m.columns.3 * v.w
    }

    public static func * (a: Self, b: Self) -> Self { Self(a * b.columns.0, a * b.columns.1, a * b.columns.2, a * b.columns.3) }

    /// 高斯–若尔当消元，每次挑最大的当主元。
    public var inverse: Self {
        var m = [columns.0, columns.1, columns.2, columns.3]
        var out: [SIMD4<Float>] = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]
        for i in 0..<4 {
            let best = (i..<4).max { abs(m[$0][i]) < abs(m[$1][i]) } ?? i
            m.swapAt(i, best)
            out.swapAt(i, best)
            let k = 1 / m[i][i]
            m[i] *= k
            out[i] *= k
            for j in 0..<4 where j != i {
                let f = m[j][i]
                m[j] -= m[i] * f
                out[j] -= out[i] * f
            }
        }
        return Self(out[0], out[1], out[2], out[3])
    }
}

/// 旋转。四个数是 (x, y, z, w)，和苹果的一样。
public struct simd_quatf: Equatable, Sendable {
    public var vector: SIMD4<Float>

    public init(vector: SIMD4<Float>) { self.vector = vector }
    public init(angle: Float, axis: SIMD3<Float>) {
        // 只在这里用三角函数，用 Double 的，安卓和 Linux 都有
        let half = Double(angle) / 2, s = Float(half.sine), c = Float(half.cosine)
        vector = SIMD4(axis.x * s, axis.y * s, axis.z * s, c)
    }

    /// 从 a 转到 b 的最短一转，两个都是长 1 的。
    public init(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let c = simd_dot(a, b)
        guard c > -0.9999 else {
            // 正好反过来：绕着随便一根垂直的轴转半圈
            let side = abs(a.x) < 0.9 ? simd_cross(a, SIMD3<Float>(1, 0, 0)) : simd_cross(a, SIMD3<Float>(0, 1, 0)), axis = simd_normalize(side)
            vector = SIMD4(axis.x, axis.y, axis.z, 0)
            return
        }
        let axis = simd_cross(a, b), all = SIMD4<Float>(axis.x, axis.y, axis.z, 1 + c)
        vector = all / simd_length(all)
    }

    public static func * (a: Self, b: Self) -> Self {
        let p = SIMD3(a.vector.x, a.vector.y, a.vector.z), q = SIMD3(b.vector.x, b.vector.y, b.vector.z)
        let v = q * a.vector.w + p * b.vector.w + simd_cross(p, q)
        return Self(vector: SIMD4(v.x, v.y, v.z, a.vector.w * b.vector.w - simd_dot(p, q)))
    }

    /// 转一个向量。
    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let q = SIMD3(vector.x, vector.y, vector.z), t = simd_cross(q, v) * 2
        return v + t * vector.w + simd_cross(q, t)
    }
}

public func simd_abs(_ v: SIMD2<Float>) -> SIMD2<Float> { SIMD2(abs(v.x), abs(v.y)) }
