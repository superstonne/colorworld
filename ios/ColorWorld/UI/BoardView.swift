import SwiftUI

/// 涂色画板，摆法照着小画家：上面回去、撤销、画好了，右边两列大颜色，下面工具和粗细，中间一张大白纸。
/// 撤销左边的圆里是实时的 3D 预览。
struct BoardView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    let board: AppModel.Board
    @State private var tool: Tool = .fill
    @State private var color = PaintColor.all[0].hex
    @State private var size: CGFloat = 26
    @State private var box = 0
    @State private var magic = MagicKind.rainbow
    @State private var showMagic = false
    @State private var blank = true
    @State private var covered = false
    /// 撤销了几次，按钮上的箭头跟着往回转。
    @State private var undos = 0.0

    private var engine: PaperEngine { board.engine }
    static let backdrop = Color.hex("#eef0f6")

    /// 纸有多宽。左右留 244：两边各 20，颜色 184，间隔 20；上下留 256：两边各 14，顶栏 88，工具 116，两条间隔各 12。
    /// 手机：纸占满高度，左边工具 196、右边颜色 184，两条间隔各 12，再让开灵动岛。
    private func paperWidth(_ area: CGSize) -> CGFloat {
        if screen.isPhone {
            return min(area.width - 2 * phoneEdge - 404 * u, (area.height - 28 * u) * 4 / 3)
        }
        let wide: CGFloat = area.width - 244 * u
        let tall: CGFloat = area.height - 256 * u
        let fit: CGFloat = tall * 4 / 3
        return min(wide, fit)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 刚打开时看得到后面模糊的世界，随后变成一层柔和的底色：不用一直算模糊，画起来才跟手。
                // 世界的镜头转去拍预览以后，这层撤掉，底色由 RootView 垫在预览后面
                if !model.boardSettled || board.island != nil {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea().transition(.opacity)
                    Self.backdrop.ignoresSafeArea().opacity(covered ? 1 : 0).transition(.opacity)
                }
                Group {
                    if screen.isPhone { phoneLayout(paperWidth(geo.size)) } else { layout(paperWidth(geo.size)) }
                }
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onAppear {
            blank = engine.isBlank
            if engine.sheet.brushOnly { tool = .pen }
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
        .onReceive(NotificationCenter.default.publisher(for: .demoPick)) { note in demoPick(note) }
    }

    private func demoPick(_ note: Notification) {
        if let hex = note.userInfo?["color"] as? String, let c = PaintColor.find(hex) { pick(c) }
        if let raw = note.userInfo?["tool"] as? String, let t = Tool(rawValue: raw) { tool = t }
        apply()
    }

    private func layout(_ paperW: CGFloat) -> some View {
        VStack(spacing: 12 * u) {
            top.frame(height: 88 * u)
            HStack(alignment: .top, spacing: 20 * u) {
                VStack(spacing: 12 * u) {
                    paper(paperW)
                    tools.frame(width: paperW, height: 116 * u)
                }
                .frame(maxWidth: .infinity)
                palette
            }
        }
        .padding(.horizontal, 20 * u)
        .padding(.vertical, 14 * u)
    }

    // MARK: 手机

    private var phoneEdge: CGFloat { screen.side + Style.margin * screen.unit }

    /// 手机屏幕又宽又矮：纸在中间占满高度，工具都收到左边，颜色在右边。
    private func phoneLayout(_ paperW: CGFloat) -> some View {
        HStack(spacing: 12 * u) {
            VStack(spacing: 14 * u) {
                HStack(spacing: 16 * u) {
                    backButton(80)
                    undoButton(80)
                }
                phoneTools
                HStack(spacing: 8 * u) {
                    if hasPreview { ring }
                    FinishButton(ready: !blank, least: 0, action: model.finishBoard).demoFrame("done")
                }
            }
            .frame(width: 196 * u)
            // 魔法笔的小窗要盖在纸上面
            .zIndex(1)
            paper(paperW).frame(maxWidth: .infinity)
            palette
        }
        .padding(.horizontal, phoneEdge)
        .padding(.vertical, 14 * u)
    }

    private var phoneTools: some View {
        VStack(spacing: 2 * u) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(84 * u), spacing: 4 * u), count: 2), spacing: 2 * u) {
                ForEach(toolList) { t in toolButton(t) }
            }
            sizes
        }
        .padding(.vertical, 8 * u)
        .frame(width: 196 * u)
        .background(card)
        .overlay(alignment: .leading) {
            if showMagic { magicPicker.fixedSize().offset(x: 204 * u).transition(.pop) }
        }
        .animation(Ease.settle, value: showMagic)
    }

    private func paper(_ width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28 * u, style: .continuous), page = ObjectIdentifier(engine)
        // 小人换发型、衣服时换一张纸：旧的淡掉，新的淡进来
        return ZStack {
            PaperHost(engine: engine) { _, changed in
                if changed { model.sound.tone(660, 0.08, volume: 0.08) }
                blank = engine.isBlank
            }
            .id(page)
            .transition(.opacity)
        }
        .animation(Ease.fade, value: page)
        .onChange(of: page) {
            apply()
            blank = engine.isBlank
        }
        .frame(width: width, height: width * 3 / 4)
        .demoFrame("paper")
        // 画好了它从这张纸里跳出去，要知道纸在屏幕上的哪里
        .background(GeometryReader { spot in
            Color.clear.onChange(of: spot.frame(in: .global), initial: true) { _, rect in model.paperFrame = rect }
        })
        .background(shape.fill(Color.white))
        .shadow(color: .black.opacity(0.1), radius: 20 * u, y: 8 * u)
        .overlay { if board.isKid { KidPicker(kids: model.kids, engine: engine) } }
    }

    /// 小 3D 预览从这个圆里透出来，所以里面不能有底色。
    private var ring: some View {
        Circle().stroke(Color.white, lineWidth: 4 * u)
            .frame(width: 92 * u, height: 92 * u)
            .background(GeometryReader { spot in
                Color.clear.onChange(of: spot.frame(in: .global), initial: true) { _, rect in model.world?.previewSlot = rect }
            })
    }

    private func apply() {
        engine.tool = tool
        engine.color = color
        engine.size = size
        engine.magic = magic
    }

    private func pick(_ c: PaintColor) {
        let again = color == c.hex
        color = c.hex
        if tool == .eraser { tool = engine.sheet.brushOnly ? .pen : .fill }
        apply()
        model.say(color: c, again: again)
    }

    private var top: some View {
        HStack(spacing: 14 * u) {
            backButton(68)
            Spacer()
            if hasPreview { ring.padding(.trailing, 20 * u) }
            undoButton(68)
            FinishButton(ready: !blank, action: model.finishBoard)
                .demoFrame("done")
        }
    }

    /// 白纸上画之前不知道是什么形状，没有预览。
    private var hasPreview: Bool { !engine.sheet.brushOnly && board.island == nil }

    private func backButton(_ size: CGFloat) -> some View {
        RoundButton(name: "回到世界", symbol: "chevron.backward", size: size, tint: Style.violet, action: model.closeBoard)
    }

    private func undoButton(_ size: CGFloat) -> some View {
        RoundButton(name: "撤销", symbol: "arrow.uturn.backward", size: size, tint: Style.violet, turns: undos, action: undo)
            .opacity(blank ? 0.4 : 1)
            .animation(Ease.quick, value: blank)
    }

    private func undo() {
        if engine.undo() {
            model.sound.tone(560, 0.14, volume: 0.09, slide: 380)
            if !UIAccessibility.isReduceMotionEnabled { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { undos += 1 } }
        }
        blank = engine.isBlank
    }

    // MARK: 颜色

    /// 两列大颜色，最下面换一盒。点得到的范围比看到的圆大一圈。
    private var palette: some View {
        let columns = Array(repeating: GridItem(.fixed(82 * u), spacing: 0), count: 2)
        return VStack(spacing: 0) {
            // 换一盒：旧的缩回去，新的弹出来
            ZStack {
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(ColorBox.all[box].colors) { c in swatch(c) }
                }
                .id(box)
                .transition(.pop)
            }
            .animation(Ease.settle, value: box)
            HStack(spacing: 0) {
                ForEach(ColorBox.all.indices, id: \.self) { index in boxButton(index) }
            }
        }
        .frame(width: 164 * u)
        .padding(10 * u)
        .background(card)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 38 * u, style: .continuous).fill(Color.white)
            .shadow(color: .black.opacity(0.08), radius: 14 * u, y: 5 * u)
    }

    private func swatch(_ c: PaintColor) -> some View {
        let on = c.hex == color
        return PressButton(name: c.name, isSelected: on, action: { pick(c) }) {
            ZStack {
                Circle().fill(Style.violet).frame(width: 76 * u, height: 76 * u).opacity(on ? 1 : 0)
                Circle().fill(Color.white).frame(width: 68 * u, height: 68 * u).opacity(on ? 1 : 0)
                Circle().fill(Color.hex(c.hex)).frame(width: 60 * u, height: 60 * u)
                Circle().stroke(Color.black.opacity(0.12), lineWidth: 1).frame(width: 60 * u, height: 60 * u)
            }
            .scaleEffect(on ? 1.05 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: on)
            .frame(width: 82 * u, height: 82 * u)
        }
        .demoFrame("color:\(c.hex)")
    }

    /// 用盒子里的四种颜色当图标，不识字也知道换的是什么。
    private func boxButton(_ index: Int) -> some View {
        let on = box == index, item = ColorBox.all[index]
        let shape = RoundedRectangle(cornerRadius: 16 * u, style: .continuous)
        return PressButton(name: item.name + "的颜色", isSelected: on, action: { turn(to: index) }) {
            VStack(spacing: 2 * u) {
                HStack(spacing: 2 * u) {
                    dot(item, 0)
                    dot(item, 2)
                }
                HStack(spacing: 2 * u) {
                    dot(item, 4)
                    dot(item, 6)
                }
            }
            .frame(width: 48 * u, height: 48 * u)
            .background(shape.fill(on ? Self.chosen : Color.clear))
            .overlay(shape.stroke(on ? Style.violet : Color.clear, lineWidth: 2.5 * u))
            .frame(width: 54 * u, height: 58 * u)
            .animation(Ease.quick, value: on)
        }
    }

    private func turn(to index: Int) {
        guard box != index else { return }
        box = index
        model.sound.tone(700, 0.08, volume: 0.08)
    }

    private func dot(_ item: ColorBox, _ index: Int) -> some View {
        Circle().fill(Color.hex(item.colors[index].hex)).frame(width: 14 * u, height: 14 * u)
    }

    // MARK: 工具

    private static let chosen = Color.hex("#e9e4ff")
    private static let toolOrder: [Tool] = [.fill, .pen, .crayon, .magic, .eraser]

    /// 白纸没有格子可填，一桶下去整张都是色。
    private var toolList: [Tool] { Self.toolOrder.filter { $0 != .fill || !engine.sheet.brushOnly } }

    /// 填色桶和粗细没关系，用不上时淡一点。
    private var sizes: some View {
        HStack(spacing: 2 * u) {
            sizeButton("细", 12, dot: 10)
            sizeButton("中", 26, dot: 19)
            sizeButton("粗", 46, dot: 30)
        }
        .opacity(tool == .fill ? 0.35 : 1)
        .animation(Ease.quick, value: tool)
    }

    private var tools: some View {
        HStack(spacing: 2 * u) {
            ForEach(toolList) { t in toolButton(t) }
            Rectangle().fill(Style.ink.opacity(0.15)).frame(width: 1, height: 40 * u).padding(.horizontal, 8 * u)
            sizes
        }
        .padding(8 * u)
        .background(card)
        .overlay(alignment: .top) {
            if showMagic {
                magicPicker
                    .offset(y: -96 * u)
                    .transition(.pop)
            }
        }
        .animation(Ease.settle, value: showMagic)
    }

    private func choose(_ t: Tool) {
        if t == .magic, tool == .magic { showMagic.toggle() } else { showMagic = t == .magic }
        if tool != t { model.sound.tone(740, 0.07, volume: 0.08) }
        tool = t
        apply()
    }

    private func toolButton(_ t: Tool) -> some View {
        PressButton(name: t.name, isSelected: t == tool, action: { choose(t) }) {
            Image(systemName: symbol(t))
                .font(.system(size: 34 * u, weight: .semibold))
                .foregroundStyle(toolColor(t))
                .animation(.easeOut(duration: 0.2), value: color)
                // 拿在手上的那支抬起来一点
                .scaleEffect(t == tool ? 1.14 : 1)
                .offset(y: t == tool ? -4 * u : 0)
                .frame(width: 80 * u, height: 84 * u)
                .background(chip(t == tool))
                .animation(.spring(response: 0.3, dampingFraction: 0.5), value: tool)
        }
        .demoFrame("tool:\(t.rawValue)")
    }

    private func sizeButton(_ name: String, _ value: CGFloat, dot: CGFloat) -> some View {
        PressButton(name: name, isSelected: value == size, action: {
            if size != value { model.sound.tone(value > size ? 520 : 780, 0.07, volume: 0.08) }
            size = value
            apply()
        }) {
            Circle().fill(Style.ink).frame(width: dot * u, height: dot * u)
                .scaleEffect(value == size ? 1.15 : 1)
                .frame(width: 58 * u, height: 84 * u)
                .background(chip(value == size))
                .animation(.spring(response: 0.3, dampingFraction: 0.5), value: size)
        }
    }

    private var magicPicker: some View {
        HStack(spacing: 6 * u) {
            ForEach(MagicKind.allCases) { kind in magicButton(kind) }
        }
        .padding(8 * u)
        .background(Capsule().fill(Color.white))
        .shadow(color: .black.opacity(0.12), radius: 14 * u, y: 5 * u)
    }

    private func magicButton(_ kind: MagicKind) -> some View {
        PressButton(name: kind.name, isSelected: kind == magic, action: {
            magic = kind
            showMagic = false
            apply()
        }) {
            MagicIcon(kind: kind, color: color, size: 60 * u)
                .padding(4 * u)
                .background(chip(kind == magic))
        }
    }

    private func chip(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 30 * u, style: .continuous).fill(on ? Self.chosen : Color.clear)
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
    /// 小屏幕上也不小于这么多点。手机画板左边窄，由画板自己定大小。
    var least: CGFloat = 80
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        let size = max((least > 0 ? 88 : 96) * u, least)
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
