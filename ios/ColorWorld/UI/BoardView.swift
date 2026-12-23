import SwiftUI

/// 涂色画板：从世界里拉近出来，背后能看到模糊的世界。
/// 布局沿用小画家：颜色在右，工具在下，纸在中间；回世界在左上，画好了在右上。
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

    private var engine: PaperEngine { board.engine }

    var body: some View {
        GeometryReader { geo in
            let paperW = min(geo.size.width - 260 * u, (geo.size.height - 190 * u) * 4 / 3)
            ZStack {
                Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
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
                        palette
                    }
                    tools
                }
                .padding(Style.margin * u)
            }
        }
        .onAppear {
            blank = engine.isBlank
            apply()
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
            RoundButton(name: "回到世界", symbol: "chevron.backward", action: model.closeBoard)
            Spacer()
            RoundButton(name: "撤销", symbol: "arrow.uturn.backward") {
                engine.undo()
                blank = engine.isBlank
            }
            if !blank {
                PressButton(name: "画好了", action: model.finishBoard) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 30 * u, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Style.primary * u, height: Style.primary * u)
                        .background(Circle().fill(Style.accent))
                        .shadow(color: Style.accent.opacity(0.5), radius: 12 * u)
                }
                .demoFrame("done")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: blank)
    }

    private var palette: some View {
        let colors = ColorBox.all[box].colors
        return VStack(spacing: 10 * u) {
            if let model = model.world?.entities[board.element.id] {
                PaintPreview(model: model, engine: engine)
                    .frame(width: 150 * u, height: 150 * u)
                    .background(Circle().fill(Color.white.opacity(0.35)))
                    .clipShape(Circle())
            }
            LazyVGrid(columns: [GridItem(.fixed(64 * u), spacing: 10 * u), GridItem(.fixed(64 * u))], spacing: 10 * u) {
                ForEach(colors) { c in
                    PressButton(name: c.name, isSelected: c.hex == color, action: {
                        color = c.hex
                        if tool == .eraser { tool = .fill }
                        apply()
                        if let en = c.en { model.voice.say(en) } else { model.voice.sayChinese(c.spokenName) }
                    }) {
                        Circle().fill(Color.hex(c.hex))
                            .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 1))
                            .frame(width: 50 * u, height: 50 * u)
                            .padding(5 * u)
                            .overlay(Circle().stroke(c.hex == color ? Style.ink : .clear, lineWidth: 3.5 * u))
                            .frame(width: 64 * u, height: 64 * u)
                    }
                    .demoFrame("color:\(c.hex)")
                }
            }
            RoundButton(name: "换一盒颜色", symbol: "paintpalette") { box = (box + 1) % ColorBox.all.count }
        }
        .padding(12 * u)
        .glass(RoundedRectangle(cornerRadius: 32 * u, style: .continuous))
    }

    private var tools: some View {
        HStack(spacing: 10 * u) {
            ForEach(Tool.allCases) { t in
                PressButton(name: t.name, isSelected: t == tool, action: {
                    if t == .magic, tool == .magic { showMagic.toggle() } else { showMagic = t == .magic }
                    tool = t
                    apply()
                }) {
                    Image(systemName: symbol(t))
                        .font(.system(size: 30 * u, weight: .semibold))
                        .foregroundStyle(t == .eraser ? Style.ink : Color.hex(color))
                        .frame(width: 84 * u, height: 72 * u)
                        .background(RoundedRectangle(cornerRadius: 22 * u, style: .continuous)
                            .fill(t == tool ? Color.white : Color.clear))
                }
                .demoFrame("tool:\(t.rawValue)")
            }
            Divider().frame(height: 48 * u)
            ForEach([12, 26, 46] as [CGFloat], id: \.self) { s in
                PressButton(name: s == 12 ? "细" : s == 26 ? "中" : "粗", isSelected: s == size, action: {
                    size = s
                    apply()
                }) {
                    Circle().fill(Style.ink).frame(width: s * 0.7 * u, height: s * 0.7 * u)
                        .frame(width: 62 * u, height: 72 * u)
                        .background(RoundedRectangle(cornerRadius: 22 * u, style: .continuous)
                            .fill(s == size ? Color.white : Color.clear))
                }
            }
        }
        .padding(8 * u)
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
        case .magic: return "wand.and.stars"
        case .eraser: return "eraser.fill"
        }
    }
}
