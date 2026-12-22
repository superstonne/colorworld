import SpriteKit
import SwiftUI

/// 把 SpriteKit 世界放进 SwiftUI，并接上手势：单指拖动、双指缩放、点击。
struct WorldView: UIViewRepresentable {
    let scene: WorldScene

    func makeCoordinator() -> Coordinator { Coordinator(scene: scene) }

    func makeUIView(context: Context) -> SKView {
        let view = SKView()
        view.ignoresSiblingOrder = false
        view.preferredFramesPerSecond = 60
        view.isMultipleTouchEnabled = true
        view.presentScene(scene)
        let c = context.coordinator
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        pan.delegate = c
        pinch.delegate = c
        for g in [pan, pinch, tap] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }
        return view
    }

    func updateUIView(_ view: SKView, context: Context) {
        if view.scene !== scene {
            context.coordinator.scene = scene
            view.presentScene(scene, transition: .crossFade(withDuration: 0.8))
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var scene: WorldScene
        private var last = CGPoint.zero

        init(scene: WorldScene) { self.scene = scene }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            if g.state == .began { last = .zero }
            scene.pan(by: CGPoint(x: t.x - last.x, y: t.y - last.y))
            last = t
            if g.state == .ended || g.state == .cancelled { last = .zero }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard g.state == .changed || g.state == .began else { return }
            scene.pinch(by: g.scale, around: g.location(in: g.view))
            g.scale = 1
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            scene.tap(at: g.location(in: g.view))
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
