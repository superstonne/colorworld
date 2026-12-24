import RealityKit
import SwiftUI

/// 画板旁边的小 3D 预览：正在画的那个元素慢慢转，每一笔马上出现在它身上。
/// 用同一张贴图资源反复替换内容，不重建材质，涂得快也不卡。
struct PaintPreview: View {
    let model: Entity
    let engine: PaperEngine
    @State private var texture: TextureResource?
    @State private var spin: Entity?
    @State private var lastUpdate = Date.distantPast
    @State private var pending = false
    @State private var updates: EventSubscription?

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let holder = Entity()
            let fit = Entity()
            let copy = model.clone(recursive: true)
            // 世界里没涂过的东西是褪色的，画板旁边要看到她真正的颜色
            Toon.hush(copy, tone: .one, amount: 0)
            // 先把模型的中心挪到原点，再整体缩放到约一米大，镜头对准原点
            fit.addChild(copy)
            let bounds = copy.visualBounds(relativeTo: fit)
            let size = max(bounds.extents.x, bounds.extents.y, bounds.extents.z, 0.01)
            copy.position -= bounds.center
            fit.scale = SIMD3(repeating: 1 / size)
            holder.addChild(fit)
            content.add(holder)
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 35
            camera.look(at: .zero, from: [0, 0.35, 1.9], relativeTo: nil)
            content.add(camera)
            let light = DirectionalLight()
            light.light.intensity = 2500
            light.look(at: .zero, from: [1, 2, 2], relativeTo: nil)
            content.add(light)
            spin = holder
            if let image = engine.textureImage(),
               let made = try? TextureResource.generate(from: image, options: .init(semantic: .color)) {
                texture = made
                apply(made, to: copy)
            }
            updates = content.subscribe(to: SceneEvents.Update.self) { event in
                MainActor.assumeIsolated {
                    // 每帧按累计角度直接算朝向，不连乘四元数，误差不会越积越大
                    let a = (holder.components[SpinAngle.self]?.value ?? 0) + Float(event.deltaTime) * 0.6
                    holder.components.set(SpinAngle(value: a.truncatingRemainder(dividingBy: 2 * .pi)))
                    holder.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paintChanged)) { note in
            guard (note.object as AnyObject?) === engine else { return }
            refresh()
        }
        .accessibilityHidden(true)
    }

    /// 最多每 0.1 秒换一次贴图；中间来的改动合并到下一次。
    private func refresh() {
        let wait = 0.1 - Date().timeIntervalSince(lastUpdate)
        guard wait <= 0 else {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                pending = false
                refresh()
            }
            return
        }
        lastUpdate = Date()
        guard let texture, let image = engine.textureImage(scale: 1) else { return }
        try? texture.replace(withImage: image, options: .init(semantic: .color))
    }

    private func apply(_ texture: TextureResource, to entity: Entity) {
        if var component = entity.components[ModelComponent.self] {
            component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
            entity.components.set(component)
        }
        for child in entity.children { apply(texture, to: child) }
    }
}

/// 预览模型转到了多少度。
struct SpinAngle: Component {
    var value: Float
}

extension Notification.Name {
    /// 画板上有了新的一笔或新的填色，object 是 PaperEngine。
    static let paintChanged = Notification.Name("ColorWorld.paintChanged")
}
