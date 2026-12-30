import SwiftUI

/// 星空背景：一片安静、会轻轻闪的星星。休息画面用，「我的宇宙」的背景图读不出来时也用它。
struct StarField: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                var rng = SeededRandom(seed: 7)
                for i in 0..<160 {
                    let x = rng.next() * size.width, y = rng.next() * size.height
                    let r = 0.6 + rng.next() * 1.8
                    let twinkle = 0.55 + 0.45 * sin(t * (0.6 + rng.next()) + Double(i))
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(twinkle)))
                }
            }
        }
        .background(LinearGradient(colors: [.hex("#0d1240"), .hex("#2a2a7a"), .hex("#4b3a8f")],
                                   startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea()
    }
}

/// 「我的宇宙」和「我的创作」的背景。图铺满屏幕，多出来的裁掉：手机比图扁，不裁的话会把整页撑高，底下的按钮掉出屏幕。
struct UniverseSky: View {
    var body: some View {
        Color.clear
            .overlay {
                if let image = Art.image("universe-bg") {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    StarField()
                }
            }
            .clipped()
    }
}

struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

/// 我的宇宙（D01 设计图）：星空下一圈漂浮小岛，当前的世界在正中间最大，其余七个沿着发光的轨道排开。
/// 打开 App 第一眼就是它。解锁的发光、一弹一弹，最想让她点的那座有小手在点；没解锁的灰暗不动、挂一把锁。左上是 ColorWorld 和引导角色，上面是「我的宇宙 | 我的创作」，
/// 右上和右下（统计、设置、我的成长）是给家长的，长按 2 秒才进。
struct UniverseView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var hud
    @Environment(\.screen) private var screen
    /// 小岛和名字牌的比例；按钮用 hud。iPad 上两个一样。
    private var u: CGFloat { screen.map }
    @ObservedObject var progress: ProgressStore
    /// 锁着的新小岛在晃；刚开锁的那座弹一下、撒一圈光点。
    @State private var isShaking = false
    @State private var burst: Int?
    @State private var isBig = false
    /// 点了没解锁的小岛：晃一晃，像推了推锁着的门。每座岛点过几次。
    @State private var knocks: [Int: CGFloat] = [:]
    /// 第一次离开宇宙以后就不再一座座浮出来：从世界回来是整个收回来，不叠两种动画。
    private static var hasLaunched = Demo.isOn

    /// 有哪些岛、图片、英文名、摆在哪，写在 Resources/universe.json。第一座在正中间。
    private typealias Planet = UniverseMap.Planet
    private static let planets = UniverseMap.bundled

    /// 某个世界的小岛图，加载画面也用它。
    static func art(level: Int) -> UIImage? {
        planets.first { $0.level == level }.flatMap { Art.big($0.art) }
    }

    /// 最近去过的世界，摆在正中间。
    private var currentLevel: Int {
        let id = model.pack?.id ?? progress.progress.current
        return model.packs.first { $0.id == id }?.level ?? 1
    }

    /// 小手指着哪一座：刚解锁、还没画过的新世界；都画过了就是最近去过的。
    private var invitedLevel: Int {
        model.packs.last { isOpen($0) && !model.hasArt(in: $0.id) }?.level ?? currentLevel
    }

    private var unlockedCount: Int { model.packs.filter { isOpen($0) }.count }

    /// 刚解锁的先画成锁着的，再当着孩子的面打开。
    private func isOpen(_ pack: WorldPack) -> Bool { progress.isUnlocked(pack.id) && model.newWorld != pack.id }

    var body: some View {
        let invited = invitedLevel
        return GeometryReader { geo in
            ZStack {
                background
                orbit(in: geo.size)
                ZStack {
                    ForEach(Self.planets, id: \.level) { p in
                        planet(p, invited: p.level == invited, in: geo.size)
                    }
                    if let mine = UniverseMap.mine { island(mine, in: geo.size) }
                }
                chrome
            }
        }
        .ignoresSafeArea()
        .task { await unlockNewWorld() }
        .onDisappear {
            Self.hasLaunched = true
            Art.leaveUniverse()
        }
    }

    /// 光散开以后：新小岛晃两下，锁掉下来，颜色回来，弹一下。
    private func unlockNewWorld() async {
        guard let id = model.newWorld, let level = model.packs.first(where: { $0.id == id })?.level else { return }
        func wait(_ s: Double) async -> Bool {
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            return !Task.isCancelled && model.newWorld == id
        }
        let still = UIAccessibility.isReduceMotionEnabled
        guard await wait(1.3) else { return }
        if !still { withAnimation(.easeInOut(duration: 0.09).repeatCount(9, autoreverses: true)) { isShaking = true } }
        guard await wait(0.9) else { return }
        burst = level
        withAnimation(.spring(response: 0.45, dampingFraction: 0.5)) {
            isShaking = false
            isBig = !still
            model.openNewWorld()
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        withAnimation(.spring(response: 0.6, dampingFraction: 0.55)) { isBig = false }
    }

    private var background: some View { UniverseSky().ignoresSafeArea() }

    /// 当前世界换到正中间，原来正中间的那个换到它的位置。
    private func spot(_ p: Planet) -> CGPoint {
        let center = Self.planets[0].spot
        if p.level == currentLevel { return center }
        if p.level == 1, let current = Self.planets.first(where: { $0.level == currentLevel }) { return current.spot }
        return p.spot
    }

    /// 手机两边有灵动岛和圆角，最靠边的小岛往里挪一点。half 是小岛一半的宽。
    private func inside(_ at: CGPoint, half: CGFloat, in size: CGSize) -> CGPoint {
        guard screen.isPhone, size.width > 0 else { return at }
        let edge = (screen.side + Style.margin * hud + half) / size.width
        return CGPoint(x: min(max(at.x, edge), 1 - edge), y: at.y)
    }

    /// 把小岛串起来的发光轨道。
    private func orbit(in size: CGSize) -> some View {
        let c = Self.planets[0].spot
        return Ellipse()
            .stroke(LinearGradient(colors: [Color.hex("#fff3b0").opacity(0.9), Color.hex("#ffd6f5").opacity(0.7), Color.hex("#fff3b0").opacity(0.9)],
                                   startPoint: .leading, endPoint: .trailing),
                    lineWidth: 5 * u)
            .shadow(color: Color.hex("#fff3b0").opacity(0.9), radius: 14 * u)
            .frame(width: size.width * 0.60, height: size.height * 0.64)
            .position(x: size.width * c.x, y: size.height * (c.y - 0.01))
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func planet(_ p: Planet, invited: Bool, in size: CGSize) -> some View {
        let pack = model.packs.first { $0.level == p.level }
        let open = pack.map { isOpen($0) } ?? false, isNew = pack != nil && pack?.id == model.newWorld
        let isCurrent = p.level == currentLevel
        let width = (isCurrent ? 330 : 190) * u
        let at = inside(spot(p), half: width / 2, in: size)
        PressButton(name: open ? (pack?.en ?? p.name) : "还没打开的世界", action: {
            guard let pack, open else {
                model.sound.tone(330, 0.16, volume: 0.1, slide: 290)
                playBeat(Binding(get: { knocks[p.level, default: 0] }, set: { knocks[p.level] = $0 }), seconds: 0.55)
                return
            }
            model.travel(to: pack, at: UnitPoint(x: at.x, y: at.y))
        }) {
            VStack(spacing: (isCurrent ? -70 : -34) * u) {
                Group {
                    if let image = isCurrent ? Art.big(p.art) : Art.image(p.art) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Circle().fill(Color.white.opacity(0.3))
                    }
                }
                .frame(width: width, height: width * 0.92)
                // 没解锁的褪了色、压暗，一看就知道还不能点
                .saturation(open ? 1 : 0.35)
                .brightness(open ? 0 : -0.12)
                .opacity(open ? 1 : 0.72)
                .background {
                    if open { IslandGlow(size: width) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if invited { TapHand(size: (isCurrent ? 84 : 60) * u).offset(x: (isCurrent ? -20 : 4) * u, y: -width * 0.12) }
                }
                label(p, pack: pack, open: open, isCurrent: isCurrent)
            }
            .modifier(Floating(isOn: open, seconds: 1.1 + Double(p.level) * 0.12))
            .beat(.wiggle, knocks[p.level, default: 0])
            .rotationEffect(.degrees(isNew && isShaking ? 5 : 0))
            .scaleEffect(burst == p.level && isBig ? 1.3 : 1)
            .overlay { if burst == p.level { SparkleBurst().allowsHitTesting(false) } }
        }
        // 刚打开 App：小岛一座接一座浮出来
        .popIn(order: Self.hasLaunched ? 0 : p.level + 4, isOn: !Self.hasLaunched)
        .demoFrame("planet:\(p.level)")
        .position(x: size.width * at.x, y: size.height * at.y)
        // 能进的岛在上面：挨在一起时点到的是它
        .zIndex(open ? 1 : 0)
    }

    /// 她自己的小岛：没有等级，也没有锁。
    private func island(_ mine: UniverseMap.Mine, in size: CGSize) -> some View {
        let width = 176 * u, at = inside(mine.spot, half: width / 2, in: size)
        return PressButton(name: mine.name, action: { model.openIsland(at: UnitPoint(x: at.x, y: at.y)) }) {
            VStack(spacing: -26 * u) {
                Group {
                    if let image = Art.image(mine.art) { Image(uiImage: image).resizable().scaledToFit() } else { Circle().fill(Color.white.opacity(0.3)) }
                }
                .frame(width: width, height: width * 0.92)
                .background { IslandGlow(size: width) }
                Text(mine.name)
                    .font(.system(size: 16 * u, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16 * u)
                    .padding(.vertical, 8 * u)
                    .background(Capsule().fill(Color.hex("#e0793a").opacity(0.9)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.6), lineWidth: 1.5 * u))
            }
            .modifier(Floating(isOn: true, seconds: 1.7))
        }
        .popIn(order: Self.hasLaunched ? 0 : Self.planets.count + 5, isOn: !Self.hasLaunched)
        .demoFrame("planet:mine")
        .position(x: size.width * at.x, y: size.height * at.y)
        .zIndex(1)
    }

    /// 小岛下面的名字牌：英文名 + Lv。当前世界是金色牌子，其他是紫色；没解锁的上面挂一把小锁。
    private func label(_ p: Planet, pack: WorldPack?, open: Bool, isCurrent: Bool) -> some View {
        VStack(spacing: 2 * u) {
            Text(pack?.en ?? p.name)
                .font(.system(size: (isCurrent ? 26 : 16) * u, weight: .bold, design: .rounded))
            Text("Lv.\(p.level)")
                .font(.system(size: (isCurrent ? 16 : 12) * u, weight: .semibold, design: .rounded))
                .opacity(0.85)
        }
        .foregroundStyle(isCurrent ? Color.hex("#5a3a12") : .white)
        .opacity(open ? 1 : 0.7)
        .padding(.top, open ? 0 : 10 * u)
        .padding(.horizontal, (isCurrent ? 30 : 16) * u)
        .padding(.vertical, (isCurrent ? 10 : 6) * u)
        .background {
            if isCurrent {
                Capsule().fill(LinearGradient(colors: [Color.hex("#fff1c9"), Color.hex("#f5d58f")], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().stroke(Color.white.opacity(0.9), lineWidth: 2 * u))
                    .shadow(color: Color.hex("#ffd36b").opacity(0.7), radius: 12 * u)
            } else {
                Capsule().fill(Color.hex("#5b4bb0").opacity(0.78))
                    .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1.5 * u))
            }
        }
        .overlay(alignment: .top) {
            if !open {
                Image(systemName: "lock.fill")
                    .font(.system(size: 18 * u, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38 * u, height: 38 * u)
                    .background(Circle().fill(Color.hex("#3b2f7a")))
                    .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5 * u))
                    .offset(y: -22 * u)
                    .transition(.asymmetric(insertion: .identity, removal: .move(edge: .bottom).combined(with: .scale(scale: 1.8)).combined(with: .opacity)))
            }
        }
    }

    /// 四个角和上方的界面（D01）。
    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 14 * u) {
                    logo
                    ZStack(alignment: .bottom) {
                        SpeakerAvatar(size: 84).environment(\.unit, u)
                        Text("Lv.\(currentLevel)")
                            .font(.system(size: 12 * u, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.hex("#5a3a12"))
                            .padding(.horizontal, 10 * u).padding(.vertical, 3 * u)
                            .background(Capsule().fill(Color.hex("#ffd36b")))
                            .offset(y: 8 * u)
                    }
                }
                Spacer()
                if !screen.isPhone {
                    tabs
                    Spacer()
                }
                HStack(spacing: 14 * hud) {
                    if screen.isPhone {
                        // 上面中间让给小岛，「我的创作」收成一个圆按钮
                        RoundButton(name: "我的创作", symbol: "book.fill", tint: Style.violet) {
                            model.openCreations(from: UnitPoint(x: 0.8, y: 0.1))
                        }
                    } else {
                        parentButton("成长报告，家长长按两秒", symbol: "chart.bar.fill")
                    }
                    parentButton("设置，家长长按两秒", symbol: "gearshape.fill")
                }
            }
            Spacer()
            HStack(alignment: .bottom) {
                worldsCard
                Spacer()
                // 和右上角的齿轮进的是同一个地方，手机上不重复放
                if !screen.isPhone { growthButton }
            }
        }
        .edgeMargin()
    }

    private var growthButton: some View {
        HoldButton(name: "我的成长，家长长按两秒", outline: AnyShape(Capsule()), action: { model.showParent = true }) {
            HStack(spacing: 10 * u) {
                Image(systemName: "leaf.fill").foregroundStyle(Color.hex("#34c759"))
                Text("My Growth").foregroundStyle(Style.ink)
                Image(systemName: "chevron.right").foregroundStyle(Style.ink.opacity(0.6))
            }
            .font(.system(size: 20 * u, weight: .bold, design: .rounded))
            .padding(.horizontal, 24 * u)
            .frame(height: Style.secondary * u)
            .glass(Capsule())
        }
    }

    private var logo: some View {
        HStack(spacing: 12 * u) {
            Image(systemName: "star.fill")
                .font(.system(size: 52 * u))
                .foregroundStyle(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.hex("#ffb020").opacity(0.8), radius: 12 * u)
                .rotationEffect(.degrees(-8))
            VStack(alignment: .leading, spacing: 0) {
                // 「Color」是彩色的，「World」是白的：名字本身就在说这个 App 做什么
                HStack(spacing: 0) {
                    Text("Color").foregroundStyle(LinearGradient(colors: ["#ff8fa3", "#ffb347", "#ffe066", "#7be07b", "#6fd0ff"].map { Color.hex($0) },
                                                                 startPoint: .leading, endPoint: .trailing))
                    Text("World")
                }
                .font(.system(size: 42 * u, weight: .heavy, design: .rounded))
                .fixedSize()
                .accessibilityElement(children: .combine)
                Text("Create · Learn · Explore")
                    .font(.system(size: 15 * u, weight: .semibold, design: .rounded))
                    .opacity(0.9)
            }
            .foregroundStyle(.white)
            .shadow(color: Color.hex("#141a5c").opacity(0.55), radius: 5 * u, y: 2 * u)
        }
    }

    /// 「我的宇宙 | 我的创作」。
    private var tabs: some View {
        HStack(spacing: 6 * u) {
            tab("My Universe", symbol: "house.fill", selected: true) {}
            tab("My Creations", symbol: "star.fill", selected: false) {
                model.openCreations(from: UnitPoint(x: 0.57, y: 0.06))
            }
        }
        .padding(6 * u)
        .glass(Capsule())
    }

    private func tab(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        PressButton(name: title, isSelected: selected, action: action) {
            HStack(spacing: 8 * u) {
                Image(systemName: symbol).foregroundStyle(Color.hex("#ffc83d"))
                Text(title).foregroundStyle(.white)
            }
            .font(.system(size: 17 * u, weight: .bold, design: .rounded))
            .padding(.horizontal, 18 * u)
            .frame(height: 44 * u)
            .background(Capsule().fill(selected ? Style.violet : .clear))
        }
    }

    private func parentButton(_ name: String, symbol: String) -> some View {
        HoldButton(name: name, action: { model.showParent = true }) {
            Image(systemName: symbol)
                .font(.system(size: 22 * hud, weight: .bold))
                .foregroundStyle(Style.ink.opacity(0.8))
                .frame(width: Style.secondary * hud, height: Style.secondary * hud)
                .glass(Circle())
        }
    }

    /// 左下：已经打开了几个世界（n / 8）和进度条。
    private var worldsCard: some View {
        HStack(spacing: 12 * u) {
            Image(systemName: "star.fill")
                .font(.system(size: 30 * u))
                .foregroundStyle(Color.hex("#ffc83d"))
            VStack(alignment: .leading, spacing: 6 * u) {
                Text("\(unlockedCount) / \(Self.planets.count)")
                    .contentTransition(.numericText())
                    .font(.system(size: 24 * u, weight: .heavy, design: .rounded))
                    .foregroundStyle(Style.ink)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.6))
                    Capsule().fill(LinearGradient(colors: [Color.hex("#ffd36b"), Color.hex("#ffb020")], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 110 * u * CGFloat(unlockedCount) / CGFloat(Self.planets.count))
                }
                .frame(width: 110 * u, height: 10 * u)
            }
        }
        .padding(.horizontal, 22 * u)
        .padding(.vertical, 14 * u)
        .glass(RoundedRectangle(cornerRadius: 26 * u, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("已经打开 \(unlockedCount) 个世界，一共 \(Self.planets.count) 个")
    }
}

