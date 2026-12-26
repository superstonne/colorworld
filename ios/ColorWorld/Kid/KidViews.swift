import SwiftUI

/// 挑发型、衣服、按动作用的小图（Resources/kid/*.png，由 tools/kid/build.py 画）。
@MainActor
enum KidArt {
    private static var cache: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        let found = KidContent.folder.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(name + ".png").path) }
        cache[name] = found
        return found
    }
}

/// 点了小人，头顶上弹出来的一排：跳、挥手、坐下、跳舞，再一个「对它说」（关了朗读就没有），最后是画笔（重新打扮）。没有字。
struct KidMenu: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var kids: Kids
    @ObservedObject var talk: TalkDirector
    let world: World3D

    var body: some View {
        ZStack {
            if kids.isMenuOpen, kids.isClear {
                TimelineView(.animation) { _ in
                    if let circle = world.circle(around: Kid.id) {
                        let half = width / 2 + 12 * u, side = max(84 * u, 70)
                        row
                            .position(x: min(max(circle.center.x, half), max(half, world.viewSize.width - half)),
                                      y: max(circle.center.y - circle.radius - side * 0.72, side + 60 * u))
                    }
                }
                .transition(.pop)
            }
        }
        .animation(Ease.pop, value: kids.isMenuOpen)
        .animation(Ease.pop, value: kids.isClear)
    }

    private var side: CGFloat { max(84 * u, 70) }
    private var count: Int { Kids.Trick.allCases.count + (model.voiceOn ? 2 : 1) }
    private var width: CGFloat { CGFloat(count) * side + CGFloat(count - 1) * 10 * u }

    private var row: some View {
        HStack(spacing: 10 * u) {
            ForEach(Array(Kids.Trick.allCases.enumerated()), id: \.element) { i, trick in
                button(trick.command, tint: "#ffc04d", action: { kids.perform(trick) }) {
                    if let image = KidArt.image("act-" + trick.rawValue) { Image(uiImage: image).resizable().interpolation(.high).scaledToFit().scaleEffect(1.18) }
                }
                .popIn(order: i)
            }
            if model.voiceOn {
                button("对它说英语", tint: "#ff8fa3", action: say) { symbol(talk.symbol, "#ff5f8f") }.popIn(order: 4)
            }
            button("给它打扮", tint: "#a98bff", action: model.paintKid) { symbol("paintbrush.pointed.fill", "#7b5cf0") }.popIn(order: 5)
        }
        .fixedSize()
    }

    private func say() {
        kids.closeMenu()
        _ = talk.talk(only: Kid.id, isHers: true)
    }

    private func symbol(_ name: String, _ color: String) -> some View {
        Image(systemName: name).font(.system(size: side * 0.42, weight: .bold)).foregroundStyle(Color.hex(color))
    }

    private func button<Label: View>(_ name: String, tint: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        let picture = label()
        return PressButton(name: name, action: action) {
            picture
                .frame(width: side, height: side)
                .background(Circle().fill(Color.white))
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.hex(tint), lineWidth: 4 * u))
                .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                .contentShape(Circle())
        }
    }
}

/// 画板上，小人左右两边的空白：左边挑发型和肤色，右边挑衣服。点一下就换，画过的都还在。
struct KidPicker: View {
    @Environment(\.unit) private var u
    @ObservedObject var kids: Kids
    let engine: PaperEngine
    /// 现在皮肤是什么颜色。画了、撤销了都跟着变。
    @State private var tone: String?

