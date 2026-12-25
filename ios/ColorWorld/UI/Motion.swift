import SwiftUI

/// 界面上各处共用的小动作。减弱动态效果时都不动，只留淡入淡出。
@MainActor private var isGentle: Bool { UIAccessibility.isReduceMotionEnabled }

/// 点一次动一下：beats 每加 1 就从头到尾动一遍，停在整数上时和没动一样，所以随时可以再点。
struct Beat: ViewModifier, Animatable {
    enum Kind {
        /// 往上一跳，落地时压扁一点
        case hop
        /// 左右晃一晃，像推了推锁着的门
        case wiggle
        /// 鼓一下
        case pop
    }

    let kind: Kind
    var beats: CGFloat

    var animatableData: CGFloat {
        get { beats }
        set { beats = newValue }
    }

    /// 现在动到几成，0 是没在动。
    static func share(_ beats: CGFloat) -> CGFloat { beats - beats.rounded(.down) }

    func body(content: Content) -> some View {
        let k = Self.share(beats), up = sin(k * .pi)
        switch kind {
        case .hop:
            let press = k > 0.78 ? sin((k - 0.78) / 0.22 * .pi) * 0.08 : 0
            content.scaleEffect(x: 1 + press, y: 1 - press, anchor: .bottom).offset(y: -16 * up)
        case .wiggle:
            content.rotationEffect(.degrees(sin(k * .pi * 6) * 6 * (1 - k)))
        case .pop:
            content.scaleEffect(1 + 0.35 * up)
        }
    }
}

extension View {
    func beat(_ kind: Beat.Kind, _ beats: CGFloat) -> some View { modifier(Beat(kind: kind, beats: beats)) }
    /// 一出现就弹出来。order：排第几个，一个接一个。
    func popIn(order: Int = 0, from anchor: UnitPoint = .center, isOn: Bool = true) -> some View { modifier(PopIn(order: order, anchor: anchor, isShown: !isOn)) }
    /// 一直轻轻地呼吸，看着是活的。
    func breathing(_ depth: CGFloat = 0.03, seconds: Double = 1.8) -> some View { modifier(Breathing(depth: depth, seconds: seconds)) }
}

/// 让 beats 从头到尾走一遍。
@MainActor
func playBeat(_ beats: Binding<CGFloat>, seconds: Double) {
    guard !isGentle else { return }
    // 上一下还没动完就又点了：直接落到整数，从头再来
    let next = beats.wrappedValue.rounded(.down) + 1
    withAnimation(.linear(duration: seconds)) { beats.wrappedValue = next }
}

private struct PopIn: ViewModifier {
    let order: Int
    let anchor: UnitPoint
    @State private var isShown: Bool

    init(order: Int, anchor: UnitPoint, isShown: Bool) {
        self.order = order
        self.anchor = anchor
        _isShown = State(initialValue: isShown)
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(isShown || isGentle ? 1 : 0.4, anchor: anchor)
            .opacity(isShown ? 1 : 0)
            .onAppear {
                guard !isShown else { return }
                let grow: Animation = isGentle ? Ease.quick : Ease.pop
                withAnimation(grow.delay(Double(order) * 0.05)) { isShown = true }
            }
    }
}

private struct Breathing: ViewModifier {
    let depth: CGFloat
    let seconds: Double
    @State private var isIn = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isIn ? 1 + depth : 1, anchor: .bottom)
            .animation(.easeInOut(duration: seconds).repeatForever(autoreverses: true), value: isIn)
            .onAppear { isIn = !isGentle }
    }
}

/// 手指点在草地、河水、天空上：点到的地方荡开一圈光，溅起几颗小亮点。这些大块的东西自己不弹，不然看不出点中了。
struct TouchRipple: View {
    @Environment(\.unit) private var u
    let ripple: AppModel.Ripple

