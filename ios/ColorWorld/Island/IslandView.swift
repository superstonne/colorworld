import RealityKit
import SwiftUI

/// 我的小岛的画面：天空、3D 的岛、按钮和托盘。没有字，只有图和声音。
struct IslandView: View {
    @ObservedObject var play: IslandPlay
    /// 岛的画面，托盘里拖出来的也照它量位置。
    static let space = "island"

    var body: some View {
        ZStack {
            LinearGradient(colors: [.hex("#8fd3ff"), .hex("#cdeeff"), .hex("#fff3dc")], startPoint: .top, endPoint: .bottom)
            IslandStage(play: play, scene: play.scene)
            if let c = play.ring { IslandRing(play: play, scene: play.scene, cell: c).id(c).transition(.scale.combined(with: .opacity)) }
            // 正在挑花纹、上面浮着按钮时先让开
            if let wish = play.wish, play.ring == nil, !play.isPicking { IslandBubble(play: play, scene: play.scene).id(wish.id).transition(.opacity) }
            if !Demo.isShot { IslandControls(play: play) }
            IslandHintHand(hint: play.hint)
        }
        .coordinateSpace(.named(Self.space))
        .ignoresSafeArea()
        .animation(Ease.fade, value: play.wish)
        .animation(Ease.pop, value: play.ring)
        .animation(Ease.fade, value: play.isPicking)
    }
}

/// 3D 的那一层，手指也在这里收。
private struct IslandStage: View {
    @ObservedObject var play: IslandPlay
    /// 不抓住场景，道理和 WorldView 一样：RealityView 撤下来以后，系统还留着搭它的闭包。
    weak var scene: IslandScene?
    @State private var updates: EventSubscription?

    var body: some View {
        let isPlain = play.detail > .full
        // 这个闭包系统会一直留着：只许弱弱地拿着场景，不能碰 self（里面有 play，整座岛就放不掉了）
        RealityView { [weak scene = self.scene, updates = $updates] content in
            content.camera = .virtual
            content.renderingEffects.motionBlur = .disabled
            content.renderingEffects.depthOfField = .disabled
            content.renderingEffects.cameraGrain = .disabled
            if LushGate.shared.level >= .high { content.renderingEffects.antialiasing = .multisample4X }
            guard let scene else { return }
            content.add(scene.root)
            updates.wrappedValue = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                MainActor.assumeIsolated { scene?.update(dt: Float(event.deltaTime)) }
            }
        } update: { content in
            // 转不动了：边缘不再每个像素取 4 个点，显卡最费的就是它
            if isPlain { content.renderingEffects.antialiasing = .none }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { scene?.viewSize = $0 }
        .overlay { TouchLayer(action: act, onHold: { _ in }, twists: true, builds: true) }
    }

    private func act(_ action: Fingers.Action) {
        guard let scene else { return }
        switch action {
        case .press(let at):
            // 正在飞的停下来，手指底下才不会跑掉
            scene.grab()
            scene.release(still: true)
            play.press(at: at)
        case .slide(let at): play.slide(to: at)
        case .drop: play.drop()
        case .cancel: play.letGo()
        case .grab: if play.isLooking { scene.grab() }
        case .drag(let dx, _, _): scene.spin(dx: dx)
        case .pinch(let factor, let from, let to): scene.pinch(by: factor, from: from, to: to)
        case .twist(let angle): scene.twist(by: angle)
        case .release(let still): scene.release(still: still)
        case .tap: play.tap()
        case .longPress: play.hold()
        }
    }
}

/// 一块东西上面浮着的按钮：转个方向、换颜色、敲掉。用不上的不出现。
private struct IslandRing: View {
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    let play: IslandPlay
    let scene: IslandScene
    let cell: IslandCell
    @State private var spins = 0.0

