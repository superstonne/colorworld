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