/// 能进的小岛后面一圈呼吸的光。
private struct IslandGlow: View {
    let size: CGFloat
    @State private var bright = false

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Color.hex("#fff3b0").opacity(0.95), Color.hex("#ffe08a").opacity(0.45), .clear],
                                 center: .center, startRadius: size * 0.12, endRadius: size * 0.68))
            .frame(width: size * 1.36, height: size * 1.36)
            .scaleEffect(bright ? 1.06 : 0.94)
            .opacity(bright ? 1 : 0.6)
            .animation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true), value: bright)
            .onAppear { bright = !UIAccessibility.isReduceMotionEnabled }
            .allowsHitTesting(false)
    }
}

/// 休息时间到了：盖住画面，提示让眼睛休息；家长长按小锁 2 秒才能继续。
struct RestOverlay: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            StarField()
            VStack(spacing: 40 * u) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 120 * u))
                    .foregroundStyle(Color.hex("#ffd45e"))
                    .breathing(0.07, seconds: 2.4)
                HoldButton(name: "家长长按继续", action: model.endRest) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 26 * u, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: Style.primary * u, height: Style.primary * u)
                        .glass(Circle())
                }
            }
        }
        .onAppear { model.voice.sayChinese("让眼睛休息一下吧") }
    }
}

/// 飞向一座小岛：星星迎面过来，她点的那座岛从远处飘近、轻轻浮动，下面一条光慢慢变长。加载世界时盖在上面。
struct LoadingView: View {
    let pack: WorldPack?
    /// 她点了一下，第几下。
    var onTap: (Int) -> Void = { _ in }

