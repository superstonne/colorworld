import RealityKit
import simd

/// 会转的东西绕哪根轴转。模型文件是 z 朝上的，读进来时外面那一层躺着，所以轴要按世界的方向算好，再换到它自己那一层。
@MainActor
enum Turning {
    static func axis(_ motion: String, of element: WorldPack.Element, entity: Entity, in root: Entity) -> SIMD3<Float> {
        var axis = SIMD3<Float>(0, 1, 0)
        if motion == "spin" {
            // 风车、摩天轮正对着涂色时的镜头；镜头会稍微抬高一点，轮子是竖直的，所以只看水平方向
            let toward = element.paintCamera.position.vec3 - element.paintCamera.lookAt.vec3
            axis = simd_length(SIMD2(toward.x, toward.z)) > 0.001 ? SIMD3(toward.x, 0, toward.z) : [0, 0, 1]
        }
        return simd_normalize(entity.parent?.convert(direction: axis, from: root) ?? axis)
    }
}
