import SwiftUI

/// 设计规范（SPEC 第 8 节）：基准画布 1194×834，间距 8 的倍数；
/// 儿童主按钮 72，次要 56；悬浮在世界上的圆形玻璃按钮。
enum Style {
    static let primary: CGFloat = 72
    static let secondary: CGFloat = 56
    static let margin: CGFloat = 24
    static let ink = Color.hex("#1c1c1e")
    static let accent = Color.hex("#ff9f0a")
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
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @GestureState private var isDown = false
    @State private var progress: CGFloat = 0
    @State private var timer: Task<Void, Never>?

    var body: some View {
        label()
            .overlay(
                Circle().trim(from: 0, to: progress)
                    .stroke(Style.accent, style: StrokeStyle(lineWidth: 4.5 * u, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .padding(-5 * u))
            .contentShape(Circle())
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
