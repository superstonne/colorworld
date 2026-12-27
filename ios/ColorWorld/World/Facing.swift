import RealityKit

/// 让一片片光每帧朝着镜头。
/// 不用系统的 BillboardComponent：换世界、旧世界放掉的那一刻，系统还在找已经没了的那几片，整个 App 会退出
/// （2026-12-27 的录像里，进海洋世界时退出，停在 CoreRE 的 BillboardManager 里）。
@MainActor
final class Facing {
    private struct Sheet { weak var entity: Entity? }
    private var sheets: [Sheet] = []

    func add(_ entity: Entity) { sheets.append(Sheet(entity: entity)) }

    func update(eye: SIMD3<Float>) {
        sheets.removeAll { $0.entity == nil }
        for sheet in sheets {
            guard let e = sheet.entity, e.isEnabledInHierarchy else { continue }
            e.setOrientation(Self.turn(from: e.position(relativeTo: nil), to: eye), relativeTo: nil)
        }
    }

    /// 在 spot 的东西，正面（+Z）转向 eye，头朝上。
    static func turn(from spot: SIMD3<Float>, to eye: SIMD3<Float>) -> simd_quatf {
        let way = eye - spot
        guard simd_length_squared(way) > 1e-8 else { return simd_quatf(angle: 0, axis: [0, 1, 0]) }
        let ahead = simd_normalize(way)
        // 正上方、正下方看过去时，“上”换一个方向，不会转乱
        let up: SIMD3<Float> = abs(ahead.y) > 0.999 ? [0, 0, -1] : [0, 1, 0]
        let right = simd_normalize(simd_cross(up, ahead))
        return simd_quatf(simd_float3x3(right, simd_cross(ahead, right), ahead))
    }
}
