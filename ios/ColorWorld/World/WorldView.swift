import RealityKit
import SwiftUI
import UIKit

/// 把 3D 世界放进 SwiftUI。手势只有四种：点一下、按住 1 秒、单指拖、双指放大缩小。
/// 上面盖一层透明的 UIView 收触摸，由 Fingers 一处判断是哪一种，几个手势识别器不会互相抢。
struct WorldView: View {
    let world: World3D
    /// 点到的东西，和手指在画面上的位置。
    var onTap: (Entity, CGPoint) -> Void
    /// 点在天空的空白处，什么也没点到。
    var onTapNothing: (CGPoint) -> Void = { _ in }
    /// 长按 1 秒：重新画（SPEC 5.4）。
    var onLongPress: (Entity) -> Void = { _ in }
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
        .overlay { TouchLayer(action: act) }
    }

    private func act(_ action: Fingers.Action) {
        switch action {
        case .grab:
            world.grab()
        case .drag(let dx, let dy, let dt):
            world.drag(dx: dx, dy: dy, dt: dt)
        case .pinch(let factor, let from, let to):
            world.pinch(by: factor, from: Self.point(from), to: Self.point(to))
        case .release(let still):
            world.release(still: still)
        case .tap(let at):
            let p = Self.point(at)
            if let entity = world.pick(at: p) { onTap(entity, p) } else { onTapNothing(p) }
        case .longPress(let at):
            if let entity = world.pick(at: Self.point(at)) { onLongPress(entity) }
        }
    }

    private static func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
}

/// 透明的一层，只收触摸。
private struct TouchLayer: UIViewRepresentable {
    let action: @MainActor (Fingers.Action) -> Void

    func makeUIView(context: Context) -> TouchView { TouchView(action: action) }
    func updateUIView(_ view: TouchView, context: Context) { view.action = action }
}

/// 把 UIKit 的触摸交给 Fingers，长按的 1 秒在这里数。
private final class TouchView: UIView {
    var action: @MainActor (Fingers.Action) -> Void
    private var fingers = Fingers()
    private var holding: Task<Void, Never>?

    init(action: @escaping @MainActor (Fingers.Action) -> Void) {
        self.action = action
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func finger(_ touch: UITouch) -> Fingers.Finger {
        let p = touch.location(in: self)
        return Fingers.Finger(id: ObjectIdentifier(touch), at: SIMD2<Float>(Float(p.x), Float(p.y)))
    }

    private func perform(_ actions: [Fingers.Action]) {
        // 挪开了、抬起来了、来了第二根手指：不再等长按
        if !fingers.isPressed {
            holding?.cancel()
            holding = nil
        }
        for item in actions { action(item) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { perform(fingers.begin(finger(touch), time: touch.timestamp)) }
        guard fingers.isPressed, holding == nil else { return }
        holding = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Fingers.holdSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.perform(self.fingers.hold())
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let time = touches.first?.timestamp else { return }
        perform(fingers.move(touches.map { finger($0) }, time: time))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { perform(fingers.end(finger(touch), time: touch.timestamp)) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { perform(fingers.end(finger(touch), time: touch.timestamp, cancelled: true)) }
    }

    /// 换世界、画面拿掉时手指还按着：当成松手。
    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { perform(fingers.drop()) }
    }
}
