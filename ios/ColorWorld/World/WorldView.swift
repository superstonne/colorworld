import RealityKit
import SwiftUI
import UIKit

/// 把 3D 世界放进 SwiftUI：单指拖动平移、双指缩放（放大手指按着的地方）、双指旋转绕岛转、点选元素。
struct WorldView: View {
    let world: World3D
    /// 点到的东西，和手指在画面上的位置。
    var onTap: (Entity, CGPoint) -> Void
    /// 点在天空的空白处，什么也没点到。
    var onTapNothing: () -> Void = {}
    /// 长按 1 秒：重新画（SPEC 5.4）。
    var onLongPress: (Entity) -> Void = { _ in }
    @State private var lastDrag: CGSize = .zero
    @State private var lastScale: CGFloat = 1
    @State private var lastAngle: Angle = .zero
    /// 上一次点中东西的时间，免得同一下又当成点在空白处。
    @State private var lastHit = Date.distantPast
    @State private var updates: EventSubscription?

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(world.root)
            updates = content.subscribe(to: SceneEvents.Update.self) { event in
                MainActor.assumeIsolated { world.update(dt: Float(event.deltaTime)) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { world.viewSize = $0 }
        .gesture(
            SpatialTapGesture().targetedToAnyEntity().onEnded { value in
                lastHit = Date()
                onTap(world.pick(value.entity, at: value.location), value.location)
            }
        )
        // 点在天空或空白处时上面那个不触发：看看手指附近有没有小动物
        .simultaneousGesture(
            SpatialTapGesture().onEnded { value in
                let point = value.location, at = Date()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    guard abs(lastHit.timeIntervalSince(at)) > 0.3 else { return }
                    if let animal = world.animal(near: point) { onTap(animal, point) } else { onTapNothing() }
                }
            }
        )
        .gesture(HoldGesture { point in
            if let entity = world.entity(at: point) { onLongPress(entity) }
        })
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
                    world.zoom(by: Float(v.magnification / lastScale), at: v.startLocation)
                    lastScale = v.magnification
                }
                .onEnded { _ in
                    lastScale = 1
                    world.endPinch()
                }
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

/// 按住 1 秒不动，告诉你按在哪里。SwiftUI 的 LongPressGesture 不给位置，用系统的长按识别器。
private struct HoldGesture: UIGestureRecognizerRepresentable {
    let action: (CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// 不挡住同时进行的拖动和缩放。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 1
        hold.allowableMovement = 10
        hold.delegate = context.coordinator
        return hold
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // 刚按满 1 秒时是 began，抬手时还会再来一次 ended
        if recognizer.state == .began { action(context.converter.localLocation) }
    }
}
