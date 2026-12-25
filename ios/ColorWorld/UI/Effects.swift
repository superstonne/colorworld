import SwiftUI

/// 「画好了」以后画板化成一团光点，向四周飘散（唤醒仪式的第一拍，约 0.7 秒）。
struct SparkleBurst: View {
    @Environment(\.unit) private var u
    @State private var open = false
    private let dots: [(angle: Double, distance: CGFloat, size: CGFloat, color: Color)] = (0..<36).map { i -> (angle: Double, distance: CGFloat, size: CGFloat, color: Color) in
        let colors = [Color.hex("#fff3a3"), Color.hex("#ffd60a"), Color.white, Color.hex("#ffb3c7"), Color.hex("#a5e1ff")]
        return (Double(i) / 36 * 2 * .pi + .random(in: -0.1...0.1), .random(in: 180...420), .random(in: 6...16), colors[i % colors.count])
    }

    var body: some View {
        ZStack {
            ForEach(dots.indices, id: \.self) { i in
                let dot = dots[i]
                Circle()
                    .fill(dot.color)
                    .frame(width: dot.size * u, height: dot.size * u)
                    .shadow(color: dot.color, radius: 6 * u)
                    .offset(x: open ? cos(dot.angle) * dot.distance * u : 0, y: open ? sin(dot.angle) * dot.distance * u : 0)
                    .opacity(open ? 0 : 1)
                    .scaleEffect(open ? 0.3 : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            withAnimation(.easeOut(duration: 0.7)) { open = true }
        }
        .opacity(UIAccessibility.isReduceMotionEnabled ? 0 : 1)
        .accessibilityHidden(true)
    }
}

/// 世界创造进度：一个随涂色慢慢长满的圆环，没有数字（SPEC 5.4）。
struct CreationRing: View {
    @Environment(\.unit) private var u
    let value: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.5), lineWidth: 6 * u)
            Circle()
                .trim(from: 0, to: max(0.02, value))
                .stroke(AngularGradient(colors: [Color.hex("#ff8fa3"), Color.hex("#ffd60a"), Color.hex("#34c759"),
                                                 Color.hex("#5ac8fa"), Color.hex("#a259e6"), Color.hex("#ff8fa3")],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 6 * u, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "leaf.fill")
                .font(.system(size: 14 * u, weight: .bold))
                .foregroundStyle(Style.ink.opacity(value > 0 ? 0.7 : 0.35))
        }
        .padding(9 * u)
        .frame(width: Style.secondary * u, height: Style.secondary * u)
        .glass(Circle())
        .accessibilityElement()
        .accessibilityLabel("世界创造进度")
        .accessibilityValue("\(Int(value * 100))%")
    }
}

/// 点到的东西外面亮一圈金光，跟着它走，1.5 秒后淡掉。减弱动态效果时光圈不缩放。
struct TapRing: View {
    @Environment(\.unit) private var u
    let world: World3D
    let lit: AppModel.Lit

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(lit.at), end = AppModel.Lit.seconds
            if t < end, let circle = world.circle(around: lit.element) {
                Circle()
                    .stroke(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom), lineWidth: 6 * u)
                    .shadow(color: Color.hex("#ffd36b"), radius: 12 * u)
                    .frame(width: circle.radius * 2, height: circle.radius * 2)
                    .scaleEffect(Self.size(at: t))
                    .opacity(Self.glow(at: t))
                    .position(circle.center)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 先放大过头一点，再收回来。
    private static func size(at t: Double) -> CGFloat {
        guard !UIAccessibility.isReduceMotionEnabled else { return 1 }
        let grow: Double = 0.7 + 0.3 * min(1, t / 0.2)
        let extra: Double = 0.1 * max(0, 1 - abs(t - 0.2) / 0.18)
        return CGFloat(grow + extra)
    }

    /// 很快亮起来，最后 0.4 秒淡掉。
    private static func glow(at t: Double) -> Double {
        let on: Double = min(1, t / 0.08), off: Double = min(1, (AppModel.Lit.seconds - t) / 0.4)
        return max(0, min(on, off))
    }
}

/// 一只小手一下一下地点，告诉她「点这里」。不认字也看得懂。
struct TapHand: View {
    let size: CGFloat
    @State private var down = false

