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

/// 我的宇宙（SPEC 4.3）：每个世界是一颗小星球。解锁的能进；没解锁的只是朦胧的剪影，不显示锁和价格。
struct UniverseView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var progress: ProgressStore

    /// 八个世界的样子，按阶梯排。只有内容包里有的世界能进。
    private static let planets: [(level: Int, color: String, symbol: String)] = [
        (1, "#5bd17a", "leaf.fill"), (2, "#ff8fb1", "rainbow"), (3, "#ffc857", "carrot.fill"),
        (4, "#7fd3ff", "balloon.2.fill"), (5, "#4fb3bf", "house.fill"), (6, "#3a7bd5", "fish.fill"),
        (7, "#b38cff", "crown.fill"), (8, "#ffb347", "sparkles"),
    ]

    var body: some View {
        ZStack {
            StarField()
            GeometryReader { geo in
                ForEach(Self.planets, id: \.level) { p in
                    planet(p, in: geo.size)
                }
            }
            VStack {
                HStack {
                    if model.world != nil {
                        RoundButton(name: "回到世界", symbol: "chevron.backward", tint: .white) {
                            withAnimation { model.showUniverse = false }
                        }
                    }
                    Spacer()
                }
                Spacer()
            }
            .padding(Style.margin * u)
        }
    }

    @ViewBuilder
    private func planet(_ p: (level: Int, color: String, symbol: String), in size: CGSize) -> some View {
        let pack = model.packs.first { $0.level == p.level }
        let open = pack.map { progress.isUnlocked($0.id) } ?? false
        // 八颗星球一上一下错开，沿着屏幕排成一条之字形的路，互不重叠
        let i = CGFloat(p.level - 1)
        let x = size.width * (0.09 + 0.82 * i / 7)
        let y = size.height * (p.level % 2 == 1 ? 0.40 : 0.66)
        let d = (open ? 150 : 104) * u
        PressButton(name: open ? (pack?.name ?? "") : "还没打开的世界", action: {
            if let pack, open { model.travel(to: pack) }
        }) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Color.hex(p.color).opacity(open ? 1 : 0.25), Color.hex(p.color).opacity(open ? 0.7 : 0.1)],
                                         center: .topLeading, startRadius: 4, endRadius: d))
                    .overlay(Circle().stroke(Color.white.opacity(open ? 0.8 : 0.2), lineWidth: 3 * u))
                    .shadow(color: Color.hex(p.color).opacity(open ? 0.8 : 0), radius: 30 * u)
                Image(systemName: open ? p.symbol : "sparkle")
                    .font(.system(size: d * 0.36, weight: .bold))
                    .foregroundStyle(.white.opacity(open ? 0.95 : 0.3))
            }
            .frame(width: d, height: d)
            .scaleEffect(pack?.id == model.pack?.id ? 1.08 : 1)
        }
        .demoFrame("planet:\(p.level)")
        .position(x: x, y: y)
        .allowsHitTesting(open)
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
