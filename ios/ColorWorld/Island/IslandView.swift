import RealityKit
import SwiftUI

/// 我的小岛的画面：天空、3D 的岛、按钮和托盘。没有字，只有图和声音。
struct IslandView: View {
    @ObservedObject var play: IslandPlay

    var body: some View {
        ZStack {
            LinearGradient(colors: [.hex("#8fd3ff"), .hex("#cdeeff"), .hex("#fff3dc")], startPoint: .top, endPoint: .bottom)
            IslandStage(play: play, scene: play.scene)
            if let c = play.turning { IslandTurner(play: play, scene: play.scene, cell: c).id(c).transition(.scale.combined(with: .opacity)) }
            if let wish = play.wish { IslandBubble(play: play, scene: play.scene).id(wish.id).transition(.opacity) }
            if !Demo.isShot { IslandControls(play: play) }
        }
        .ignoresSafeArea()
        .animation(Ease.fade, value: play.wish)
        .animation(Ease.pop, value: play.turning)
    }
}

/// 3D 的那一层，手指也在这里收。
private struct IslandStage: View {
    @ObservedObject var play: IslandPlay
    /// 不抓住场景，道理和 WorldView 一样：RealityView 撤下来以后，系统还留着搭它的闭包。
    weak var scene: IslandScene?
    @State private var held: CGPoint?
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
        .overlay {
            ZStack { if let held { HoldRing(point: held).transition(.scale(scale: 1.2).combined(with: .opacity)) } }
                .animation(.easeOut(duration: 0.18), value: held)
        }
        .overlay { TouchLayer(action: act, onHold: hold, twists: true) }
    }

    private func act(_ action: Fingers.Action) {
        guard let scene else { return }
        switch action {
        case .grab: scene.grab()
        case .drag(let dx, let dy, let dt): scene.drag(dx: dx, dy: dy, dt: dt)
        case .pinch(let factor, let from, let to): scene.pinch(by: factor, from: from, to: to)
        case .twist(let angle): scene.twist(by: angle)
        case .release(let still): scene.release(still: still)
        case .tap(let at): play.tapped(at: at)
        case .longPress(let at): play.pressed(at: at)
        }
    }

    private func hold(_ at: CGPoint?) {
        guard let at else { return held = nil }
        if play.canPaint(at: SIMD2(Float(at.x), Float(at.y))) { held = at }
    }
}

/// 刚放下的楼梯、门上面浮着的转圈按钮：点它，或者点那样东西自己，都转一格。
private struct IslandTurner: View {
    @Environment(\.unit) private var u
    let play: IslandPlay
    let scene: IslandScene
    let cell: IslandCell
    @State private var spins = 0.0

    var body: some View {
        let size = max(80 * u, 64)
        TimelineView(.animation) { _ in
            if let p = scene.screen(scene.grid.floor(cell) + SIMD3(0, 1.1, 0)) {
                PressButton(name: "转个方向", action: turn) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: size * 0.46, weight: .heavy))
                        .foregroundStyle(Color.white)
                        .rotationEffect(.degrees(spins * 90))
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.hex("#2fb5a0")))
                        .overlay(Circle().stroke(Color.white, lineWidth: 5 * u))
                        .shadow(color: .black.opacity(0.22), radius: 10 * u, y: 4 * u)
                        .contentShape(Circle())
                }
                .demoFrame("island-turn")
                .position(x: CGFloat(p.x), y: max(CGFloat(p.y) - size * 0.6, size))
            }
        }
    }

    private func turn() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { spins += 1 }
        play.turn(cell)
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
        let side = max(116 * u, 96)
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

    /// 泡泡的中心离屏幕底最近多少。手机矮，下面两排托盘占的地方要全让开。
    private func lowest(_ side: CGFloat) -> CGFloat {
        screen.isPhone ? side / 2 + max(96 * u, 72) + max(76 * u, 62) + 78 * u : side * 2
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
                RoundButton(name: "撤销", symbol: "arrow.uturn.backward", action: play.undo)
                    .opacity(play.canUndo ? 1 : 0.4)
                    .disabled(!play.canUndo)
                    .demoFrame("island-undo")
                RoundButton(name: "转到另一边看", symbol: "rotate.3d", action: play.scene.walkAround)
                    .demoFrame("island-around")
                RoundButton(name: play.isPeeking ? "盖上屋顶" : "看看屋里", symbol: play.isPeeking ? "eye.slash.fill" : "eye.fill", action: play.peek)
                    .demoFrame("island-peek")
            }
            Spacer()
            ZStack(alignment: .bottom) {
                VStack(spacing: 10 * u) {
                    if play.kind == .thing { thingRow } else { skinRow }
                    kindRow
                }
                // 手机窄，托盘靠左，右边留给两个工具
                .frame(maxWidth: .infinity, alignment: screen.isPhone ? .leading : .center)
                VStack(spacing: 14 * u) {
                    toolButton(.brush, name: "涂颜色", symbol: "paintbrush.pointed.fill", tint: Style.violet)
                    toolButton(.take, name: "拿走", symbol: "hammer.fill", tint: Color.hex("#ff8a1f"))
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .edgeMargin()
        .animation(Ease.settle, value: model.cue)
        .animation(Ease.pop, value: play.kind)
        .animation(Ease.quick, value: play.tool)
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
        .demoFrame(tool == .take ? "island-take" : "island-brush")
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

    /// 放什么。
    private var kindRow: some View {
        let size = max(96 * u, 72), isBuilding = play.tool == .build
        return HStack(spacing: 10 * u) {
            ForEach(play.content.kinds, id: \.self) { kind in
                PressButton(name: play.content.piece(kind)?.zh ?? "", isSelected: isBuilding && play.kind == kind, action: { play.choose(kind) }) {
                    tile(play.held[kind].flatMap { play.pictures[$0] } ?? play.pictures[kind.rawValue], size: size, isOn: isBuilding && play.kind == kind)
                }
                .demoFrame("island-" + kind.rawValue)
            }
            if !play.things.isEmpty {
                PressButton(name: "别的世界带来的", isSelected: isBuilding && play.kind == .thing, action: { play.choose(.thing) }) {
                    tile(play.things.first { $0.id == play.thing }?.picture ?? play.things.first?.picture, size: size, isOn: isBuilding && play.kind == .thing)
                }
                .demoFrame("island-thing")
            }
        }
        .padding(.horizontal, 16 * u)
        .padding(.vertical, 10 * u)
        .glass(Capsule())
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