    var body: some View {
        let size = max(80 * u, 64), gap = 10 * u
        let count = CGFloat((play.canTurn(cell) ? 1 : 0) + (play.canPaint(cell) ? 1 : 0) + 1)
        // 不出画面，也不压到四边的按钮
        let half = (count * size + (count - 1) * gap) / 2, side = Style.margin * u + screen.side
        TimelineView(.animation) { _ in
            if let p = scene.screen(scene.grid.floor(cell) + SIMD3(0, 1.1, 0)), let foot = scene.screen(scene.grid.floor(cell)) {
                // 上面放不下就浮在它下面，不盖住它自己
                let above = CGFloat(p.y) - size * 0.6, top = size * 0.5 + Style.margin * u + 76 * u
                let y = above >= top ? above : CGFloat(foot.y) + size * 0.9
                HStack(spacing: gap) {
                    if play.canTurn(cell) {
                        button("转个方向", "arrow.clockwise", "#2fb5a0", size, spin: spins * 90) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { spins += 1 }
                            play.turn(cell)
                        }
                        .demoFrame("island-turn")
                    }
                    if play.canPaint(cell) {
                        button("换颜色", "paintbrush.pointed.fill", "#7a5cd6", size) { play.brush(cell) }
                            .demoFrame("island-brush")
                    }
                    button("敲掉", "hammer.fill", "#ff8a1f", size) { play.remove(cell) }
                        .demoFrame("island-smash")
                }
                .position(x: min(max(CGFloat(p.x), side + half), max(side + half, scene.viewSize.width - side - half)),
                          y: min(max(y, top), max(size, scene.viewSize.height - 150 * u - size * 0.5)))
            }
        }
    }

    private func button(_ name: String, _ symbol: String, _ color: String, _ size: CGFloat, spin: Double = 0, action: @escaping () -> Void) -> some View {
        PressButton(name: name, action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .heavy))
                .foregroundStyle(Color.white)
                .rotationEffect(.degrees(spin))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.hex(color)))
                .overlay(Circle().stroke(Color.white, lineWidth: 5 * u))
                .shadow(color: .black.opacity(0.22), radius: 10 * u, y: 4 * u)
                .contentShape(Circle())
        }
    }
}

/// 小动物头上的泡泡：想要的东西的小图，要什么颜色就带一滴颜料，要几个就排几个点。点它再听一遍。
private struct IslandBubble: View {
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    let play: IslandPlay
    let scene: IslandScene
    @State private var isShown = false

    var body: some View {
        // 手机上小一些，少挡着搭东西的地方
        let side = screen.isPhone ? max(92 * u, 68) : max(116 * u, 96)
        TimelineView(.animation) { _ in
            if let who = play.asker, let p = scene.screen(who.holder.position + SIMD3(0, who.height + 0.15, 0)) {
                // 出了画面就停在边上
                let x = min(max(CGFloat(p.x), side), max(side, scene.viewSize.width - side))
                let y = min(max(CGFloat(p.y) - side * 0.6, side + 80 * u), max(side, scene.viewSize.height - lowest(side)))
                PressButton(name: play.wish?.chinese ?? "", action: play.repeatWish) { card(side) }
                    .demoFrame("island-wish")
                    .scaleEffect(isShown ? 1 : 0.2, anchor: .bottom)
                    .position(x: x, y: y)
            }
        }
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return isShown = true }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { isShown = true }
        }
    }

    /// 泡泡的中心离屏幕底最近多少。手机矮，把下面的托盘让开。
    private func lowest(_ side: CGFloat) -> CGFloat {
        screen.isPhone ? side / 2 + 144 * u : side * 2
    }

    private func card(_ side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
        return VStack(spacing: side * 0.05) {
            if let picture = play.wishPicture {
                Image(uiImage: picture).resizable().scaledToFit()
            }
            if let wish = play.wish, wish.count > 1 {
                HStack(spacing: side * 0.05) {
                    ForEach(0..<wish.count, id: \.self) { k in
                        Circle().fill(k < wish.done ? Color.hex("#ffc04d") : Color.hex("#e6dfd2")).frame(width: side * 0.11, height: side * 0.11)
                    }
                }
            }
        }
        .padding(side * 0.16)
        .frame(width: side, height: side)
        .background(shape.fill(Color.white))
        .overlay(shape.stroke(Color.hex("#ffc04d"), lineWidth: 5 * u))
        .overlay(alignment: .bottomTrailing) {
            if let hex = play.wishColor {
                Image(systemName: "drop.fill")
                    .font(.system(size: side * 0.24, weight: .bold))
                    .foregroundStyle(Color.hex(hex))
                    .frame(width: side * 0.4, height: side * 0.4)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().stroke(Color.hex("#ffc04d"), lineWidth: 3 * u))
                    .offset(x: side * 0.12, y: side * 0.12)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 12 * u, y: 5 * u)
    }
}