    var body: some View {
        Image(systemName: "hand.point.up.left.fill")
            .font(.system(size: size * 0.8))
            .foregroundStyle(Color.hex("#ffe0c2"))
            .shadow(color: Color.hex("#5a3a12").opacity(0.55), radius: size * 0.05)
            .frame(width: size, height: size)
            .scaleEffect(down ? 0.86 : 1.06, anchor: .topLeading)
            .offset(x: down ? 0 : size * 0.16, y: down ? 0 : size * 0.16)
            .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: down)
            .onAppear { down = !UIAccessibility.isReduceMotionEnabled }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 等着孩子涂的那个外面隔一会儿亮一圈柔光，小手点着它，跟着它走。
struct HeroHint: View {
    @Environment(\.unit) private var u
    let world: World3D
    let element: String
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let glow = Self.glow(at: context.date.timeIntervalSince(start))
            if glow > 0, let circle = world.circle(around: element) {
                ZStack {
                    Circle()
                        .stroke(Color.hex("#ffe27a"), lineWidth: 5 * u)
                        .shadow(color: Color.hex("#ffd36b"), radius: 14 * u)
                        .frame(width: circle.radius * 2, height: circle.radius * 2)
                        .position(circle.center)
                    TapHand(size: 64 * u)
                        // 它在画面外面时，小手停在边上
                        .position(x: min(max(circle.center.x + circle.radius * 0.6 + 20 * u, 60 * u), world.viewSize.width - 60 * u),
                                  y: min(max(circle.center.y + circle.radius * 0.6 + 20 * u, 60 * u), world.viewSize.height - 60 * u))
                }
                .opacity(glow)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 等 1.5 秒，亮 4 秒、歇 2.5 秒，来回。
    private static func glow(at t: Double) -> Double {
        guard t > 1.5 else { return 0 }
        let phase = (t - 1.5).truncatingRemainder(dividingBy: 6.5)
        return max(0, min(1, phase / 0.5, (4 - phase) / 0.5))
    }
}

/// 点了草地、树这种主角以外的东西后，在手指点的地方冒出来的小画笔。点它才进画板。
struct PenPrompt: View {
    @Environment(\.unit) private var u
    let pen: AppModel.Pen
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            // 按钮不小于 64 点，也不贴着屏幕边
            let size = max(72 * u, 64), edge = size / 2 + 12
            PressButton(name: "涂\(pen.element.name)", action: action) {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(LinearGradient(colors: [Color.hex("#a98bff"), Style.violet], startPoint: .top, endPoint: .bottom))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().stroke(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom), lineWidth: 5 * u))
                    .shadow(color: Color.hex("#ffd36b").opacity(0.9), radius: 14 * u)
                    .contentShape(Circle())
            }
            .demoFrame("pen")
            .scaleEffect(shown ? 1 : 0.3)
            .opacity(shown ? 1 : 0)
            .position(x: min(max(pen.point.x, edge), max(edge, geo.size.width - edge)),
                      y: min(max(pen.point.y, edge), max(edge, geo.size.height - edge)))
        }
        .onAppear {
            if UIAccessibility.isReduceMotionEnabled {
                shown = true
            } else {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.5)) { shown = true }
            }
        }
    }
}

/// 许愿的小动物头上的泡泡：画着它想要的东西，点它就去画。孩子不识字，所以没有字。
struct WishBubble: View {
    @Environment(\.unit) private var u
    let world: World3D
    let wish: Wish
    let picture: UIImage?
    let action: () -> Void
    @State private var start = Date()
    @State private var isShown = false

    var body: some View {
        let w = max(190 * u, 160), h = w * 0.78
        TimelineView(.animation) { context in
            if let circle = world.circle(around: wish.who) {
                let t = context.date.timeIntervalSince(start)
                let bob = UIAccessibility.isReduceMotionEnabled ? 0 : sin(t * 2.4) * 5 * u
                // 在头顶上，出了画面就停在边上
                let x = min(max(circle.center.x, w / 2 + 16), max(w / 2 + 16, world.viewSize.width - w / 2 - 16))
                let y = min(max(circle.center.y - circle.radius * 0.8 - h / 2 - 16 * u, h / 2 + 90 * u), max(h, world.viewSize.height - h))
                PressButton(name: wish.asking(knows: true).zh + "点这里开始画", action: action) { card(w, h) }
                    .demoFrame("wish")
                    // 从它头顶上冒出来
                    .scaleEffect(isShown ? 1 : 0.2, anchor: .bottom)
                    .position(x: x, y: y + bob)
            }
        }
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return isShown = true }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { isShown = true }
        }
    }

    private func card(_ w: CGFloat, _ h: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: h * 0.32, style: .continuous)
        return want
            .frame(width: w * 0.72, height: h * 0.76)
            .frame(width: w, height: h)
            .background(shape.fill(Color.white))
            .overlay(shape.stroke(Color.hex("#ffc04d"), lineWidth: 5 * u))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.system(size: h * 0.2, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: h * 0.38, height: h * 0.38)
                    .background(Circle().fill(Style.violet))
                    .offset(x: h * 0.1, y: h * 0.1)
            }
            .shadow(color: .black.opacity(0.18), radius: 12 * u, y: 5 * u)
    }

    @ViewBuilder private var want: some View {
        if let picture {
            Image(uiImage: picture).resizable().scaledToFit()
        } else if let tint = wish.tint {
            Image(systemName: "drop.fill").resizable().scaledToFit()
                .foregroundStyle(Color.hex(tint.hex))
        } else {
            Image(systemName: "gift.fill").resizable().scaledToFit()
                .foregroundStyle(LinearGradient(colors: [Color.hex("#ff8fa3"), Color.hex("#ff6fae")], startPoint: .top, endPoint: .bottom))
        }
    }
}
