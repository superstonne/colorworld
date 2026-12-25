import SwiftUI

// 全 App 公用的动画参数和切换。画面上任何东西出现、消失、移动、变色、变大小，都从这里挑一个，不要另写数字：
//
//   变色、变淡、选中         withAnimation(Ease.quick) 或 .animation(Ease.quick, value: …)
//   小东西冒出来、收起来     .transition(.pop)，配 Ease.pop；一出现就弹用 .popIn(order:)（Motion.swift）
//   挪位置、变大小、换内容   Ease.settle；数字加 .contentTransition(.numericText())
//   气泡从头像那里冒出来     .transition(.bubble)
//   按着的东西打开一整页     .transition(.grow(from: 点的地方))，配 Ease.page；关上时缩回同一个地方
//   往里走一层、退出来一层   .transition(.dive(at: 要去的地方))，配 Ease.page
//   3D 里的东西              Ease.smooth(k) 算进度；收走用 World3D.shrinkAway，不要直接 removeFromParent
//
// 同一类页面只用一种切换，去和回是同一个动画倒着放。都不到半秒，放到一半可以反过来。
// 开了「减弱动态效果」，这里的切换自动变成淡入淡出。

enum Ease {
    /// 变色、变淡、按下
    static let quick = Animation.easeOut(duration: 0.18)
    /// 淡入淡出
    static let fade = Animation.easeInOut(duration: 0.28)
    /// 冒出来，过头一点再收回来
    static let pop = Animation.spring(response: 0.36, dampingFraction: 0.6)
    /// 挪过去、变大小，稳稳停下
    static let settle = Animation.spring(response: 0.38, dampingFraction: 0.82)
    /// 换一整页
    static let page = Animation.smooth(duration: 0.45)
    /// 天慢慢黑下来：该休息了
    static let dusk = Animation.easeInOut(duration: 0.9)

    /// 3D 里每帧自己算的：0–1 的进度，两头慢、中间快。
    static func smooth(_ t: Float) -> Float {
        let k = min(max(t, 0), 1)
        return k * k * (3 - 2 * k)
    }
}

@MainActor
extension AnyTransition {
    private static var isGentle: Bool { UIAccessibility.isReduceMotionEnabled }

    /// 小东西：弹出来，缩回去。
    static var pop: AnyTransition { isGentle ? .opacity : .scale(scale: 0.4).combined(with: .opacity) }

    /// 气泡：从左下角说话的人那里冒出来，淡掉。
    static var bubble: AnyTransition {
        isGentle ? .opacity : .asymmetric(insertion: .scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity), removal: .opacity)
    }

    /// 一整页：从点的地方长出来，关上时缩回去。画板从要涂的东西里长出来，「我的创作」从它的按钮里长出来。
    static func grow(from spot: UnitPoint) -> AnyTransition { isGentle ? .opacity : .scale(scale: 0.18, anchor: spot).combined(with: .opacity) }

    /// 外面的一层（宇宙）：走进去时朝着那座岛放大、散开，露出里面的世界；出来时倒着收回来。
    static func dive(at spot: UnitPoint) -> AnyTransition { isGentle ? .opacity : .scale(scale: 2.1, anchor: spot).combined(with: .opacity) }
}

extension UnitPoint {
    /// 画面上的一个点换成几成的位置，不贴着边。
    init(_ point: CGPoint, in size: CGSize) {
        self.init(x: min(max(point.x / max(size.width, 1), 0.06), 0.94), y: min(max(point.y / max(size.height, 1), 0.06), 0.94))
    }
}

/// 打开 App：启动画面的夜空淡开，露出宇宙，不是一下子换过去。
struct LaunchVeil: View {
    @State private var isOpen = false

    var body: some View {
        Color("LaunchSky")
            .ignoresSafeArea()
            .opacity(isOpen ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.6).delay(0.05)) { isOpen = true } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
