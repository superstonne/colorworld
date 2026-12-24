import RealityKit
import SwiftUI

/// 画板上给小 3D 预览留的位置；预览本身一直挂在 RootView 上。
struct PreviewSlot: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// 画板旁边的小 3D 预览：正在画的那个元素慢慢转，每一笔马上出现在它身上。
/// 整个 App 只有这一个，画板打开时换上模型、挪到 PreviewSlot 的位置：每次新建一个 RealityView 的话，第二次起会画不出来。
struct PaintPreview: View {
    let board: AppModel.Board?
    let world: World3D?
    @State private var stage = PreviewStage()

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(stage.root)
            stage.updates = content.subscribe(to: SceneEvents.Update.self) { event in
                MainActor.assumeIsolated { stage.spin(Float(event.deltaTime)) }
            }
        }
        .onChange(of: board?.id, initial: true) {
            guard let board, let model = world?.entities[board.element.id] else {
                stage.clear()
                return
            }
            stage.show(model, engine: board.engine)
        }
        .onReceive(NotificationCenter.default.publisher(for: .paintChanged)) { note in
            guard let engine = board?.engine, (note.object as AnyObject?) === engine else { return }
            stage.refresh(engine)
        }
        .accessibilityHidden(true)
    }
}

/// 预览里的东西：灯、镜头和正在转的模型。用同一张贴图资源反复替换内容，不重建材质，涂得快也不卡。
@MainActor
private final class PreviewStage {
    let root = Entity()
    var updates: EventSubscription?
    private let holder = Entity()
    private var angle: Float = 0
    private var texture: TextureResource?
    private var lastUpdate = Date.distantPast
    private var pending = false
    private weak var current: PaperEngine?

    init() {
        root.addChild(holder)
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 35
        camera.look(at: .zero, from: [0, 0.35, 1.9], relativeTo: nil)
        root.addChild(camera)
        let light = DirectionalLight()
        light.light.intensity = 2500
        light.look(at: .zero, from: [1, 2, 2], relativeTo: nil)
        root.addChild(light)
    }

    func clear() {
        holder.children.removeAll()
        texture = nil
        current = nil
    }

    func show(_ model: Entity, engine: PaperEngine) {
        clear()
        angle = 0
        current = engine
        let fit = Entity(), copy = model.clone(recursive: true)
        // 预览里永远是她画的原色，不跟着世界里没涂的背景一起变灰
        Toon.hush(copy, tone: .one, amount: 0)
        // 先把模型的中心挪到原点，再整体缩放到约一米大，镜头对准原点
        fit.addChild(copy)
        let bounds = copy.visualBounds(relativeTo: fit)
        copy.position -= bounds.center
        fit.scale = SIMD3(repeating: 1 / max(bounds.extents.x, bounds.extents.y, bounds.extents.z, 0.01))
        holder.addChild(fit)
        guard let image = engine.textureImage(),
              let made = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        texture = made
        apply(made, to: copy)
    }

    /// 每帧按累计角度直接算朝向，不连乘四元数，误差不会越积越大。
    func spin(_ dt: Float) {
        angle = (angle + dt * 0.6).truncatingRemainder(dividingBy: 2 * .pi)
        holder.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
    }

    /// 最多每 0.1 秒换一次贴图；中间来的改动合并到下一次。
    func refresh(_ engine: PaperEngine) {
        guard engine === current else { return }
        let wait = 0.1 - Date().timeIntervalSince(lastUpdate)
        guard wait <= 0 else {
            guard !pending else { return }
            pending = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                self?.pending = false
                self?.refresh(engine)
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

extension Notification.Name {
    /// 画板上有了新的一笔或新的填色，object 是 PaperEngine。
    static let paintChanged = Notification.Name("ColorWorld.paintChanged")
}
