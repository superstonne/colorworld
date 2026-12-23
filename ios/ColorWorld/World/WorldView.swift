import RealityKit
import SwiftUI

/// 把 3D 世界放进 SwiftUI：单指拖动平移、双指缩放、双指旋转绕岛转、点选元素。
struct WorldView: View {
    let world: World3D
    var onTap: (Entity) -> Void
    /// 长按 1 秒：重新画（SPEC 5.4）。
    var onLongPress: (Entity) -> Void = { _ in }
    @State private var lastDrag: CGSize = .zero
    @State private var lastScale: CGFloat = 1
    @State private var lastAngle: Angle = .zero
    @State private var updates: EventSubscription?

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(world.root)
            updates = content.subscribe(to: SceneEvents.Update.self) { event in
                MainActor.assumeIsolated { world.update(dt: Float(event.deltaTime)) }
            }
        }
        .gesture(
            SpatialTapGesture().targetedToAnyEntity().onEnded { value in onTap(value.entity) }
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 1).targetedToAnyEntity().onEnded { value in onLongPress(value.entity) }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { v in
                    let d = CGSize(width: v.translation.width - lastDrag.width, height: v.translation.height - lastDrag.height)
                    lastDrag = v.translation
                    world.pan(dx: Float(d.width), dy: Float(d.height))
                }
                .onEnded { _ in lastDrag = .zero }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    world.zoom(by: Float(v.magnification / lastScale))
                    lastScale = v.magnification
                }
                .onEnded { _ in lastScale = 1 }
        )
        .simultaneousGesture(
            RotateGesture()
                .onChanged { v in
                    world.turn(by: Float((v.rotation - lastAngle).radians))
                    lastAngle = v.rotation
                }
                .onEnded { _ in lastAngle = .zero }
        )
    }
}
