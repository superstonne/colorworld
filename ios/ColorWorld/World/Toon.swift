import Metal
import RealityKit
import UIKit

/// 卡通材质：贴图是孩子的画，明暗和描边由 Toon.metal 算。
/// 着色器加载失败（例如某些模拟器）时退回普通 PBR 材质，画面照样能看。
@MainActor
enum Toon {
    private static let shader: CustomMaterial.SurfaceShader? = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        return CustomMaterial.SurfaceShader(named: "toonSurface", in: library)
    }()

    /// 把 old（模型自带的材质）换成用这张贴图的卡通材质。
    static func material(replacing old: any Material, texture: TextureResource) -> any Material {
        if let shader, let custom = try? CustomMaterial(from: old, surfaceShader: shader, lightingModel: .unlit) {
            var m = custom
            m.baseColor = .init(tint: .white, texture: .init(texture))
            return m
        }
        var m = old as? PhysicallyBasedMaterial ?? PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(texture))
        m.roughness = 0.85
        return m
    }

    /// 保留原来的颜色和贴图，只换成卡通着色。不可涂的布景用它，整个世界看起来才统一。
    static func convert(_ old: any Material) -> any Material {
        guard !(old is CustomMaterial), let shader,
              let custom = try? CustomMaterial(from: old, surfaceShader: shader, lightingModel: .unlit) else { return old }
        return custom
    }

    /// 把一个实体和它的所有子实体都换成卡通着色。
    static func apply(to entity: Entity) {
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map(convert)
            entity.components.set(component)
        }
        for child in entity.children { apply(to: child) }
    }

    /// 只换贴图，材质已经是卡通材质时用。
    static func retexture(_ old: any Material, texture: TextureResource) -> any Material {
        if var m = old as? CustomMaterial {
            m.baseColor = .init(tint: .white, texture: .init(texture))
            return m
        }
        return material(replacing: old, texture: texture)
    }
}
