import UIKit

/// 画纸最上面的一层小动画：填色时溅起几滴颜色、没填上时轻轻一圈、橡皮跟着手指的圈。
/// 全用 Core Animation，由系统在别的进程里放，不占画线的时间；也不进作品。
@MainActor
final class PaperSparks {
    let layer = CALayer()
    private var eraser: CAShapeLayer?

    private static var isGentle: Bool { UIAccessibility.isReduceMotionEnabled }

    /// 颜色从手指下溅起来。白色在白纸上看不见，用浅灰。
    func splash(at p: CGPoint, color: String) {
        guard !Self.isGentle else { return }
        let ink = color == Paper.white ? UIColor(hex: "#d5d8e6") : UIColor(hex: color)
        let count = 8, turn = CGFloat.random(in: 0..<(2 * .pi))
        for i in 0..<count {
            let angle = turn + CGFloat(i) / CGFloat(count) * 2 * .pi, far = CGFloat.random(in: 34...64), r = CGFloat.random(in: 4...8)
            let drop = CAShapeLayer()
            drop.path = Self.circle(r)
            drop.fillColor = ink.cgColor
            // 先往外飞，再往下落一点
            let way = CGMutablePath()
            way.move(to: p)
            way.addQuadCurve(to: CGPoint(x: p.x + cos(angle) * far, y: p.y + sin(angle) * far + 16),
                             control: CGPoint(x: p.x + cos(angle) * far * 0.7, y: p.y + sin(angle) * far * 0.7 - 14))
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = way
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1.1
            shrink.toValue = 0.2
            play([move, shrink, Self.fade(from: 1)], on: drop, seconds: 0.5)
        }
    }

    /// 点到了，但没有变化：轻轻荡开一圈。
    func tap(at p: CGPoint) {
        let ring = CAShapeLayer()
        ring.path = Self.circle(24)
        ring.fillColor = nil
        ring.strokeColor = UIColor(hex: "#7b5cf0").withAlphaComponent(0.5).cgColor
        ring.lineWidth = 3
        ring.position = p
        var moves: [CAAnimation] = [Self.fade(from: 0.8)]
        if !Self.isGentle {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.35
            grow.toValue = 1.15
            moves.append(grow)
        }
        play(moves, on: ring, seconds: 0.4)
    }

    /// 橡皮擦得到多大一块，圈给她看。
    func showEraser(at p: CGPoint, width: CGFloat) {
        eraser?.removeFromSuperlayer()
        let ring = CAShapeLayer()
        ring.path = Self.circle(max(width / 2, 8))
        ring.fillColor = UIColor.white.withAlphaComponent(0.35).cgColor
        ring.strokeColor = UIColor(hex: "#ff8fb1").cgColor
        ring.lineWidth = 3
        ring.position = p
        layer.addSublayer(ring)
        eraser = ring
    }

    func moveEraser(to p: CGPoint) {
        guard let eraser else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        eraser.position = p
        CATransaction.commit()
    }

    func hideEraser() {
        guard let ring = eraser else { return }
        eraser = nil
        play([Self.fade(from: 1)], on: ring, seconds: 0.18)
    }

    /// 放完就拿掉。
    private func play(_ moves: [CAAnimation], on item: CAShapeLayer, seconds: CFTimeInterval) {
        if item.superlayer == nil { layer.addSublayer(item) }
        for move in moves { move.duration = seconds }
        let all = CAAnimationGroup()
        all.animations = moves
        all.duration = seconds
        all.timingFunction = CAMediaTimingFunction(name: .easeOut)
        all.fillMode = .forwards
        all.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { item.removeFromSuperlayer() }
        item.add(all, forKey: "spark")
        CATransaction.commit()
    }

    private static func circle(_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil) }

    private static func fade(from value: Float) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = value
        fade.toValue = 0
        return fade
    }
}
