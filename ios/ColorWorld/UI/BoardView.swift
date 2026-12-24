import SwiftUI

/// 涂色画板：从世界里拉近出来，背后能看到模糊的世界。
/// 按 D03 设计图：纸在中间，右边是玻璃面板（实时 3D 预览、颜色、粗细），右下是一条玻璃工具栏
/// （画笔、油漆桶、蜡笔、橡皮、魔法星星、撤销，选中的那个浮起来发光），左下是引导角色的气泡；回世界在左上，画好了是右上角的绿色大勾，一直都在。
struct BoardView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    let board: AppModel.Board
    @State private var tool: Tool = .fill
    @State private var color = PaintColor.all[0].hex
    @State private var size: CGFloat = 26
    @State private var box = 0
    @State private var magic = MagicKind.rainbow
    @State private var showMagic = false
    @State private var blank = true
    @State private var covered = false

    private var engine: PaperEngine { board.engine }
    static let backdrop = LinearGradient(colors: [Color.hex("#dfe5f2"), Color.hex("#ece9f5")], startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { geo in
            let paperW = min(geo.size.width - (2 * Style.margin + 260) * u, (geo.size.height - 264 * u) * 4 / 3)
            ZStack {
                // 刚打开时看得到后面模糊的世界，随后变成一层柔和的底色：不用一直算模糊，画起来才跟手。
                // 世界的镜头转去拍预览以后，这层撤掉，底色由 RootView 垫在预览后面
                if !model.boardSettled {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                    Self.backdrop.ignoresSafeArea().opacity(covered ? 1 : 0)
                }
                VStack(spacing: 16 * u) {
                    top
                    HStack(alignment: .center, spacing: 20 * u) {
                        PaperHost(engine: engine) { _, changed in
                            if changed { model.sound.tone(660, 0.08, volume: 0.08) }
                            blank = engine.isBlank
                        }
                        .frame(width: paperW, height: paperW * 3 / 4)
                        .demoFrame("paper")
                        .background(RoundedRectangle(cornerRadius: 28 * u, style: .continuous).fill(Color.white.opacity(0.92)))
                        .shadow(color: .black.opacity(0.12), radius: 20 * u, y: 8 * u)
                        VStack(spacing: 10 * u) {
                            // 小 3D 预览从这个圆里透出来，所以不放在玻璃面板里
                            Circle().stroke(Color.white, lineWidth: 4 * u)
                                .frame(width: 124 * u, height: 124 * u)
                                .anchorPreference(key: PreviewSlot.self, value: .bounds) { $0 }
                            palette
                        }
                    }
                    HStack(alignment: .center, spacing: 14 * u) {
                        GuideAvatar(size: 80)
                        SpeechBubble(text: "Give it your favorite colors!", keywords: ["colors"])
                        Spacer(minLength: 12 * u)
                        tools
                    }
                }
                .padding(Style.margin * u)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onAppear {
            blank = engine.isBlank
            apply()
        }
        .task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            withAnimation(.easeInOut(duration: 0.5)) { covered = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paintChanged)) { note in
            guard (note.object as AnyObject?) === engine else { return }
            blank = engine.isBlank
        }
        // 演示录像里手指点了颜色或工具：和真的点按钮一样
        .onReceive(NotificationCenter.default.publisher(for: .demoPick)) { note in
            if let hex = note.userInfo?["color"] as? String, let c = PaintColor.find(hex) {
                color = c.hex
                if tool == .eraser { tool = .fill }
                if let en = c.en { model.voice.say(en) } else { model.voice.sayChinese(c.spokenName) }
            }
            if let raw = note.userInfo?["tool"] as? String, let t = Tool(rawValue: raw) { tool = t }
            apply()
        }
    }

    private func apply() {
        engine.tool = tool
        engine.color = color
        engine.size = size
        engine.magic = magic
    }

    private var top: some View {
        HStack {
            RoundButton(name: "回到世界", symbol: "chevron.backward", tint: Style.violet, action: model.closeBoard)
            Spacer()
            FinishButton(ready: !blank, action: model.finishBoard)
                .demoFrame("done")
        }
    }

    private var palette: some View {
        let colors = ColorBox.all[box].colors
        return VStack(spacing: 10 * u) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(60 * u), spacing: 6 * u), count: 3), spacing: 6 * u) {
                ForEach(colors) { c in
                    PressButton(name: c.name, isSelected: c.hex == color, action: {
                        color = c.hex
                        if tool == .eraser { tool = .fill }
                        apply()
                        if let en = c.en { model.voice.say(en) } else { model.voice.sayChinese(c.spokenName) }
                    }) {
                        Circle().fill(Color.hex(c.hex))
                            .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 1))
                            .frame(width: 46 * u, height: 46 * u)
                            .padding(5 * u)
                            .overlay(Circle().stroke(c.hex == color ? Style.violet : .clear, lineWidth: 3.5 * u))
                            .frame(width: 60 * u, height: 60 * u)
                    }
                    .demoFrame("color:\(c.hex)")
                }
            }
            HStack(spacing: 4 * u) {
                ForEach([12, 26, 46] as [CGFloat], id: \.self) { s in
                    PressButton(name: s == 12 ? "细" : s == 26 ? "中" : "粗", isSelected: s == size, action: {
                        size = s
                        apply()
                    }) {
                        Circle().fill(Style.ink).frame(width: s * 0.6 * u, height: s * 0.6 * u)
                            .frame(width: 42 * u, height: 42 * u)
                            .background(Circle().fill(s == size ? Color.white : Color.clear))
                    }
                }
                PressButton(name: "换一盒颜色", action: { box = (box + 1) % ColorBox.all.count }) {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 18 * u, weight: .bold))
                        .foregroundStyle(Style.violet)
                        .frame(width: 42 * u, height: 42 * u)
                        .background(Circle().fill(Color.white.opacity(0.6)))
                }
            }
        }
        .frame(width: (3 * 60 + 2 * 6) * u)
        .padding(12 * u)
        .glass(RoundedRectangle(cornerRadius: 32 * u, style: .continuous))
    }

    private static let toolOrder: [Tool] = [.pen, .fill, .crayon, .eraser, .magic]

    private var tools: some View {
        HStack(spacing: 6 * u) {
            ForEach(Self.toolOrder) { t in
                PressButton(name: t.name, isSelected: t == tool, action: {
                    if t == .magic, tool == .magic { showMagic.toggle() } else { showMagic = t == .magic }
                    tool = t
                    apply()
                }) {
                    Image(systemName: symbol(t))
                        .font(.system(size: 28 * u, weight: .semibold))
                        .foregroundStyle(toolColor(t))
                        .frame(width: 66 * u, height: 66 * u)
                        .background(Circle().fill(t == tool ? Color.white : Color.clear)
                            .shadow(color: t == tool ? Color.hex("#ffd36b").opacity(0.9) : .clear, radius: 10 * u))
                        .overlay(Circle().stroke(t == tool ? Color.hex("#ffd36b") : .clear, lineWidth: 3 * u))
                        .scaleEffect(t == tool ? 1.12 : 1)
                        .offset(y: t == tool ? -8 * u : 0)
                        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: tool)
                }
                .demoFrame("tool:\(t.rawValue)")
            }
            Divider().frame(height: 44 * u)
            PressButton(name: "撤销", action: {
                engine.undo()
                blank = engine.isBlank
            }) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 24 * u, weight: .bold))
                    .foregroundStyle(Style.violet)
                    .frame(width: 58 * u, height: 58 * u)
                    .background(Circle().fill(Color.white.opacity(0.6)))
            }
        }
        .padding(.horizontal, 12 * u)
        .padding(.vertical, 8 * u)
        .glass(Capsule())
        .overlay(alignment: .top) {
            if showMagic {
                HStack(spacing: 6 * u) {
                    ForEach(MagicKind.allCases) { kind in
                        PressButton(name: kind.name, isSelected: kind == magic, action: {
                            magic = kind
                            showMagic = false
                            apply()
                        }) {
                            MagicIcon(kind: kind, color: color, size: 60 * u)
                                .padding(4 * u)
                                .background(RoundedRectangle(cornerRadius: 18 * u).fill(kind == magic ? Color.white : .clear))
                        }
                    }
                }
                .padding(8 * u)
                .glass(Capsule())
                .offset(y: -96 * u)
                .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: showMagic)
    }

    private func symbol(_ t: Tool) -> String {
        switch t {
        case .fill: return "drop.fill"
        case .pen: return "paintbrush.pointed.fill"
        case .crayon: return "pencil.tip"
        case .magic: return "star.fill"
        case .eraser: return "eraser.fill"
        }
    }

    /// 画笔类工具用当前颜色，橡皮是粉色，魔法星星是金色（设计图里的样子）。
    private func toolColor(_ t: Tool) -> Color {
        switch t {
        case .eraser: return Color.hex("#ff8fb1")
        case .magic: return Color.hex("#ffc83d")
        default: return color == Paper.white ? Style.violet : Color.hex(color)
        }
    }
}

