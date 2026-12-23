import SwiftUI

/// 星空背景：一片安静、会轻轻闪的星星。开场和「我的宇宙」共用。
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

struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

/// 我的宇宙（D01 设计图）：星空下一圈漂浮小岛，当前的世界在正中间最大，其余七个沿着发光的轨道排开。
/// 解锁的轻轻浮动、能进；没解锁的稍暗、挂一把小锁。左上是 ColorWorld 和引导角色，上面是「我的宇宙 | 我的创作」，
/// 右上和右下（统计、设置、我的成长）是给家长的，长按 2 秒才进。
struct UniverseView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var progress: ProgressStore
    @State private var bob = false

    /// 八个世界：图片、英文名、在 D01 里的位置（屏幕比例）。第 1 阶梯在正中间。
    private struct Planet {
        let level: Int
        let art: String
        let name: String
        let spot: CGPoint
    }

    private static let planets: [Planet] = [
        Planet(level: 1, art: "island-forest", name: "Forest of Life", spot: CGPoint(x: 0.47, y: 0.50)),
        Planet(level: 2, art: "island-rainbow", name: "Rainbow Kingdom", spot: CGPoint(x: 0.28, y: 0.25)),
        Planet(level: 3, art: "island-farm", name: "Happy Farm", spot: CGPoint(x: 0.17, y: 0.49)),
        Planet(level: 4, art: "island-park", name: "Wonder Park", spot: CGPoint(x: 0.26, y: 0.74)),
        Planet(level: 5, art: "island-seaside", name: "Seaside Town", spot: CGPoint(x: 0.56, y: 0.80)),
        Planet(level: 6, art: "island-ocean", name: "Ocean Mystery", spot: CGPoint(x: 0.76, y: 0.58)),
        Planet(level: 7, art: "island-castle", name: "Dream Castle", spot: CGPoint(x: 0.51, y: 0.21)),
        Planet(level: 8, art: "island-stars", name: "Star Adventure", spot: CGPoint(x: 0.75, y: 0.28)),
    ]

    private var currentLevel: Int { model.pack?.level ?? 1 }
    private var unlockedCount: Int { model.packs.filter { progress.isUnlocked($0.id) }.count }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                background
                orbit(in: geo.size)
                ForEach(Self.planets, id: \.level) { p in
                    planet(p, in: geo.size)
                }
                chrome
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            bob = true
        }
    }

    private var background: some View {
        ZStack {
            if let image = Art.image("universe-bg") {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                StarField()
            }
        }
        .ignoresSafeArea()
    }

    /// 当前世界换到正中间，原来正中间的那个换到它的位置。
    private func spot(_ p: Planet) -> CGPoint {
        let center = Self.planets[0].spot
        if p.level == currentLevel { return center }
        if p.level == 1, let current = Self.planets.first(where: { $0.level == currentLevel }) { return current.spot }
        return p.spot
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
    private func planet(_ p: Planet, in size: CGSize) -> some View {
        let pack = model.packs.first { $0.level == p.level }
        let open = pack.map { progress.isUnlocked($0.id) } ?? false
        let isCurrent = p.level == currentLevel
        let width = (isCurrent ? 330 : 190) * u
        let at = spot(p)
        PressButton(name: open ? (pack?.en ?? p.name) : "还没打开的世界", action: {
            guard let pack, open else { return }
            model.travel(to: pack)
        }) {
            VStack(spacing: (isCurrent ? -70 : -34) * u) {
                Group {
                    if let image = Art.image(p.art) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Circle().fill(Color.white.opacity(0.3))
                    }
                }
                .frame(width: width, height: width * 0.92)
                .saturation(open ? 1 : 0.85)
                .shadow(color: isCurrent ? Color.hex("#fff3b0").opacity(0.9) : .clear, radius: 30 * u)
                label(p, pack: pack, open: open, isCurrent: isCurrent)
            }
            .offset(y: open && bob ? -6 * u : 0)
            .animation(.easeInOut(duration: 2.4 + Double(p.level) * 0.15).repeatForever(autoreverses: true), value: bob)
        }
        .demoFrame("planet:\(p.level)")
        .position(x: size.width * at.x, y: size.height * at.y)
        .allowsHitTesting(open)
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
        .padding(.top, open ? 0 : 6 * u)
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
                    .font(.system(size: 12 * u, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26 * u, height: 26 * u)
                    .background(Circle().fill(Color.hex("#3b2f7a")))
                    .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1.5 * u))
                    .offset(y: -15 * u)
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
                        GuideAvatar(size: 84)
                        Text("Lv.\(currentLevel)")
                            .font(.system(size: 12 * u, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.hex("#5a3a12"))
                            .padding(.horizontal, 10 * u).padding(.vertical, 3 * u)
                            .background(Capsule().fill(Color.hex("#ffd36b")))
                            .offset(y: 8 * u)
                    }
                }
                Spacer()
                tabs
                Spacer()
                HStack(spacing: 14 * u) {
                    parentButton("成长报告，家长长按两秒", symbol: "chart.bar.fill")
                    parentButton("设置，家长长按两秒", symbol: "gearshape.fill")
                }
            }
            Spacer()
            HStack(alignment: .bottom) {
                worldsCard
                Spacer()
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
        }
        .padding(Style.margin * u)
    }

    private var logo: some View {
        HStack(spacing: 10 * u) {
            Image(systemName: "star.fill")
                .font(.system(size: 38 * u))
                .foregroundStyle(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.hex("#ffb020").opacity(0.6), radius: 8 * u)
            VStack(alignment: .leading, spacing: 0) {
                Text("ColorWorld")
                    .font(.system(size: 32 * u, weight: .heavy, design: .rounded))
                Text("Create · Learn · Explore")
                    .font(.system(size: 13 * u, weight: .semibold, design: .rounded))
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 4 * u, y: 2 * u)
        }
    }

    /// 「我的宇宙 | 我的创作」。
    private var tabs: some View {
        HStack(spacing: 6 * u) {
            tab("My Universe", symbol: "house.fill", selected: true) {}
            tab("My Creations", symbol: "star.fill", selected: false) {
                withAnimation { model.showCreations = true }
            }
        }
        .padding(6 * u)
        .glass(Capsule())
    }

    private func tab(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        PressButton(name: title, isSelected: selected, action: action) {
            HStack(spacing: 8 * u) {
                Image(systemName: symbol).foregroundStyle(Color.hex("#ffc83d"))
                Text(title).foregroundStyle(selected ? .white : Style.ink)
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
                .font(.system(size: 22 * u, weight: .bold))
                .foregroundStyle(Style.ink.opacity(0.8))
                .frame(width: Style.secondary * u, height: Style.secondary * u)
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
                Text("\(unlockedCount) / 8")
                    .font(.system(size: 24 * u, weight: .heavy, design: .rounded))
                    .foregroundStyle(Style.ink)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.6))
                    Capsule().fill(LinearGradient(colors: [Color.hex("#ffd36b"), Color.hex("#ffb020")], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 110 * u * CGFloat(unlockedCount) / 8)
                }
                .frame(width: 110 * u, height: 10 * u)
            }
        }
        .padding(.horizontal, 22 * u)
        .padding(.vertical, 14 * u)
        .glass(RoundedRectangle(cornerRadius: 26 * u, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("已经打开 \(unlockedCount) 个世界，一共 8 个")
    }
}

