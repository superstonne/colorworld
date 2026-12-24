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
}

/// 引导角色：设计图左下角戴花环的小女孩，圆形，白色描边。
struct GuideAvatar: View {
    @Environment(\.unit) private var u
    var size: CGFloat = 96

    var body: some View {
        Group {
            if let image = Art.image("guide") {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Circle().fill(Color.hex("#ffd6e0"))
            }
        }
        .frame(width: size * u, height: size * u)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white, lineWidth: 4 * u))
        .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
        .accessibilityHidden(true)
    }
}

/// 引导角色的气泡：喇叭 + 做什么（图标）+ 说的是谁（小图）。孩子还不识字，气泡里不放字；text 只给读屏用。
struct SpeechBubble: View {
    /// 「找一个东西，给它涂颜色」
    static let findAndColor = ["hand.tap.fill", "paintbrush.pointed.fill"]

    @Environment(\.unit) private var u
    let text: String
    var symbols: [String] = []
    var picture: UIImage?

    var body: some View {
        HStack(spacing: 16 * u) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 22 * u, weight: .bold))
                .foregroundStyle(Style.accent)
            ForEach(symbols, id: \.self) { name in
                Image(systemName: name)
                    .font(.system(size: 34 * u, weight: .bold))
                    .foregroundStyle(Style.violet)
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
        .glass(Capsule())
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

    var body: some View {
        label()
            .contentShape(Rectangle())
            .scaleEffect(isDown ? 0.92 : 1)
            .animation(.easeOut(duration: 0.14), value: isDown)
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, state, _ in state = true })
            .onChange(of: isDown) { _, down in
                if down { action() }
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
    let action: () -> Void

    var body: some View {
        PressButton(name: name, action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4 * u, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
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
