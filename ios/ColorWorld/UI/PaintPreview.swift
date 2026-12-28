import RealityKit
import SwiftUI

/// 画板旁边的小 3D 预览：正在画的那个元素慢慢转，停笔后就出现在它身上。
/// 它站在世界很远的下方，画画时世界的镜头转过来拍它，不另开一个 3D 画面。
@MainActor
final class PreviewStage {
    /// 模型的中心在原点，外框的对角线是 1 米，所以怎么转都在直径 1 米的圆里。
    let holder = Entity()
    private var angle: Float = 0
    private var copy: Entity?
    private var waiting: Task<Void, Never>?
    private weak var current: PaperEngine?
    /// 印好的线换成什么颜色（吃的用），见 PaperEngine.textureImage。
    private var ink: UIColor?
    /// 长毛的动物身上印的线，见 World3D.furLines。
    private var coat: CGImage?
    /// 刚换上新的一笔：旧的还剩几秒化完。
    private var fading: Float = 0
    private static let fade: Float = 0.25

    func clear() {
        holder.children.removeAll()
        waiting?.cancel()
        copy = nil
        current = nil
    }

    func show(_ model: Entity, engine: PaperEngine, ink: UIColor? = nil, coat: CGImage? = nil) {
        clear()
        self.ink = ink
        self.coat = coat
        fading = 0
        angle = 0
        current = engine
        let fit = Entity(), copy = model.clone(recursive: true)
        self.copy = copy
        copy.isEnabled = true
        // 环境里的东西挂在岛下面，岛自己有转向：按在世界里的样子摆正
        copy.transform = Transform(matrix: model.transformMatrix(relativeTo: nil))
        // 预览里永远是她画的原色，不跟着世界里没涂的背景一起变灰
        Toon.hush(copy, tone: .one, amount: 0)
        Lush.undress(copy)
        Toon.tuck(copy, under: [])      // 预览里没穿衣服，毛都在
        if ink != nil { Lush.line(copy, LushMix.line(soft: 0, warm: 1, gone: 0)) }      // 吃的：和世界里一样的细线
        hideShadows(copy)
        // 先把模型的中心挪到原点，再整体缩放，镜头对准原点
        fit.addChild(copy)
        let bounds = copy.visualBounds(relativeTo: fit)
        guard !bounds.isEmpty, simd_length(bounds.extents).isFinite else { return }
        copy.position -= bounds.center
        fit.scale = SIMD3(repeating: 1 / max(simd_length(bounds.extents), 0.01))
        holder.addChild(fit)
        // 世界里已经贴着上次画的样子，这里只在后台换成最新的
        waiting = Task { @MainActor [weak self] in await self?.wear(engine) }
    }

    /// 脚下的影子不要，也不算进大小里。
    private func hideShadows(_ entity: Entity) {
        for child in Array(entity.children) {
            if child.name.hasPrefix("shadow_") { child.removeFromParent() } else { hideShadows(child) }
        }
    }

    /// 每帧按累计角度直接算朝向，不连乘四元数，误差不会越积越大。
    func spin(_ dt: Float) {
        angle = (angle + dt * 0.6).truncatingRemainder(dividingBy: 2 * .pi)
        holder.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        guard fading > 0, let copy else { return }
        fading = max(0, fading - dt)
        Lush.blend(copy, old: LushMix.old(Self.fade - fading, of: Self.fade))
    }

    /// 停笔 0.25 秒后才换贴图。画线时完全不碰它，手指底下的线才跟得上。
    func refresh(_ engine: PaperEngine) {
        guard engine === current else { return }
        waiting?.cancel()
        waiting = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await self?.wear(engine)
        }
    }

    /// 贴图在后台准备好再换上，不挡住主线程。预览很小，半张大小就够清楚。
    private func wear(_ engine: PaperEngine) async {
        guard engine === current, let copy, let image = engine.textureImage(scale: 1, ink: ink, coat: coat),
              let texture = try? await TextureResource(image: image, options: .init(semantic: .color)),
              engine === current, copy === self.copy, !Task.isCancelled else { return }
        // 旧的慢慢化成新的，不闪一下（只有新画面的材质会）
        Lush.keepOld(copy, paper: Lush.paper(of: copy))
        apply(texture, to: copy)
        fading = Self.fade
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