/// 第一次打开（SPEC 5.1）：安静的星空，一颗小星球缓缓靠近，然后镜头落进黑白森林。没有注册、没有教程。
struct IntroView: View {
    @EnvironmentObject private var model: AppModel
    @State private var approach: CGFloat = 0.15
    @State private var fade = 1.0

    var body: some View {
        ZStack {
            StarField()
            Circle()
                .fill(RadialGradient(colors: [.white, .hex("#dfe8ff"), .hex("#9fb4ff")], center: .topLeading,
                                     startRadius: 10, endRadius: 260))
                .frame(width: 260, height: 260)
                .shadow(color: .white.opacity(0.6), radius: 40)
                .scaleEffect(approach)
        }
        .opacity(fade)
        .task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)          // 0–2 秒：安静的星空
            withAnimation(.easeIn(duration: 2)) { approach = 1 }         // 2–4 秒：小星球靠近
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            // 世界还没加载好：小星球在跟前轻轻呼吸，等好了再落进去，不出现空白页
            while model.world?.hasRendered != true && model.loadError == nil {
                withAnimation(.easeInOut(duration: 1.2)) { approach = approach > 1.02 ? 1 : 1.06 }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            withAnimation(.easeIn(duration: 2)) { approach = 9 }         // 4–6 秒：镜头落进去
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeOut(duration: 0.8)) { fade = 0 }
            try? await Task.sleep(nanoseconds: 800_000_000)
            model.introFinished()
        }
        .onTapGesture { model.introFinished() }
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

/// 加载世界时（例如从我的宇宙飞去新世界）：星空里一颗小星球轻轻呼吸，不出现空白页和转圈。
struct LoadingView: View {
    @State private var breathe = false

    var body: some View {
        ZStack {
            StarField()
            Circle()
                .fill(RadialGradient(colors: [.white, .hex("#dfe8ff"), .hex("#9fb4ff")], center: .topLeading,
                                     startRadius: 10, endRadius: 200))
                .frame(width: 200, height: 200)
                .shadow(color: .white.opacity(0.6), radius: 40)
                .scaleEffect(breathe ? 1.06 : 0.96)
                .animation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 1.2).repeatForever(), value: breathe)
        }
        .onAppear { breathe = true }
        .accessibilityHidden(true)
    }
}
