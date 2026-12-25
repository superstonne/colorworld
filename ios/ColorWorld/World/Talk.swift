import RealityKit
import UIKit

/// 世界里谁在说话：身体跟着嘴一伸一缩，闲着的会转过来看着孩子。和左下角的头像用同一个嘴的大小。
@MainActor
final class Talk {
    /// 嘴张多大，0–1，AppModel 接上。
    var mouth: () -> Float = { 0 }
    private(set) var who: String?
    /// 会说话的身体：每只动物的模型外面包的那一层，只有这里会动它，不和走路、弹跳打架。
    private var bodies: [String: Entity] = [:]
    /// 现在伸到几成。慢一点跟上，不抖。
    private var stretch: Float = 0

    /// 给一个角色登记说话时动的那一层；nil 是只换头像，身体不动。
    func join(_ id: String, body: Entity?) {
        if who == id, let old = bodies[id] { old.transform = .identity }
        bodies[id] = body
    }

    /// 换人。前一个马上站好。
    func turn(to id: String?) {
        guard who != id else { return }
        if let who { bodies[who]?.transform = .identity }
        who = id
        stretch = 0
    }

    func update(dt: Float) {
        guard let who, let body = bodies[who], !UIAccessibility.isReduceMotionEnabled else { return }
        stretch += (mouth() - stretch) * min(1, dt * 22)
        body.transform = Self.pose(stretch: stretch)
    }

    /// 张嘴时往上伸、变瘦一点，头一点一点。模型面朝 +X，所以点头是绕 Z 转。
    nonisolated static func pose(stretch k: Float) -> Transform {
        Transform(scale: [1 - k * 0.035, 1 + k * 0.07, 1 - k * 0.035], rotation: simd_quatf(angle: -k * 0.07, axis: [0, 0, 1]), translation: .zero)
    }
}
