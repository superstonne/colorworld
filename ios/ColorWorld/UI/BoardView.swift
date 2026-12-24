import SwiftUI

/// 涂色画板，摆法照着小画家：上面回去、撤销、画好了，右边两列大颜色，下面工具和粗细，中间一张大白纸。
/// 左下角的圆里是实时的 3D 预览。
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
    static let backdrop = Color.hex("#eef0f6")

    var body: some View {
        GeometryReader { geo in
            // 右边颜色 184 宽；上面 88、下面 116 留给按钮
            let paperW = min(geo.size.width - (2 * 20 + 184 + 20) * u, (geo.size.height - (2 * 14 + 88 + 116 + 2 * 12) * u) * 4 / 3)
            ZStack {
                // 刚打开时看得到后面模糊的世界，随后变成一层柔和的底色：不用一直算模糊，画起来才跟手。
                // 世界的镜头转去拍预览以后，这层撤掉，底色由 RootView 垫在预览后面
                if !model.boardSettled {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                    Self.backdrop.ignoresSafeArea().opacity(covered ? 1 : 0)
                }
                VStack(spacing: 12 * u) {
                    top.frame(height: 88 * u)
                    HStack(alignment: .top, spacing: 20 * u) {
                        VStack(spacing: 12 * u) {
                            PaperHost(engine: engine) { _, changed in
                                if changed { model.sound.tone(660, 0.08, volume: 0.08) }
                                blank = engine.isBlank
                            }
                            .frame(width: paperW, height: paperW * 3 / 4)
                            .demoFrame("paper")
                            .background(RoundedRectangle(cornerRadius: 28 * u, style: .continuous).fill(Color.white))
                            .shadow(color: .black.opacity(0.1), radius: 20 * u, y: 8 * u)
                            HStack(spacing: 16 * u) {
                                // 小 3D 预览从这个圆里透出来，所以里面不能有底色
                                Circle().stroke(Color.white, lineWidth: 4 * u)
                                    .frame(width: 116 * u, height: 116 * u)
                                    .anchorPreference(key: PreviewSlot.self, value: .bounds) { $0 }
                                Spacer(minLength: 0)
                                tools
                            }
                            .frame(width: paperW, height: 116 * u)
                        }
                        .frame(maxWidth: .infinity)
                        palette
                    }
                }
                .padding(.horizontal, 20 * u)
                .padding(.vertical, 14 * u)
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
            if let hex = note.userInfo?["color"] as? String, let c = PaintColor.find(hex) { pick(c) }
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

    private func pick(_ c: PaintColor) {
        color = c.hex
        if tool == .eraser { tool = .fill }
        apply()
        if let en = c.en { model.voice.say(en) } else { model.voice.sayChinese(c.spokenName) }
    }

    private var top: some View {
        HStack(spacing: 14 * u) {
            RoundButton(name: "回到世界", symbol: "chevron.backward", size: 68, tint: Style.violet, action: model.closeBoard)
            Spacer()
            RoundButton(name: "撤销", symbol: "arrow.uturn.backward", size: 68, tint: Style.violet) {
                engine.undo()
                blank = engine.isBlank
            }
            .opacity(blank ? 0.4 : 1)
            FinishButton(ready: !blank, action: model.finishBoard)
                .demoFrame("done")
        }
    }

    /// 两列大颜色，最下面换一盒。点得到的范围比看到的圆大一圈。
    private var palette: some View {
        let colors = ColorBox.all[box].colors
        return VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(82 * u), spacing: 0), count: 2), spacing: 0) {
                ForEach(colors) { c in
                    let on = c.hex == color
                    PressButton(name: c.name, isSelected: on, action: { pick(c) }) {
                        Circle().fill(Color.hex(c.hex))
                            .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 1))
                            .frame(width: 60 * u, height: 60 * u)
                            .background(Circle().fill(Color.white).padding(-4 * u).opacity(on ? 1 : 0))
                            .background(Circle().fill(Style.violet).padding(-8 * u).opacity(on ? 1 : 0))
                            .scaleEffect(on ? 1.05 : 1)
                            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: on)
                            .frame(width: 82 * u, height: 82 * u)
                    }
                    .demoFrame("color:\(c.hex)")
                }
            }
            HStack(spacing: 0) {
                ForEach(Array(ColorBox.all.enumerated()), id: \.element.id) { index, item in boxButton(index, item) }
            }
        }
        .frame(width: 164 * u)
        .padding(10 * u)
        .background(RoundedRectangle(cornerRadius: 38 * u, style: .continuous).fill(Color.white))
        .shadow(color: .black.opacity(0.08), radius: 14 * u, y: 5 * u)
    }

    /// 用盒子里的四种颜色当图标，不识字也知道换的是什么。
    private func boxButton(_ index: Int, _ item: ColorBox) -> some View {
        let on = box == index
        return PressButton(name: item.name + "的颜色", isSelected: on, action: { box = index }) {
            VStack(spacing: 2 * u) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 2 * u) {
                        ForEach(0..<2, id: \.self) { column in
                            Circle().fill(Color.hex(item.colors[(row * 2 + column) * 2].hex)).frame(width: 14 * u, height: 14 * u)
                        }
                    }
                }
            }
            .frame(width: 48 * u, height: 48 * u)
            .background(RoundedRectangle(cornerRadius: 16 * u, style: .continuous).fill(on ? Color.hex("#e9e4ff") : .clear))
            .overlay(RoundedRectangle(cornerRadius: 16 * u, style: .continuous).stroke(on ? Style.violet : .clear, lineWidth: 2.5 * u))
            .frame(width: 54 * u, height: 58 * u)
        }
    }

    private static let toolOrder: [Tool] = [.fill, .pen, .crayon, .magic, .eraser]
    private static let sizes: [(name: String, size: CGFloat, dot: CGFloat)] = [("细", 12, 10), ("中", 26, 19), ("粗", 46, 30)]

    private var tools: some View {
        HStack(spacing: 2 * u) {
            ForEach(Self.toolOrder) { t in
                PressButton(name: t.name, isSelected: t == tool, action: {
                    if t == .magic, tool == .magic { showMagic.toggle() } else { showMagic = t == .magic }
                    tool = t
                    apply()
                }) {
                    Image(systemName: symbol(t))
                        .font(.system(size: 34 * u, weight: .semibold))
                        .foregroundStyle(toolColor(t))
                        .frame(width: 80 * u, height: 84 * u)
                        .background(chip(t == tool))
                }
                .demoFrame("tool:\(t.rawValue)")
            }
            Rectangle().fill(Style.ink.opacity(0.15)).frame(width: 1, height: 40 * u).padding(.horizontal, 8 * u)
            ForEach(Self.sizes, id: \.size) { item in
                PressButton(name: item.name, isSelected: item.size == size, action: {
                    size = item.size
                    apply()
                }) {
                    Circle().fill(Style.ink).frame(width: item.dot * u, height: item.dot * u)
                        .frame(width: 58 * u, height: 84 * u)
                        .background(chip(item.size == size))
                }
            }
            // 填色桶和粗细没关系，用不上时淡一点
            .opacity(tool == .fill ? 0.35 : 1)
        }
        .padding(8 * u)
        .background(RoundedRectangle(cornerRadius: 38 * u, style: .continuous).fill(Color.white))
        .shadow(color: .black.opacity(0.08), radius: 14 * u, y: 5 * u)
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
                                .background(RoundedRectangle(cornerRadius: 18 * u).fill(kind == magic ? Color.hex("#e9e4ff") : .clear))
                        }
                    }
                }
                .padding(8 * u)
                .background(Capsule().fill(Color.white))
                .shadow(color: .black.opacity(0.12), radius: 14 * u, y: 5 * u)
                .offset(y: -96 * u)
                .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: showMagic)
    }

    private func chip(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 30 * u, style: .continuous).fill(on ? Color.hex("#e9e4ff") : Color.clear)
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

    /// 画笔类工具用当前颜色，橡皮是粉色，魔法星星是金色。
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
        // 小屏幕上也不小于 80 点
        let size = max(88 * u, 80)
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