    var body: some View {
        FlightView(island: pack.flatMap { UniverseView.art(level: $0.level) }, onTap: onTap)
            .accessibilityHidden(true)
    }
}

/// 加载 3D 世界时主线程很忙，SwiftUI 的动画会一顿一顿的；这里全用 Core Animation，由系统在别的进程里放，一直是顺的。
private struct FlightView: UIViewRepresentable {
    let island: UIImage?
    let onTap: (Int) -> Void

    func makeUIView(context: Context) -> FlightCanvas {
        let view = FlightCanvas(island: island)
        view.onTap = onTap
        return view
    }
    func updateUIView(_ view: FlightCanvas, context: Context) { view.show(island) }
}

private final class FlightCanvas: UIView {
    private let sky = CAGradientLayer(), stars = CAEmitterLayer()
    private let islandLayer = CALayer()
    var onTap: (Int) -> Void = { _ in }
    private var taps = 0
    private var hasStarted = false

    init(island: UIImage?) {
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        sky.colors = ["#1d2a86", "#3f4bc4", "#8a78e0"].map { UIColor(hex: $0).cgColor }
        layer.addSublayer(sky)

        let star = CAEmitterCell()
        star.contents = Self.dot
        star.birthRate = 40
        star.lifetime = 3.2
        star.velocity = 190
        star.velocityRange = 120
        star.emissionRange = .pi * 2
        star.scale = 0.12
        star.scaleRange = 0.08
        star.scaleSpeed = 0.14
        star.alphaRange = 0.4
        stars.emitterCells = [star]
        stars.emitterShape = .circle
        stars.emitterMode = .outline
        if !UIAccessibility.isReduceMotionEnabled { layer.addSublayer(stars) }

        islandLayer.contents = island?.cgImage
        islandLayer.contentsGravity = .resizeAspect
        islandLayer.shadowColor = UIColor(hex: "#fff3b0").cgColor
        islandLayer.shadowOpacity = 0.9
        islandLayer.shadowRadius = 34
        islandLayer.shadowOffset = .zero
        layer.addSublayer(islandLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 晚一点才知道飞向哪里时补上；飞到了以后保持原样。
    func show(_ island: UIImage?) {
        guard islandLayer.contents == nil, let island else { return }
        islandLayer.contents = island.cgImage
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(bounds.width, bounds.height) * 0.56
        let center = CGPoint(x: bounds.midX, y: bounds.midY - side * 0.06)
        sky.frame = bounds
        stars.frame = bounds
        stars.emitterPosition = center
        stars.emitterSize = CGSize(width: side * 0.5, height: side * 0.5)
        islandLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        islandLayer.position = center
        CATransaction.commit()
        start()
    }

    private func start() {
        guard !hasStarted else { return }
        hasStarted = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        islandLayer.transform = CATransform3DMakeScale(1.12, 1.12, 1)
        let come = CABasicAnimation(keyPath: "transform.scale")
        come.fromValue = 0.42
        come.toValue = 1.12
        come.duration = 9
        come.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.7, 0.4, 1)
        islandLayer.add(come, forKey: "come")
        let float = CABasicAnimation(keyPath: "position.y")
        float.fromValue = -9
        float.toValue = 9
        float.isAdditive = true
        float.duration = 1.7
        float.autoreverses = true
        float.repeatCount = .infinity
        float.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        islandLayer.add(float, forKey: "float")
    }

    // MARK: 等的时候点着玩

    /// 点哪里，哪里就开一朵小星花；点到小岛，小岛弹一下。手指只在这一层玩，不会带进世界里。
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let at = touch.location(in: self)
            bloom(at: at)
            if hypot(at.x - islandLayer.position.x, at.y - islandLayer.position.y) < islandLayer.bounds.width * 0.6 { bounce() }
            onTap(taps)
            taps += 1
        }
    }

    private static let petals = ["#ffd36b", "#ff8fa3", "#7fe0c3", "#8fd0ff", "#d9b3ff"].map { UIColor(hex: $0).cgColor }

    private func bloom(at point: CGPoint) {
        let isGentle = UIAccessibility.isReduceMotionEnabled, time = 0.8, turn = Double(taps) * 0.4
        let flower = CALayer()
        flower.position = point
        layer.addSublayer(flower)
        CATransaction.begin()
        CATransaction.setCompletionBlock { flower.removeFromSuperlayer() }
        for k in 0..<10 {
            let angle = turn + Double(k) / 10 * 2 * .pi, far = isGentle ? 34 : k % 2 == 0 ? 96.0 : 62.0, size = k % 2 == 0 ? 20.0 : 13.0
            let petal = CALayer()
            petal.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            petal.cornerRadius = size / 2
            petal.backgroundColor = Self.petals[(k + taps) % Self.petals.count]
            petal.position = CGPoint(x: cos(angle) * far, y: sin(angle) * far)
            petal.opacity = 0
            flower.addSublayer(petal)
            let fly = CABasicAnimation(keyPath: "position"), fade = CAKeyframeAnimation(keyPath: "opacity"), all = CAAnimationGroup()
            fly.fromValue = NSValue(cgPoint: isGentle ? petal.position : .zero)
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.12, 0.5, 1]
            all.animations = [fly, fade]
            all.duration = time
            all.timingFunction = CAMediaTimingFunction(name: .easeOut)
            petal.add(all, forKey: "bloom")
        }
        CATransaction.commit()
    }

    private func bounce() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let hop = CAKeyframeAnimation(keyPath: "transform.scale")
        hop.values = [0, 0.1, -0.05, 0.02, 0]
        hop.isAdditive = true
        hop.duration = 0.5
        islandLayer.add(hop, forKey: "hop")
    }

    private static let dot: CGImage? = {
        let size = CGSize(width: 32, height: 32)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2))
        }.cgImage
    }()
}
