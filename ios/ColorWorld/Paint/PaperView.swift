import SwiftUI
import UIKit

/// 涂色纸：填色、笔迹、线稿三层叠在一起，并接收手指和手写笔。改自小画家。
struct PaperHost: UIViewRepresentable {
    let engine: PaperEngine
    var onTouch: (Tool, Bool) -> Void

    func makeUIView(context: Context) -> PaperView { PaperView(engine: engine, onTouch: onTouch) }
    func updateUIView(_ view: PaperView, context: Context) { view.onTouch = onTouch }
}

final class PaperView: UIView {
    var onTouch: (Tool, Bool) -> Void
    private let engine: PaperEngine
    private let fillLayer = CALayer(), revealLayer = CALayer(), brushLayer = CALayer(), lineLayer = CALayer()
    private let content = CALayer()
    /// 溅起的颜色、橡皮的圈，只给看，不进作品。
    private let sparks = PaperSparks()
    private var layers: [CALayer] { [fillLayer, revealLayer, brushLayer, lineLayer] }
    private var active: UITouch?
    private var revealCount = 0

    init(engine: PaperEngine, onTouch: @escaping (Tool, Bool) -> Void) {
        self.engine = engine
        self.onTouch = onTouch
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = "画纸"
        accessibilityTraits = .allowsDirectInteraction
        layer.addSublayer(content)
        for item in [fillLayer, revealLayer, brushLayer] { content.addSublayer(item) }
        // 颜色按元素轮廓裁掉；线放在外面，不然外圈的线只剩半边，里外粗细不一样
        layer.addSublayer(lineLayer)
        layer.addSublayer(sparks.layer)
        if let silhouette = engine.sheet.silhouette {
            let mask = CALayer()
            mask.contents = silhouette.alphaMask()
            content.mask = mask
        }
        fillLayer.contents = engine.fillImage()
        brushLayer.contents = engine.brushImage()
        lineLayer.contents = engine.lineImage()
        engine.onFill = { [weak self] point in self?.showFill(from: point) }
        engine.onBrush = { [weak self] in self?.showBrush() }
        engine.onUndo = { [weak self] in self?.fadeBack() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        withoutAnimation {
            content.frame = bounds
            content.mask?.frame = bounds
            for item in layers { item.frame = bounds }
            sparks.layer.frame = bounds
        }
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func showBrush() {
        withoutAnimation { brushLayer.contents = engine.brushImage() }
        NotificationCenter.default.post(name: .paintChanged, object: engine)
    }

    /// 撤销：上一步淡淡地退掉，不是一下子没了。新颜色还在晕开时就直接换。
    private func fadeBack() {
        guard revealLayer.contents == nil else { return }
        for item in [fillLayer, brushLayer] {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.22
            item.add(fade, forKey: kCATransition)
        }
    }

    /// 新颜色从手指处晕开。上一次还没晕完就先落定。
    private func showFill(from point: CGPoint?) {
        NotificationCenter.default.post(name: .paintChanged, object: engine)
        let image = engine.fillImage()
        revealCount += 1
        let token = revealCount
        withoutAnimation {
            if let pending = revealLayer.contents { fillLayer.contents = pending }
            revealLayer.contents = nil
            revealLayer.mask = nil
        }
        guard let point, !UIAccessibility.isReduceMotionEnabled, bounds.width > 0 else {
            withoutAnimation { fillLayer.contents = image }
            return
        }
        let k = bounds.width / Paper.size.width
        let center = CGPoint(x: point.x * k, y: point.y * k), radius = bounds.width * 1.3
        sparks.splash(at: center, color: engine.color)
        func circle(_ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2), transform: nil)
        }
        let mask = CAShapeLayer()
        mask.path = circle(radius)
        withoutAnimation {
            revealLayer.contents = image
            revealLayer.mask = mask
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.revealCount == token else { return }
            self.withoutAnimation {
                self.fillLayer.contents = image
                self.revealLayer.contents = nil
                self.revealLayer.mask = nil
            }
        }
        let grow = CABasicAnimation(keyPath: "path")
        grow.fromValue = circle(1)
        grow.toValue = circle(radius)
        grow.duration = 0.45
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        mask.add(grow, forKey: "grow")
        CATransaction.commit()
    }

    // MARK: 触摸

    private func paperPoint(_ touch: UITouch) -> CGPoint {
        let p = touch.preciseLocation(in: self)
        return CGPoint(x: p.x / max(bounds.width, 1) * Paper.size.width,
                       y: p.y / max(bounds.height, 1) * Paper.size.height)
    }

    private func width(_ touch: UITouch) -> CGFloat {
        guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 1 }
        return 0.5 + min(1, touch.force / touch.maximumPossibleForce * 2)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first else { return }
        if let current = active {
            // 手掌先碰到、手写笔后落下：丢掉手掌那一笔
            guard touch.type == .pencil, current.type != .pencil else { return }
            engine.cancel()
        }
        let p = paperPoint(touch)
        if engine.tool == .fill {
            let changed = engine.fill(at: p)
            // 点在外面、或者本来就是这个颜色：也让她看到点到了
            if !changed { sparks.tap(at: touch.location(in: self)) }
            onTouch(.fill, changed)
            return
        }
        active = touch
        // 刚撤销就接着画：不等它淡完，手指底下马上出线
        brushLayer.removeAnimation(forKey: kCATransition)
        if engine.tool == .eraser { sparks.showEraser(at: touch.location(in: self), width: engine.size * 1.5 * bounds.width / Paper.size.width) }
        engine.begin(at: p, width: width(touch))
        onTouch(engine.tool, true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = active, touches.contains(touch) else { return }
        for sample in event?.coalescedTouches(for: touch) ?? [touch] {
            engine.move(to: paperPoint(sample), width: width(sample))
        }
        engine.flush()
        sparks.moveEraser(to: touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

    private func finish(_ touches: Set<UITouch>) {
        guard let touch = active, touches.contains(touch) else { return }
        active = nil
        sparks.hideEraser()
        engine.end()
    }
}

extension CGImage {
    /// 灰度蒙版（白 = 透过）换成 CALayer.mask 要的透明度图：透过的地方不透明。
    func alphaMask() -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        context.clip(to: all, mask: self)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(all)
        return context.makeImage()
    }
}