/// 画好了：绿色的大圆、白色的勾，一直在右上角。还没涂时淡淡的点不动；涂上第一笔就弹起来，然后轻轻一鼓一鼓地叫她。
struct FinishButton: View {
    @Environment(\.unit) private var u
    let ready: Bool
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        // 小屏幕上也不小于 88 点
        let size = max(96 * u, 88)
        PressButton(name: "画好了", action: { if ready { action() } }) {
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.5, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(LinearGradient(colors: [Color.hex("#5ee07a"), Color.hex("#1fae4b")], startPoint: .top, endPoint: .bottom)))
                .overlay(Circle().stroke(Color.white, lineWidth: size * 0.05))
                .shadow(color: Color.hex("#1fae4b").opacity(ready ? 0.6 : 0), radius: (pulse ? 24 : 12) * u)
                .scaleEffect(pulse ? 1.07 : 1)
                .animation(pulse ? Animation.easeInOut(duration: 0.75).repeatForever(autoreverses: true) : Animation.default, value: pulse)
        }
        .saturation(ready ? 1 : 0.15)
        .opacity(ready ? 1 : 0.45)
        .scaleEffect(ready ? 1 : 0.86)
        .animation(.spring(response: 0.4, dampingFraction: 0.45), value: ready)
        .onChange(of: ready, initial: true) { _, now in
            pulse = now && !UIAccessibility.isReduceMotionEnabled
        }
    }
}
