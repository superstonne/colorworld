import SwiftUI

/// 每天的惊喜盖在世界上的东西：小动物想起来的那张画、指着门口的小手、信里的画。没有字，孩子不识字。
struct DayOverlay: View {
    @ObservedObject var days: Days
    let world: World3D
    /// 画板、宇宙这些没开着。
    let isClear: Bool

    var body: some View {
        ZStack {
            if isClear {
                if days.isPointing, let scene = days.scene { GiftHint(scene: scene, world: world).transition(.opacity) }
                if let thought = days.thought { ThoughtBubble(world: world, thought: thought).id(thought.id).transition(.pop) }
                if let card = days.card { LetterCard(card: card, close: days.closeCard).id(card.id).transition(.opacity) }
            }
        }
        .animation(Ease.fade, value: isClear)
    }
}

/// 门口的惊喜外面亮一圈，小手点着它。
private struct GiftHint: View {
    @Environment(\.unit) private var u
    let scene: DayScene
    let world: World3D

    var body: some View {
        TimelineView(.animation) { context in
            if let gift = scene.waiting, let circle = scene.circle(of: gift) {
                let wave = UIAccessibility.isReduceMotionEnabled ? 0.8 : 0.7 + 0.3 * sin(context.date.timeIntervalSinceReferenceDate * 3)
                ZStack {
                    Circle()
                        .stroke(Color.hex("#ffe27a"), lineWidth: 5 * u)
                        .shadow(color: Color.hex("#ffd36b"), radius: 14 * u)
                        .frame(width: circle.radius * 2.4, height: circle.radius * 2.4)
                        .opacity(wave)
                        .position(circle.center)
                    TapHand(size: 64 * u)
                        .position(x: min(max(circle.center.x + circle.radius * 0.7 + 20 * u, 60 * u), world.viewSize.width - 60 * u),
                                  y: min(max(circle.center.y + circle.radius * 0.7 + 20 * u, 60 * u), world.viewSize.height - 60 * u))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 想起来的泡泡：里面是她真的画过的那张。从头上冒出来，跟着它走。
private struct ThoughtBubble: View {
    @Environment(\.unit) private var u
    let world: World3D
    let thought: Days.Thought

    var body: some View {
        let w = max(210 * u, 170), h = w * 0.78
        TimelineView(.animation) { context in
            if let circle = world.circle(around: thought.who) {
                let bob = UIAccessibility.isReduceMotionEnabled ? 0 : sin(context.date.timeIntervalSinceReferenceDate * 2) * 4 * u
                let x = min(max(circle.center.x + w * 0.28, w / 2 + 16), max(w / 2 + 16, world.viewSize.width - w / 2 - 16))
                let y = min(max(circle.center.y - circle.radius * 0.8 - h / 2 - 30 * u, h / 2 + 90 * u), max(h, world.viewSize.height - h))
                ZStack {
                    Image(uiImage: thought.picture).resizable().scaledToFit()
                        .frame(width: w * 0.74, height: h * 0.76)
                        .frame(width: w, height: h)
                        .background(Ellipse().fill(Color.white))
                        .overlay(Ellipse().stroke(Color.hex("#ffb3c7"), lineWidth: 5 * u))
                        .position(x: x, y: y + bob)
                    // 从头上冒上去的两个小圆
                    ForEach(0..<2, id: \.self) { i in
                        let side: CGFloat = (i == 0 ? 26 : 15) * u
                        Circle().fill(Color.white).overlay(Circle().stroke(Color.hex("#ffb3c7"), lineWidth: 3 * u))
                            .frame(width: side, height: side)
                            .position(x: x - w * (i == 0 ? 0.24 : 0.3), y: y + bob + h * (i == 0 ? 0.55 : 0.68))
                    }
                }
                .shadow(color: .black.opacity(0.15), radius: 10 * u, y: 4 * u)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 打开的信：信封里抽出她以前的画，旁边是写信的小动物。点哪里都收起来。
private struct LetterCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    let card: Days.Card
    let close: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30 * u, style: .continuous)
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            Image(uiImage: card.picture).resizable().scaledToFit()
                .padding(26 * u)
                .frame(width: 520 * u, height: 400 * u)
                .background(shape.fill(Color.hex("#fffaf0")))
                .overlay(shape.stroke(Color.hex("#ffb3c7"), lineWidth: 6 * u))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 44 * u, weight: .bold))
                        .foregroundStyle(Color.hex("#ff6fae"))
                        .breathing(0.12, seconds: 0.9)
                        .offset(x: 14 * u, y: -14 * u)
                }
                .overlay(alignment: .bottomLeading) {
                    if let face = model.portrait(of: .role(card.who)).image {
                        Image(uiImage: face).resizable().scaledToFill()
                            .frame(width: 120 * u, height: 120 * u)
                            .background(Color.white)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 5 * u))
                            .shadow(color: .black.opacity(0.2), radius: 8 * u, y: 3 * u)
                            .offset(x: -40 * u, y: 34 * u)
                    }
                }
                .rotationEffect(.degrees(-2))
                .shadow(color: .black.opacity(0.25), radius: 24 * u, y: 10 * u)
                .popIn(from: .bottom)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: close)
        .accessibilityElement()
        .accessibilityLabel("信里是你以前的画，点一下收起来")
        .accessibilityAddTraits(.isButton)
    }
}

/// 家长中心里的一段。
struct DaySection: View {
    @ObservedObject var days: Days
    @ObservedObject var light: DayLight
    let close: () -> Void

    var body: some View {
        Section {
            Picker("白天黑夜", selection: $light.mode) {
                Text("跟着真实时间").tag(DayLight.Mode.auto)
                Text("一直是白天").tag(DayLight.Mode.day)
            }
            Picker("小动物几点困", selection: $light.bed) {
                Text("不睡").tag(0.0)
                Text("19:30").tag(19.5)
                Text("20:00").tag(20.0)
                Text("20:30").tag(20.5)
                Text("21:00").tag(21.0)
            }
            .disabled(light.mode == .day)
            Picker("先看看", selection: $light.preview) {
                Text("现在").tag(DayLight.Preview.now)
                Text("傍晚").tag(DayLight.Preview.dusk)
                Text("晚上").tag(DayLight.Preview.night)
            }
            .onChange(of: light.preview) { _, new in if new != .now { close() } }
            Button("现在就来一个小惊喜") { days.rehearseGift() }
        } header: {
            Text("每天的惊喜和晚上")
        } footer: {
            Text("每天门口会来一个小惊喜：一颗蛋、一朵花、一位新客人或一封信，画完才知道是什么；没打开的会一直等着，几天没来也不会少什么。\n到了困的时间，孩子再玩几分钟，小动物就一只只打哈欠睡着，画笔照样能用。\n「先看看」和「现在就来」要先进一个世界；看完记得选回「现在」，关掉 App 也会自己恢复。")
        }
    }
}