/// 四边的按钮和下面的托盘。
private struct IslandControls: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    @ObservedObject var play: IslandPlay

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12 * u) {
                RoundButton(name: "我的宇宙", symbol: "chevron.backward", tint: Style.violet, action: model.openUniverse)
                    .demoFrame("island-back")
                // 只是看的，点它们等于点后面的岛
                HStack(alignment: .bottom, spacing: 4 * u) {
                    SpeakerAvatar(size: 84)
                    if let cue = model.cue {
                        SpeechBubble(text: cue.text, symbols: cue.symbols, picture: cue.picture, isTalking: model.isTalking).id(cue.id)
                            .transition(.bubble)
                    }
                }
                .allowsHitTesting(false)
                Spacer()
                RoundButton(name: play.isWide ? "走近" : "看整座岛", symbol: play.isWide ? "plus.magnifyingglass" : "minus.magnifyingglass", action: play.toggleWide)
                    .demoFrame("island-wide")
                RoundButton(name: "转到另一边看", symbol: "rotate.3d", action: play.scene.walkAround)
                    .demoFrame("island-around")
                RoundButton(name: play.isPeeking ? "盖上屋顶" : "看看屋里", symbol: play.isPeeking ? "eye.slash.fill" : "eye.fill", action: play.peek)
                    .demoFrame("island-peek")
            }
            Spacer()
            ZStack(alignment: .bottom) {
                VStack(spacing: 10 * u) {
                    if play.isPicking {
                        Group { if play.kind == .thing { thingRow } else { skinRow } }.transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                    }
                    kindRow
                }
                // 手机窄，托盘靠左，右边留给撤销和锤子
                .frame(maxWidth: .infinity, alignment: screen.isPhone ? .leading : .center)
                VStack(spacing: 14 * u) {
                    undoButton
                    toolButton(.take, name: "拿走", symbol: "hammer.fill", tint: Color.hex("#ff8a1f"))
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .edgeMargin()
        .animation(Ease.settle, value: model.cue)
        .animation(Ease.pop, value: play.kind)
        .animation(Ease.quick, value: play.tool)
        .animation(Ease.pop, value: play.isPicking)
        .animation(Ease.pop, value: play.skins)
    }

    private func toolButton(_ tool: IslandPlay.Tool, name: String, symbol: String, tint: Color) -> some View {
        let isOn = play.tool == tool, size = max(84 * u, 68)
        return PressButton(name: name, isSelected: isOn, action: { play.toggle(tool) }) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(isOn ? Color.white : tint)
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? tint : Color.white))
                .overlay(Circle().stroke(tint, lineWidth: 4 * u))
                .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                .contentShape(Circle())
        }
        .demoFrame("island-take")
    }

    /// 敲错了马上点得到：就在锤子上面。
    private var undoButton: some View {
        let size = max(84 * u, 68)
        return PressButton(name: "撤销", action: play.undo) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(Style.ink.opacity(play.canUndo ? 1 : 0.3))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white))
                .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                .contentShape(Circle())
        }
        .disabled(!play.canUndo)
        .demoFrame("island-undo")
    }

    private func tile(_ picture: UIImage?, size: CGFloat, isOn: Bool, symbol: String = "square.dashed") -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return Group {
            if let picture { Image(uiImage: picture).resizable().scaledToFit() } else {
                Image(systemName: symbol).font(.system(size: size * 0.36, weight: .bold)).foregroundStyle(Style.ink.opacity(0.5))
            }
        }
        .frame(width: size * 0.86, height: size * 0.86)
        .frame(width: size, height: size)
        .background(shape.fill(Color.white))
        .overlay(shape.stroke(isOn ? Style.accent : Color.clear, lineWidth: 5 * u))
        .scaleEffect(isOn ? 1.06 : 1)
        .contentShape(shape)
    }

    /// 放什么，最后一格是给草地画花纹。拿着锤子时只剩一格，点它就回来搭。
    private var kindRow: some View {
        // 手机上八格要和右边的锤子摆得下
        let size = screen.isPhone ? 84 * u : max(96 * u, 72), isBuilding = play.tool == .build
        return HStack(spacing: (screen.isPhone ? 7 : 10) * u) {
            ForEach(play.content.kinds, id: \.self) { kind in
                if isBuilding || kind == play.kind { kindTile(kind, name: play.content.piece(kind)?.zh ?? "", size: size) }
            }
            if !play.things.isEmpty, isBuilding || play.kind == .thing { kindTile(.thing, name: "别的世界带来的", size: size) }
            if isBuilding {
                PressButton(name: "给草地画花纹", action: play.paintGround) {
                    tile(play.pictures["ground"], size: size, isOn: false)
                        .overlay(alignment: .bottomTrailing) { brushBadge(size) }
                }
                .demoFrame("island-ground")
            }
        }
        .padding(.horizontal, (screen.isPhone ? 12 : 16) * u)
        .padding(.vertical, 10 * u)
        .glass(Capsule())
    }

    /// 点一下选它，再点一下换花纹，按着能直接拖到岛上。
    private func kindTile(_ kind: IslandKind, name: String, size: CGFloat) -> some View {
        let isOn = play.tool == .build && play.kind == kind
        let picture = kind == .thing ? play.things.first { $0.id == play.thing }?.picture ?? play.things.first?.picture
            : play.held[kind].flatMap { play.pictures[$0] } ?? play.pictures[kind.rawValue]
        return CarryTile(name: name, isSelected: isOn, play: play, kind: kind) {
            tile(picture, size: size, isOn: isOn)
                .overlay(alignment: .bottomTrailing) { if isOn, kind != .thing { brushBadge(size) } }
        }
        .demoFrame("island-" + kind.rawValue)
    }

    /// 角上的小画笔：这一格里还能画花纹。
    private func brushBadge(_ size: CGFloat) -> some View {
        Image(systemName: "paintbrush.pointed.fill")
            .font(.system(size: size * 0.2, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: size * 0.36, height: size * 0.36)
            .background(Circle().fill(Style.violet))
            .overlay(Circle().stroke(Color.white, lineWidth: 2.5 * u))
            .offset(x: size * 0.06, y: size * 0.06)
    }

    /// 这种东西有哪些花纹：白的、她画过的，最后一个是画一张新的。
    private var skinRow: some View {
        let size = max(76 * u, 62), kind = play.kind
        return HStack(spacing: 8 * u) {
            PressButton(name: "白的", isSelected: play.held[kind] == nil, action: { play.hold(nil, of: kind) }) {
                tile(play.pictures[kind.rawValue], size: size, isOn: play.held[kind] == nil)
            }
            ForEach(play.skins(for: kind), id: \.id) { skin in
                PressButton(name: "她画的", isSelected: play.held[kind] == skin.id, action: { play.hold(skin.id, of: kind) }) {
                    tile(play.pictures[skin.id], size: size, isOn: play.held[kind] == skin.id)
                }
            }
            if play.hasRoomForSkin(kind) {
                PressButton(name: "画一张新的", action: { play.paintNew(kind) }) {
                    tile(nil, size: size, isOn: false, symbol: "paintbrush.pointed.fill")
                }
                .demoFrame("island-new")
            }
        }
        .padding(.horizontal, 12 * u)
        .padding(.vertical, 8 * u)
        .glass(Capsule())
    }

    /// 十几样东西手机上一排放不下，横着滑。
    @ViewBuilder private var thingRow: some View {
        if screen.isPhone {
            ScrollView(.horizontal, showsIndicators: false) { things }
                .frame(maxWidth: 760 * u)
                .glass(Capsule())
                .clipShape(Capsule())
        } else {
            things.glass(Capsule())
        }
    }

    private var things: some View {
        let size = max(62 * u, 54)
        return HStack(spacing: 8 * u) {
            ForEach(play.things) { one in
                PressButton(name: one.zh, isSelected: play.thing == one.id, action: { play.hold(thing: one.id) }) {
                    tile(one.picture, size: size, isOn: play.thing == one.id)
                }
            }
        }
        .padding(.horizontal, 12 * u)
        .padding(.vertical, 8 * u)
    }
}

/// 托盘里能拖出来的一格：按下就选中，拖出去就跟着手指到岛上，松手放好。
private struct CarryTile<Label: View>: View {
    let name: String
    let isSelected: Bool
    let play: IslandPlay
    let kind: IslandKind
    @ViewBuilder let label: () -> Label
    /// 手指在画面的哪里；松手、被系统收走都会变回 nil。
    @GestureState private var finger: CGPoint?

    var body: some View {
        label()
            .contentShape(Rectangle())
            .scaleEffect(finger == nil ? 1 : 0.9)
            .animation(Ease.quick, value: finger == nil)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(IslandView.space)).updating($finger) { value, state, _ in state = value.location }
                .onChanged { value in
                    // 手指会抖：挪出一截才算拖
                    guard play.isCarrying || hypot(value.translation.width, value.translation.height) > 24 else { return }
                    play.carry(kind, to: SIMD2(Float(value.location.x), Float(value.location.y)))
                })
            .onChange(of: finger == nil) { _, isUp in
                if !isUp { play.choose(kind) } else if play.isCarrying { play.drop() }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { play.choose(kind) }
    }
}