    var body: some View {
        if let content = kids.content, let look = kids.look {
            HStack(alignment: .center) {
                VStack(spacing: 22 * u) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(78 * u), spacing: 6 * u), count: 2), spacing: 6 * u) {
                        ForEach(content.hairs) { piece in card(piece, picture: "hair-" + piece.id, side: 78, isOn: look.hair == piece.id) }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(52 * u), spacing: 2 * u), count: 3), spacing: 4 * u) {
                        ForEach(content.tones, id: \.self) { hex in drop(hex) }
                    }
                }
                .frame(width: 162 * u)
                Spacer(minLength: 0)
                VStack(spacing: 14 * u) {
                    ForEach(content.outfits) { piece in card(piece, picture: "outfit-" + piece.id, side: 128, isOn: look.outfit == piece.id) }
                }
                .frame(width: 140 * u)
            }
            .padding(.horizontal, 6 * u)
            .onAppear { tone = engine.fills[String(content.skin)] }
            .onChange(of: ObjectIdentifier(engine)) { tone = engine.fills[String(content.skin)] }
            .onReceive(NotificationCenter.default.publisher(for: .paintChanged)) { note in
                guard (note.object as AnyObject?) === engine else { return }
                tone = engine.fills[String(content.skin)]
            }
        }
    }

    private func card(_ piece: KidContent.Piece, picture: String, side: CGFloat, isOn: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.26 * u, style: .continuous)
        return PressButton(name: piece.zh, isSelected: isOn, action: { kids.choose(piece) }) {
            ZStack {
                if let image = KidArt.image(picture) { Image(uiImage: image).resizable().interpolation(.high).scaledToFit().padding(side * 0.04 * u) }
            }
            .frame(width: side * u, height: side * u)
            .background(shape.fill(Color.hex(isOn ? "#e9e4ff" : "#f4f5fa")))
            .overlay(shape.stroke(Style.violet, lineWidth: 4 * u).opacity(isOn ? 1 : 0))
            .scaleEffect(isOn ? 1 : 0.94)
            .animation(Ease.quick, value: isOn)
        }
    }

    private func drop(_ hex: String) -> some View {
        let isOn = tone == hex
        return PressButton(name: "肤色", isSelected: isOn, action: { kids.choose(tone: hex) }) {
            Circle().fill(Color.hex(hex))
                .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 1))
                .frame(width: 38 * u, height: 38 * u)
                .padding(4 * u)
                .overlay(Circle().stroke(Style.violet, lineWidth: 3.5 * u).opacity(isOn ? 1 : 0))
                .scaleEffect(isOn ? 1.08 : 1)
                .animation(Ease.quick, value: isOn)
                .frame(width: 52 * u, height: 52 * u)
        }
    }
}

/// 家长中心里的开关和说明。
struct KidSettings: View {
    @ObservedObject var kids: Kids

    var body: some View {
        Section {
            Toggle("生命森林里的小人", isOn: $kids.isOn)
        } footer: {
            Text("孩子涂好第一样东西以后，会从小房子那里走出来一个小人，由孩子自己打扮、自己操控：点空地就走过去，点小动物就过去打招呼，点它自己可以跳、挥手、坐下、跳舞。发型、衣服、肤色随便搭，不问男孩女孩。\n长按小人可以重新打扮。也可以对它说英语口令，点嘴巴那个按钮就行。\n关掉只是先不出来，打扮好的样子都留着。")
        }
    }
}

extension Demo {
    /// 截图用。kid 走一圈，反复演；kidmenu 亮着按钮；kidboard 画板上挑；kidtalk 听口令。
    @MainActor
    static func kid(_ model: AppModel) {
        if screen == "kidtalk" { model.talk.use(PretendEars(["Jump"], after: 3)) }
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            paintAll(model)
            while !model.kids.isHere { await wait(0.2) }
            await wait(4)
            model.paintKid()
            await wait(1)
            guard let engine = model.board?.engine, let world = model.world else { return }
            paint(engine, colors: ["#fbd0ae", "#8e5a3c", "#ff8fa3", "#5ac8fa", "#ffd60a", "#34c759"], scribble: false)
            if screen == "kidboard" {
                // 一样一样换过去，看换纸顺不顺、颜色还在不在
                while !Task.isCancelled, let content = model.kids.content {
                    for piece in content.hairs + content.outfits {
                        await wait(2.5)
                        model.kids.choose(piece)
                    }
                }
            }
            await wait(1)
            model.finishBoard()
            await wait(8)
            let eye = SIMD2(world.eye.x, world.eye.z)
            while !Task.isCancelled, let kid = model.kids.kid {
                switch screen {
                case "kidmenu":
                    if !model.kids.isMenuOpen { model.kids.tappedSelf() }
                    await wait(1)
                case "kidtalk":
                    model.talk.talk(only: Kid.id, command: "jump")
                    await wait(2)
                default:
                    for spot in [SIMD2<Float>(-2.5, 1.2), SIMD2(4.6, 0.2), SIMD2(0.2, 1.2)] {
                        kid.go(to: spot, in: world, then: [.wave], looking: eye)
                        while !kid.isFree { await wait(0.2) }
                        await wait(0.6)
                    }
                    for acts in [[KidWalk.Act.jump, .spin], [.happy], [.sit]] {
                        kid.perform(acts, looking: eye)
                        while !kid.isFree { await wait(0.2) }
                        await wait(1.5)
                    }
                }
            }
        }
    }
}