    var body: some View {
        TimelineView(.animation) { context in
            let t = min(1, max(0, context.date.timeIntervalSince(ripple.at) / AppModel.Ripple.seconds))
            let out = CGFloat(1 - pow(1 - t, 3)), glow = 1 - t * t
            ZStack {
                ring(out, start: 14, end: 58, width: 5).opacity(glow)
                ring(out, start: 6, end: 32, width: 3).opacity(glow * 0.7)
                if !isGentle {
                    ForEach(0..<7, id: \.self) { i in
                        let a = CGFloat(i) / 7 * 2 * .pi, far: CGFloat = (18 + 50 * out) * u, side: CGFloat = 8 * u * (1.2 - out)
                        Circle().fill(Color.hex(i % 2 == 0 ? "#ffe27a" : "#ffffff"))
                            .frame(width: side, height: side)
                            .offset(x: cos(a) * far, y: sin(a) * far)
                            .opacity(glow)
                    }
                }
            }
            .position(ripple.point)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ring(_ out: CGFloat, start: CGFloat, end: CGFloat, width: CGFloat) -> some View {
        let r = isGentle ? end : start + (end - start) * out
        return Circle()
            .stroke(Color.white, lineWidth: width * u * (1.1 - out * 0.7))
            .shadow(color: Color.hex("#ffd36b"), radius: 6 * u)
            .frame(width: r * 2 * u, height: r * 2 * u)
    }
}

/// 按住不放时，手指周围的光圈慢慢画满；满了就进画板。先按到 Self.wait 秒才出来，点一下时看不到它。
struct HoldRing: View {
    static let wait = 0.3
    @Environment(\.unit) private var u
    let point: CGPoint
    @State private var full: CGFloat = 0

    var body: some View {
        let side = max(124 * u, 110)      // 要比手指大一圈，不然被手挡住
        ZStack {
            Circle().stroke(Color.white.opacity(0.45), lineWidth: 9 * u)
            Circle().trim(from: 0, to: full)
                .stroke(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 9 * u, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Color.hex("#ffd36b"), radius: 8 * u)
        }
        .frame(width: side, height: side)
        .popIn()
        .position(point)
        .onAppear { withAnimation(.linear(duration: Fingers.holdSeconds - Self.wait)) { full = 1 } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 活过来的东西变出一颗星星，划一道弧线飞进右上角的计数里。
struct StarFlight: View {
    /// 飞多久；飞到时计数跳一下（StarCount）。
    static let seconds = 0.75
    @Environment(\.unit) private var u
    let star: AppModel.Star

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(star.at) / Self.seconds
            ZStack {
                // 后面拖着几颗越来越小的
                ForEach(0..<6, id: \.self) { i in
                    let k = t - Double(i) * 0.05
                    if k > 0, k < 1 {
                        let side: CGFloat = i == 0 ? 44 : CGFloat(22 - i * 3)
                        Image(systemName: "star.fill")
                            .font(.system(size: side * u * CGFloat(1.25 - 0.6 * k)))
                            .foregroundStyle(Color.hex(i == 0 ? "#ffc83d" : "#ffe27a"))
                            .shadow(color: Color.hex("#ffb020").opacity(0.7), radius: 8 * u)
                            .rotationEffect(.degrees(i == 0 ? k * 360 : 0))
                            .opacity(i == 0 ? min(1, k * 8) : 0.75 - Double(i) * 0.1)
                            .position(Self.spot(from: star.from, to: star.to, at: k))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 先慢后快，中间往上拱。
    static func spot(from a: CGPoint, to b: CGPoint, at t: Double) -> CGPoint {
        let k = CGFloat(t * t * (3 - 2 * t))
        let top = CGPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - 60)
        func mix(_ p: CGFloat, _ m: CGFloat, _ q: CGFloat) -> CGFloat { (1 - k) * (1 - k) * p + 2 * k * (1 - k) * m + k * k * q }
        return CGPoint(x: mix(a.x, top.x, b.x), y: max(mix(a.y, top.y, b.y), 20))
    }
}
