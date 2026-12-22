import SpriteKit
import UIKit

/// 环境元素原地怎么动，以及唤醒时的小特效。
enum Motion {
    static func apply(_ kind: String, to node: SKSpriteNode, rect: CGRect) {
        node.removeAction(forKey: "motion")
        node.position = CGPoint(x: rect.midX, y: rect.midY)
        node.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        switch kind {
        case "sway": // 树、花、草：以底部为轴轻轻摆
            node.anchorPoint = CGPoint(x: 0.5, y: 0)
            node.position = CGPoint(x: rect.midX, y: rect.minY)
            let a = 0.025 * 300 / max(rect.height, 150)
            node.run(.repeatForever(.sequence([
                .rotate(toAngle: a, duration: 1.6), .rotate(toAngle: -a, duration: 1.6),
            ])), withKey: "motion")
        case "drift": // 云：慢慢左右飘
            node.run(.repeatForever(.sequence([
                .moveBy(x: 60, y: 0, duration: 9), .moveBy(x: -60, y: 0, duration: 9),
            ])), withKey: "motion")
        case "glow": // 太阳、月亮：呼吸一样地放大发亮
            node.run(.repeatForever(.sequence([.scale(to: 1.04, duration: 1.4), .scale(to: 1, duration: 1.4)])),
                     withKey: "motion")
        case "twinkle": // 星星
            node.run(.repeatForever(.sequence([
                .wait(forDuration: 0.5, withRange: 2), .fadeAlpha(to: 0.55, duration: 0.25), .fadeAlpha(to: 1, duration: 0.35),
            ])), withKey: "motion")
        case "flow": // 河水：画面里一层层波纹往前走
            node.shader = flowShader
        default:
            break
        }
    }

    private static let flowShader: SKShader = {
        let source = """
        void main() {
            vec2 uv = v_tex_coord;
            float w = 0.0025 * sin(uv.x * 38.0 - u_time * 2.2) + 0.0018 * sin(uv.y * 23.0 + u_time * 1.4);
            vec4 c = texture2D(u_texture, uv + vec2(0.0, w));
            vec4 base = texture2D(u_texture, uv);
            gl_FragColor = vec4(c.rgb, base.a) * v_color_mix.a;
        }
        """
        return SKShader(source: source)
    }()

    /// 唤醒：弹一下。
    static func bloom(_ node: SKNode) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let x = node.xScale, y = node.yScale
        node.run(.sequence([
            .scaleX(to: x * 1.12, y: y * 1.12, duration: 0.18), .scaleX(to: x * 0.96, y: y * 0.96, duration: 0.14),
            .scaleX(to: x, y: y, duration: 0.12),
        ]))
    }

    /// 点到环境元素：轻轻抖一下。
    static func nudge(_ node: SKNode) {
        guard node.action(forKey: "nudge") == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        node.run(.sequence([.moveBy(x: 0, y: 6, duration: 0.08), .moveBy(x: 0, y: -6, duration: 0.12)]), withKey: "nudge")
    }

    /// 提示光环：一圈柔和的光慢慢放大淡出。
    static func halo(at p: CGPoint, in parent: SKNode) {
        let ring = SKShapeNode(circleOfRadius: 60)
        ring.strokeColor = UIColor(hex: "#ffd60a")
        ring.lineWidth = 10
        ring.glowWidth = 12
        ring.fillColor = .clear
        ring.position = p
        ring.zPosition = 480
        parent.addChild(ring)
        let grow = SKAction.group([.scale(to: 2.4, duration: 1.1), .fadeOut(withDuration: 1.1)])
        ring.run(.sequence([.repeat(.sequence([.scale(to: 1, duration: 0), .fadeAlpha(to: 1, duration: 0), grow]), count: 2),
                            .removeFromParent()]))
    }

    /// 守护者之门：一道发光的拱门，里面的光慢慢转。
    static func portal() -> SKNode {
        let node = SKNode()
        let arch = CGMutablePath()
        arch.move(to: CGPoint(x: -90, y: 0))
        arch.addLine(to: CGPoint(x: -90, y: 140))
        arch.addArc(center: CGPoint(x: 0, y: 140), radius: 90, startAngle: .pi, endAngle: 0, clockwise: true)
        arch.addLine(to: CGPoint(x: 90, y: 0))
        let frame = SKShapeNode(path: arch)
        frame.strokeColor = UIColor(hex: "#1c1c1e")
        frame.lineWidth = 10
        frame.fillColor = UIColor(hex: "#fff3a3").withAlphaComponent(0.85)
        frame.glowWidth = 0
        node.addChild(frame)
        let light = SKShapeNode(ellipseOf: CGSize(width: 120, height: 180))
        light.position = CGPoint(x: 0, y: 120)
        light.fillColor = UIColor(hex: "#ffffff").withAlphaComponent(0.7)
        light.strokeColor = .clear
        light.glowWidth = 18
        node.addChild(light)
        if !UIAccessibility.isReduceMotionEnabled {
            light.run(.repeatForever(.sequence([.scale(to: 1.08, duration: 1.2), .scale(to: 0.94, duration: 1.2)])))
            for i in 0..<6 {
                let star = SKShapeNode(circleOfRadius: 6)
                star.fillColor = [UIColor(hex: "#ffd60a"), UIColor(hex: "#ff8fa3"), UIColor(hex: "#5ac8fa")][i % 3]
                star.strokeColor = .clear
                let orbit = SKNode()
                orbit.position = CGPoint(x: 0, y: 120)
                orbit.zRotation = CGFloat(i) / 6 * .pi * 2
                star.position = CGPoint(x: 120, y: 0)
                orbit.addChild(star)
                node.addChild(orbit)
                orbit.run(.repeatForever(.rotate(byAngle: .pi * 2, duration: 6)))
            }
        }
        return node
    }

    /// 一圈魔法光点。
    static func sparkle(at p: CGPoint, in parent: SKNode) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let colors: [UIColor] = [UIColor(hex: "#ffd60a"), UIColor(hex: "#ff8fa3"), UIColor(hex: "#5ac8fa"), .white]
        for i in 0..<22 {
            let dot = SKShapeNode(circleOfRadius: .random(in: 4...9))
            dot.fillColor = colors[i % colors.count]
            dot.strokeColor = .clear
            dot.position = p
            dot.zPosition = 500
            parent.addChild(dot)
            let angle = CGFloat(i) / 22 * .pi * 2 + .random(in: -0.2...0.2)
            let r = CGFloat.random(in: 80...190)
            let fly = SKAction.moveBy(x: cos(angle) * r, y: sin(angle) * r, duration: 0.7)
            fly.timingMode = .easeOut
            dot.run(.sequence([.group([fly, .sequence([.wait(forDuration: 0.35), .fadeOut(withDuration: 0.35)])]),
                               .removeFromParent()]))
        }
    }
}
