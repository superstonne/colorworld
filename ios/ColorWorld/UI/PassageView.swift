import SwiftUI

/// 穿过守护者之门：门打开时只收点击（点一下直接到宇宙），然后光从中间涌出来铺满画面，散开就是「我的宇宙」。
struct PassageVeil: View {
    let step: AppModel.Passage
    let skip: () -> Void

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: skip)
            if step == .through {
                PassageLight().transition(.opacity).allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel("门打开了，正在去新的世界")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, skip)
    }
}

/// 从中间涨满整个画面的光：中间是白的，边上带一点彩虹的颜色。
private struct PassageLight: View {
    @State private var full = false

    var body: some View {
        GeometryReader { geo in
            let side = hypot(geo.size.width, geo.size.height) * 1.7
            ZStack {
                Color.hex("#fffaf0").opacity(full ? 1 : 0)
                Circle()
                    .fill(RadialGradient(stops: [.init(color: .white, location: 0), .init(color: Color.hex("#fffaf0"), location: 0.55),
                                                 .init(color: Color.hex("#ffeeb0"), location: 0.72), .init(color: Color.hex("#ffd3e6").opacity(0.8), location: 0.84),
                                                 .init(color: Color.hex("#cfe6ff").opacity(0.5), location: 0.93), .init(color: .white.opacity(0), location: 1)],
                                         center: .center, startRadius: 0, endRadius: side / 2))
                    .frame(width: side, height: side)
                    .scaleEffect(full ? 1 : 0.08)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else {
                full = true
                return
            }
            withAnimation(.easeIn(duration: AppModel.lightSeconds)) { full = true }
        }
    }
}

/// 能进的小岛一直轻轻浮动。刚解锁的那座，锁一开就跟着浮起来。
struct Floating: ViewModifier {
    @Environment(\.unit) private var u
    let isOn: Bool
    let seconds: Double
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .offset(y: up ? -12 * u : 0)
            .scaleEffect(up ? 1.035 : 1)
            .animation(.easeInOut(duration: seconds).repeatForever(autoreverses: true), value: up)
            .onAppear { start() }
            .onChange(of: isOn) { start() }
    }

    private func start() { if isOn, !UIAccessibility.isReduceMotionEnabled { up = true } }
}
