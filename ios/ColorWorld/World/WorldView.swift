import RealityKit
import SwiftUI
import UIKit

/// 把 3D 世界放进 SwiftUI。手势只有四种：点一下、按住 1 秒、单指拖、双指放大缩小。
/// 上面盖一层透明的 UIView 收触摸，由 Fingers 一处判断是哪一种，几个手势识别器不会互相抢。
struct WorldView: View {
    /// 不抓住世界：RealityView 撤下来以后，系统还会留着搭它的那个闭包，这里抓着的话每去一个世界就多占七十多兆。
    weak var world: World3D?
    /// 点到的东西，和手指在画面上的位置。
    var onTap: (Entity, CGPoint) -> Void
    /// 点在天空的空白处，什么也没点到。
    var onTapNothing: (CGPoint) -> Void = { _ in }
    /// 长按 1 秒：重新画（SPEC 5.4）。
    var onLongPress: (Entity) -> Void = { _ in }
    /// 按住它有没有用；有用才画光圈。
    var canHold: (Entity) -> Bool = { _ in false }
    /// 手指正按在哪，光圈画在那里。
    @State private var held: CGPoint?
    @State private var updates: EventSubscription?

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            // 转镜头时系统默认会加拖影，整个画面跟着糊：关掉，显卡也省一点。景深和噪点用不上
            content.renderingEffects.motionBlur = .disabled
            content.renderingEffects.depthOfField = .disabled
            content.renderingEffects.cameraGrain = .disabled
            // 边缘每个像素取 4 个点。这一项的默认值苹果没写明，机器够快就写死
            if LushGate.shared.level >= .high { content.renderingEffects.antialiasing = .multisample4X }
            guard let world else { return }
            content.add(world.root)
            updates = content.subscribe(to: SceneEvents.Update.self) { [weak world] event in
                MainActor.assumeIsolated { world?.update(dt: Float(event.deltaTime)) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { world?.viewSize = $0 }
        .overlay {
            ZStack { if let held { HoldRing(point: held).transition(.scale(scale: 1.2).combined(with: .opacity)) } }
                .animation(.easeOut(duration: 0.18), value: held)
        }
        .overlay { TouchLayer(action: act, onHold: hold) }
    }

    private func act(_ action: Fingers.Action) {
        guard let world else { return }
        switch action {
        case .grab:
            world.grab()
        case .drag(let dx, let dy, let dt):
            world.drag(dx: dx, dy: dy, dt: dt)
        case .pinch(let factor, let from, let to):
            world.pinch(by: factor, from: Self.point(from), to: Self.point(to))
        case .twist, .press, .slide, .drop, .cancel:
            break       // 世界里双指只放大缩小，单指也不搭东西
        case .release(let still):
            world.release(still: still)
        case .tap(let at):
            let p = Self.point(at)
            if let entity = world.pick(at: p) { onTap(entity, p) } else { onTapNothing(p) }
        case .longPress(let at):
            if let entity = world.pick(at: Self.point(at)) { onLongPress(entity) }
        }
    }

    /// 按住了一小会儿：at 是手指的位置；nil 是松开了、挪开了，或者已经满了。
    private func hold(_ at: CGPoint?) {
        guard let at, let world else { return held = nil }
        if let entity = world.pick(at: at), canHold(entity) { held = at }
    }

    private static func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
}

/// 透明的一层，只收触摸。
struct TouchLayer: UIViewRepresentable {
    let action: @MainActor (Fingers.Action) -> Void
    let onHold: @MainActor (CGPoint?) -> Void
    /// 两根手指能拧着转（我的小岛）。
    var twists = false
    /// 单指是搭东西（我的小岛）。
    var builds = false

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView(action: action, onHold: onHold)
        view.twists = twists
        view.builds = builds
        return view
    }
    func updateUIView(_ view: TouchView, context: Context) {
        view.action = action
        view.onHold = onHold
    }
}

/// 把 UIKit 的触摸交给 Fingers，长按的 1 秒在这里数。
final class TouchView: UIView {
    var action: @MainActor (Fingers.Action) -> Void
    private var fingers = Fingers()
    var twists: Bool {
        get { fingers.twists }
        set { fingers.twists = newValue }
    }
    var builds: Bool {
        get { fingers.builds }
        set { fingers.builds = newValue }
    }
    private var holding: Task<Void, Never>?
    /// 光圈正亮着。
    private var isHolding = false
    var onHold: @MainActor (CGPoint?) -> Void

    init(action: @escaping @MainActor (Fingers.Action) -> Void, onHold: @escaping @MainActor (CGPoint?) -> Void) {
        self.action = action
        self.onHold = onHold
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
            if isHolding {
                isHolding = false
                onHold(nil)
            }
        }
        for item in actions { action(item) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { perform(fingers.begin(finger(touch), time: touch.timestamp)) }
        guard fingers.isPressed, holding == nil, let at = touches.first?.location(in: self) else { return }
        let isBuilding = builds
        holding = Task { @MainActor [weak self] in
            // 搭东西时没有光圈，拿起来的样子就看得见
            if isBuilding {
                try? await Task.sleep(nanoseconds: UInt64(Fingers.liftSeconds * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                return self.perform(self.fingers.hold())
            }
            // 先等一小会儿再画光圈：只是点一下时不闪
            try? await Task.sleep(nanoseconds: UInt64(HoldRing.wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.isHolding = true
            self?.onHold(at)
            try? await Task.sleep(nanoseconds: UInt64((Fingers.holdSeconds - HoldRing.wait) * 1_000_000_000))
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
