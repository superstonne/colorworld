import SwiftUI

/// 设计规范（SPEC 第 8 节）：基准画布 1194×834，间距 8 的倍数；
/// 儿童主按钮 72，次要 56；悬浮在世界上的圆形玻璃按钮。
enum Style {
    static let primary: CGFloat = 72
    static let secondary: CGFloat = 56
    static let margin: CGFloat = 24
    static let ink = Color.hex("#1c1c1e")
    static let accent = Color.hex("#ff9f0a")
    /// 设计图里选中状态、高亮单词用的紫色。
    static let violet = Color.hex("#7b5cf0")
}

/// 界面素材（Resources/ui，按 D01 设计图出的图）。打包时可能被拍平到包的根目录，两处都找。
@MainActor
enum Art {
    private static var cache: [String: UIImage] = [:]

    /// name 不带扩展名；先找 png，再找 jpg。
    static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        var found: UIImage?
        for type in ["png", "jpg"] {
            if let path = Bundle.main.path(forResource: name, ofType: type)
                ?? Bundle.main.path(forResource: name, ofType: type, inDirectory: "ui") {
                found = UIImage(contentsOfFile: path)
                break
            }
        }
        cache[name] = found
        return found
    }

    /// 大图：画面正中间那座岛、飞过去时的那座岛用。一张解开有 4 MB，只留最近的一张。没有大图就用平常的。
    static func big(_ name: String) -> UIImage? {
        if let kept = large, kept.name == name { return kept.image }
        let file = name + "-big"
        guard let path = Bundle.main.path(forResource: file, ofType: "png") ?? Bundle.main.path(forResource: file, ofType: "png", inDirectory: "ui"),
              let found = UIImage(contentsOfFile: path) else { return image(name) }
        large = (name, found)
        return found
    }
    private static var large: (name: String, image: UIImage)?

    /// 离开宇宙以后，背景（16 MB）和大岛都放掉，不和 3D 世界抢内存；再要时重新读。
    static func leaveUniverse() {
        large = nil
        cache["universe-bg"] = nil
    }
}

/// 说话人的气泡：小尖指着头像，喇叭 + 做什么（图标）+ 说的是谁（小图）。孩子还不识字，气泡里不放字；text 只给读屏用。
struct SpeechBubble: View {
    /// 「找一个东西，给它涂颜色」
    static let findAndColor = ["hand.tap.fill", "paintbrush.pointed.fill"]

    @Environment(\.unit) private var u
    let text: String
    var symbols: [String] = []
    var picture: UIImage?
    /// 正在出声：小喇叭才一格一格亮。
    var isTalking = false
    /// 头像在左边时伸一个小尖指着它。
    var hasTail = true

    var body: some View {
        HStack(spacing: 16 * u) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 22 * u, weight: .bold))
                .foregroundStyle(Style.accent)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: isTalking && !UIAccessibility.isReduceMotionEnabled)
            // 一个接一个跳出来，照着顺序看
            ForEach(Array(symbols.enumerated()), id: \.element) { i, name in
                Image(systemName: name)
                    .font(.system(size: 34 * u, weight: .bold))
                    .foregroundStyle(Style.violet)
                    .popIn(order: 2 + i * 4)
            }
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .frame(width: 88 * u, height: 66 * u)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14 * u, style: .continuous))
            }
        }
        .padding(.horizontal, 24 * u)
        .padding(.vertical, 14 * u)
        .padding(.leading, hasTail ? 14 * u : 0)
        .glass(hasTail ? AnyShape(TalkBubble(tail: 14 * u)) : AnyShape(Capsule()))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

extension Color {
    static func hex(_ value: String) -> Color { Color(uiColor: UIColor(hex: value)) }
}

private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// 1194×834 的屏幕上是 1，其余屏幕等比缩放。
    var unit: CGFloat {
        get { self[UnitKey.self] }
        set { self[UnitKey.self] = newValue }
    }
}

/// 玻璃材质：iPadOS 26 上用原生 Liquid Glass，旧系统用毛玻璃加细白边兜底。
struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(Color.white.opacity(0.38), in: shape)      // 旧系统的磨砂在深蓝背景上太暗，紫色图标看不清
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }
}

extension View {
    func glass<S: Shape>(_ shape: S) -> some View { modifier(GlassSurface(shape: shape)) }
}

/// 手指一按下就响应的按钮。孩子点按时手指常会滑动，等抬起再判断会漏掉。（来自小画家）
struct PressButton<Label: View>: View {
    let name: String
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @GestureState private var isDown = false
    /// 看上去按着没有。点得再快也压下去一小会儿，不然看不出按到了。
    @State private var isPressed = false
    @State private var rising: Task<Void, Never>?

    var body: some View {
        label()
            .contentShape(Rectangle())
            .scaleEffect(isPressed ? 0.88 : 1)
            // 压下去要快，松开时弹回来
            .animation(isPressed ? Animation.easeOut(duration: 0.07) : Animation.spring(response: 0.34, dampingFraction: 0.45), value: isPressed)
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, state, _ in state = true })
            .onChange(of: isDown) { _, down in
                rising?.cancel()
                if down {
                    isPressed = true
                    action()
                } else {
                    rising = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 90_000_000)
                        guard !Task.isCancelled else { return }
                        isPressed = false
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
    }
}

/// 悬浮在世界上的圆形玻璃按钮，里面一个系统图标。
struct RoundButton: View {
    @Environment(\.unit) private var u
    let name: String
    let symbol: String
    var size: CGFloat = Style.secondary
    var tint: Color = Style.ink
    /// 图标往回转了几圈，撤销用。
    var turns: Double = 0
    let action: () -> Void

    var body: some View {
        PressButton(name: name, action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4 * u, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .rotationEffect(.degrees(-360 * turns))
                .frame(width: size * u, height: size * u)
                .glass(Circle())
        }
    }
}

/// 按住 2 秒才触发，外圈显示进度。给家长入口用。（来自小画家）
struct HoldButton<Label: View>: View {
    @Environment(\.unit) private var u
    let name: String
    /// 进度沿着这个形状走一圈（圆形按钮用圆，胶囊按钮用胶囊）。
    var outline = AnyShape(Circle())
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @GestureState private var isDown = false
    @State private var progress: CGFloat = 0
    @State private var timer: Task<Void, Never>?

    var body: some View {
        label()
            .overlay(
                outline.trim(from: 0, to: progress)
                    .stroke(Style.accent, style: StrokeStyle(lineWidth: 4.5 * u, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .padding(-5 * u))
            .contentShape(outline)
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, state, _ in state = true })
            .onChange(of: isDown) { _, down in
                timer?.cancel()
                guard down else {
                    withAnimation(.easeOut(duration: 0.15)) { progress = 0 }
                    return
                }
                withAnimation(.linear(duration: 2)) { progress = 1 }
                timer = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    action()
                }
            }
            // 演示录像里手指长按这个按钮
            .onReceive(NotificationCenter.default.publisher(for: .demoHold)) { note in
                guard note.object as? String == name else { return }
                withAnimation(.linear(duration: 2)) { progress = 1 }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    action()
                    withAnimation(.easeOut(duration: 0.15)) { progress = 0 }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
