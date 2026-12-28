import Metal
import RealityKit
import UIKit

/// 卡通材质：贴图是孩子的画（或模型自带的颜色），明暗和描边由 Toon.metal 算。
/// 着色器加载失败（例如没有 GPU 的设备）时退回普通 PBR 材质，画面照样能看。
@MainActor
enum Toon {
    private static let shader: CustomMaterial.SurfaceShader? = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        return CustomMaterial.SurfaceShader(named: "toonSurface", in: library)
    }()

    /// 用这张贴图和底色做一个卡通材质。
    private static func make(texture: TextureResource?, tint: UIColor) -> (any Material)? {
        guard let shader,
              var m = try? CustomMaterial(surfaceShader: shader, geometryModifier: nil, lightingModel: .unlit) else { return nil }
        m.baseColor = CustomMaterial.BaseColor(tint: tint, texture: texture.map { CustomMaterial.Texture($0) })
        // 提前算好的光；颜色是记号：白的在远处会化进空气里，黑的不会（天空、太阳这些）
        m.emissiveColor = CustomMaterial.EmissiveColor(color: .white, texture: LightVolume.current.map { CustomMaterial.Texture($0) })
        if let wash = Wash.resource { m.custom.texture = CustomMaterial.Texture(wash) }      // 地上晕开的颜色
        m.specular = CustomMaterial.Specular(scale: 0, texture: nil)      // 没有在换画，见 ToonShared.h 的 toonMelt
        m.clearcoatRoughness = CustomMaterial.ClearcoatRoughness(scale: 0, texture: nil)      // 不是毛，也不是眼珠，见 Coat
        return m
    }

    // MARK: 动物的毛和眼珠

    /// 长毛的模型里的三种材质：毛、毛底下的皮肤、眼珠。数字记在 clearcoatRoughness 的 scale 里（着色器不用它），换画法、换贴图时靠它认。
    enum Coat: Float, CaseIterable {
        case pelt = 0.25, fur = 0.5, eye = 0.75

        var surface: String {
            switch self {
            case .pelt: return "toonPeltSurface"
            case .fur: return "toonFurSurface"
            case .eye: return "toonEyeSurface"
            }
        }
        var geometry: String {
            switch self {
            case .pelt: return "peltGeometry"
            case .fur: return "furGeometry"
            case .eye: return "eyeGeometry"
            }
        }
        /// 一片毛上画着好几根，中间要镂空：着色器把空的地方丢掉，别处都写 1，门槛取 0 和 1 中间哪个数都一样。
        /// 正好用它带上身上穿着哪几类衣服，压在底下的毛不画，不会从衣服里戳出来（CoatShared.h 的 furThread）。
        static func threshold(worn: Set<Wear.Slot> = []) -> Float {
            let bits = Wear.Slot.allCases.enumerated().reduce(0) { $0 + (worn.contains($1.element) ? 1 << $1.offset : 0) }
            return 0.25 + Float(bits) / 256
        }
    }

    static func coat(of m: CustomMaterial) -> Coat? { isInk(m) ? nil : Coat(rawValue: m.clearcoatRoughness.scale) }

    /// fur.py 给毛和眼珠写的记号：没有贴图的纯红色，毛是一半红，眼珠是全红。
    private static func coat(marked old: any Material) -> Coat? {
        guard let pbr = old as? PhysicallyBasedMaterial, pbr.baseColor.texture == nil else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        pbr.baseColor.tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        guard r > 0.35, max(g, b) < 0.15 else { return nil }
        return r > 0.9 ? .eye : .fur
    }

    private static let coats: [Coat: CustomMaterial] = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return [:] }
        var all: [Coat: CustomMaterial] = [:]
        for coat in Coat.allCases {
            all[coat] = try? CustomMaterial(surfaceShader: .init(named: coat.surface, in: library), geometryModifier: .init(named: coat.geometry, in: library), lightingModel: .unlit)
        }
        return all
    }()

    private static func material(_ coat: Coat, texture: TextureResource? = nil) -> (any Material)? {
        guard var m = coats[coat] else { return nil }
        m.baseColor = CustomMaterial.BaseColor(tint: .white, texture: texture.map { CustomMaterial.Texture($0) })
        m.emissiveColor = CustomMaterial.EmissiveColor(color: .white, texture: LightVolume.current.map { CustomMaterial.Texture($0) })
        if let wash = Wash.resource { m.custom.texture = CustomMaterial.Texture(wash) }
        m.specular = CustomMaterial.Specular(scale: 0, texture: nil)
        m.clearcoatRoughness = CustomMaterial.ClearcoatRoughness(scale: coat.rawValue, texture: nil)
        m.faceCulling = coat == .pelt ? .back : .none      // 毛是一片一片的，两面都要看得见
        if coat == .fur { m.opacityThreshold = Coat.threshold() }
        return m
    }

    /// 穿着这几类衣服：把压在底下的毛收起来。不长毛的没有变化。
    static func tuck(_ entity: Entity, under worn: Set<Wear.Slot>) {
        let level = Coat.threshold(worn: worn)
        Lush.change(entity) { m in if coat(of: m) == .fur { m.opacityThreshold = level } }
    }

    /// 把 old（模型自带的材质）换成用这张贴图的卡通材质。
    static func material(replacing old: any Material, texture: TextureResource) -> any Material {
        if let m = make(texture: texture, tint: .white) { return m }
        var m = old as? PhysicallyBasedMaterial ?? PhysicallyBasedMaterial()
        m.baseColor = PhysicallyBasedMaterial.BaseColor(tint: .white, texture: MaterialParameters.Texture(texture))
        m.roughness = 0.85
        return m
    }

    /// 描边外壳的颜色：纯黑偏一点点暖灰，和线稿里的墨线一样。
    static let ink = UIColor(hex: "#1c1c1e")

    /// 没有贴图、颜色接近黑的材质是描边外壳（反向外壳：沿法线外扩、法线朝里）。
    /// 换成纯黑不受光的材质，保持剔除背面，才只露出一圈轮廓。
    private static func isInk(_ old: any Material) -> Bool {
        func dark(_ color: UIColor) -> Bool {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            // 0.0115（线性）的墨色读出来约 0.1（sRGB），留足余量；可涂的材质都带贴图，不会误判
            return max(r, g, b) < 0.3
        }
        if let pbr = old as? PhysicallyBasedMaterial { return pbr.baseColor.texture == nil && dark(pbr.baseColor.tint) }
        if let simple = old as? SimpleMaterial { return simple.color.texture == nil && dark(simple.color.tint) }
        return false
    }

    /// 描边外壳按到镜头的距离收细：双指放大以后，线在屏幕上还是差不多粗。
    /// 收多少由模型给：外壳每个点的 uv0.x 写着它外扩了多少米（见 Toon.metal 的 inkGeometry）；旧模型那里是 0，线条不变。
    private static let inkShader: CustomMaterial? = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        let surface = CustomMaterial.SurfaceShader(named: "inkSurface", in: library)
        let geometry = CustomMaterial.GeometryModifier(named: "inkGeometry", in: library)
        guard var m = try? CustomMaterial(surfaceShader: surface, geometryModifier: geometry, lightingModel: .unlit) else { return nil }
        // x：线宽 ÷ 到镜头的距离；y：0 是醒目的深色，1 是没涂的背景用的浅灰；w：记号，换贴图时认出描边
        m.custom.value = [inkLine, 0, 0, inkMark]
        m.faceCulling = .back
        return m
    }()
    private static let inkMark: Float = 7
    static func isInk(_ m: CustomMaterial) -> Bool { m.custom.value.w == inkMark }
    nonisolated static let inkLine: Float = 0.0014, softLine: Float = 0.0012
    /// 褪掉这么多颜色，线就退到后面几成。
    nonisolated static func soft(_ amount: Float) -> Float { min(max(amount / 0.6, 0), 1) }

    static func inkMaterial() -> any Material {
        if var m = inkShader {
            // 几点了存在光照图里，夜里线也跟着暗。每个世界一张图，所以做的时候才贴
            m.emissiveColor = CustomMaterial.EmissiveColor(color: .white, texture: LightVolume.current.map { CustomMaterial.Texture($0) })
            return m
        }
        var m = UnlitMaterial(color: ink)
        m.faceCulling = .back
        return m
    }

    /// 保留原来的颜色和贴图，只换成卡通着色。不可涂的布景也用它，整个世界看起来才统一。
    /// hasFur：这是长毛的模型，里面有毛和眼珠的记号。别的模型里红色就是红色。
    static func convert(_ old: any Material, hasFur: Bool = false) -> any Material {
        if old is CustomMaterial || old is UnlitMaterial { return old }
        if hasFur, let kind = Self.coat(marked: old) { return material(kind) ?? old }
        if isInk(old) { return inkMaterial() }
        if let pbr = old as? PhysicallyBasedMaterial {
            if hasFur, let pelt = material(.pelt, texture: pbr.baseColor.texture?.resource) { return pelt }
            return make(texture: pbr.baseColor.texture?.resource, tint: pbr.baseColor.tint) ?? old
        }
        if let simple = old as? SimpleMaterial {
            return make(texture: simple.color.texture?.resource, tint: simple.color.tint) ?? old
        }
        return old
    }

    /// 地面和动物脚下的接触影子：名字以 shadow_ 开头，保留原来的半透明贴图，不转卡通、不换孩子的画。
    static func isShadow(_ entity: Entity) -> Bool {
        var e: Entity? = entity
        while let current = e {
            if current.name.hasPrefix("shadow_") { return true }
            e = current.parent
        }
        return false
    }

    /// 脚下的影子片抬高多少（米）。
    static let footLift: Float = 0.022
    /// 这一片抬过了。换颜色、换贴图会再走一遍 dull，不能越抬越高。不看材质的 writesDepth 猜，读进来时它不一定是 true。
    struct Lifted: Component {}

    /// 脚下的薄片谁先画：影子片 0，柔光 1。不写死就按离镜头远近排，两片差不多高，镜头一转先后会换，看着像在闪。
    private static let sheets = ModelSortGroup(depthPass: nil)
    static func sheetOrder(_ order: Int32) -> ModelSortGroupComponent { ModelSortGroupComponent(group: sheets, order: order) }

    /// 影子是铺在地上的半透明薄片。原来的材质会反光，全透明的地方也映着天光，草地像蒙了层灰、薄片边上露锯齿：把反光全关掉。
    /// 几张薄片叠在一起，都不往深度里写：不然谁先画谁挡住别人，镜头一转先后就换，脚下一圈跟着闪。
    /// 脚下的那片再抬高一点：模型里它离地上的大片影子只有 1 毫米，远一点就分不清谁在上面，走上小路还会埋进去。
    private static func dull(_ entity: Entity) {
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { old in
                guard var m = old as? PhysicallyBasedMaterial else { return old }
                m.writesDepth = false
                m.specular = 0.0
                m.roughness = 1.0
                m.metallic = 0.0
                m.clearcoat = 0.0
                // 地上的大片影子淡一点，树荫由提前算好的光管；动物脚下的留着
                if entity.name.hasPrefix("shadow_ground"), case .transparent(let opacity) = m.blending {
                    m.blending = .transparent(opacity: .init(scale: opacity.scale * 0.6, texture: opacity.texture))
                }
                return m
            }
            entity.components.set(component)
            if !entity.name.hasPrefix("shadow_ground"), !entity.components.has(Lifted.self) {
                // 模型里影子片的上一层是转过 90 度的，它自己的 y 是世界里的前后，所以按世界的上下抬
                entity.setPosition(entity.position(relativeTo: nil) + [0, footLift, 0], relativeTo: nil)
                entity.components.set(Lifted())
                entity.components.set(sheetOrder(0))
            }
        }
        for child in entity.children { dull(child) }
    }

    /// 把一个实体和它的所有子实体都换成卡通着色（影子只去掉反光）。
    static func apply(to entity: Entity, hasFur: Bool = false) {
        if entity.name.hasPrefix("shadow_") {
            dull(entity)
            return
        }
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { convert($0, hasFur: hasFur) }
            entity.components.set(component)
        }
        for child in entity.children { apply(to: child, hasFur: hasFur) }
    }

    /// 天空、太阳、月亮、星星、云本来就在远处，不再加空气感。
    static func keepClear(_ entity: Entity) {
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { old in
                guard var m = old as? CustomMaterial, m.custom.value.w != inkMark else { return old }
                m.emissiveColor.color = .black
                return m
            }
            entity.components.set(component)
        }
        for child in entity.children { keepClear(child) }
    }

    /// 月亮、星星：在天上，不加空气感；夜里自己发光，不跟着变暗。
    static func glowOwn(_ entity: Entity) {
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { old in
                guard var m = old as? CustomMaterial, m.custom.value.w != inkMark else { return old }
                m.emissiveColor.color = UIColor(displayP3Red: 0, green: 1, blue: 0, alpha: 1)
                return m
            }
            entity.components.set(component)
        }
        for child in entity.children { glowOwn(child) }
    }

    /// 让一个东西安静下来（没涂的背景：淡灰底、细浅线）或者恢复醒目。
    /// tone 是安静时的底色（sRGB），amount 是褪掉几成颜色，0 就是原来的样子。影子不动。
    static func hush(_ entity: Entity, tone: SIMD3<Float>, amount: Float) {
        if entity.name.hasPrefix("shadow_") { return }
        dress(entity, tone: tone, amount: amount)
        for child in entity.children { hush(child, tone: tone, amount: amount) }
    }

    /// 只管这一个实体自己，不管子实体。
    static func dress(_ entity: Entity, tone: SIMD3<Float>, amount: Float) {
        guard var component = entity.components[ModelComponent.self] else { return }
        component.materials = component.materials.map { old in
            guard var m = old as? CustomMaterial else { return old }
            if m.custom.value.w == inkMark {
                let soft = Self.soft(amount)
                m.custom.value = [inkLine + (softLine - inkLine) * soft, soft, 0, inkMark]
            } else {
                m.custom.value = SIMD4(tone, amount)
            }
            return m
        }
        entity.components.set(component)
    }

    /// 只换贴图，材质已经是卡通材质时用。
    static func retexture(_ old: any Material, texture: TextureResource) -> any Material {
        if old is UnlitMaterial || isInk(old) { return old }   // 描边外壳不换
        if var m = old as? CustomMaterial {
            if m.custom.value.w == inkMark { return old }
            m.baseColor = CustomMaterial.BaseColor(tint: .white, texture: CustomMaterial.Texture(texture))
            return m
        }
        return material(replacing: old, texture: texture)
    }
}
