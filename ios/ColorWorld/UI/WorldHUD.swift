import SwiftUI

/// 世界上的界面（D02 设计图）：左上回我的宇宙，上方中间世界名牌（刚进来时露 3 秒），右上星星计数和「我的创作」；
/// 左下引导角色和她说的话，镜头离开全景时上面多一个「回家」；右下发光的画笔（还没涂过时有小手提示），
/// 点空白的天上可以涂天空。家长入口是右上角很淡的小锁，长按 2 秒。
struct WorldControls: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @State private var hint = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                RoundButton(name: "我的宇宙", symbol: "chevron.backward", tint: Style.violet) {
                    model.openUniverse()
                }
                Spacer()
                if model.titleShown, let pack = model.pack {
                    TitlePlate(pack: pack).allowsHitTesting(false)
                        .transition(UIAccessibility.isReduceMotionEnabled ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                HStack(spacing: 12 * u) {
                    StarCount(count: StarCount.Count(done: model.paintedCount.done, total: model.paintedCount.total))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.starSpot = CGPoint(x: $0.minX + 30 * u, y: $0.midY) }
                        .allowsHitTesting(false)
                    RoundButton(name: "我的创作", symbol: "book.fill", tint: Style.violet) {
                        model.openCreations(from: UnitPoint(x: 0.92, y: 0.06))
                    }
                    HoldButton(name: "家长区，长按两秒", action: { model.showParent = true }) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 15 * u, weight: .bold))
                            .foregroundStyle(Style.ink.opacity(0.55))
                            .frame(width: 40 * u, height: 40 * u)
                            .glass(Circle())
                    }
                    .demoFrame("lock")
                }
            }
            Spacer()
            HStack(alignment: .bottom) {
                if let world = model.world { HomeButton(world: world) }
                Spacer()
                if let world = model.world { WalkButton(world: world) }
            }
            .padding(.bottom, 20 * u)
            HStack(alignment: .bottom, spacing: 4 * u) {
                // 头像和气泡只是看的，点它们等于点后面的世界，不然左下角的花草点不到
                SpeakerAvatar().allowsHitTesting(false)
                Group {
                    if let cue = model.cue {
                        // 换一句就换一个气泡，从说话的人那里冒出来
                        SpeechBubble(text: cue.text, symbols: cue.symbols, picture: cue.picture, isTalking: model.isTalking).id(cue.id)
                    } else if model.created == 0 && model.board == nil {
                        SpeechBubble(text: "Find something to give it color.", symbols: SpeechBubble.findAndColor)
                    }
                }
                .allowsHitTesting(false)
                .transition(.bubble)
                .padding(.bottom, 18 * u)
                Spacer()
                VStack(spacing: 16 * u) {
                    if model.draws.canDraw, !model.draws.isBusy { DrawButton(action: model.drawAnything) }
                    BrushButton(isHeld: model.isBrushHeld, action: model.suggest)
                }
            }
        }
        .edgeMargin()
        .animation(Ease.settle, value: model.cue)
    }
}

/// 「回家」：镜头离全景很远时弹出来，点一下看到完整的世界。放在引导角色头顶上，不和气泡打架。
struct HomeButton: View {
    @Environment(\.unit) private var u
    /// away 由 World3D 里的 CameraWatch（@Observable）通知，只在变化时刷新这个小按钮。
    let world: World3D

    var body: some View {
        let away = world.away
        ZStack {
            if away {
                PressButton(name: "看整个世界", action: { world.wholeWorld() }) {
                    let size = max(84 * u, 76)
                    Image(systemName: "house.fill")
                        .font(.system(size: size * 0.46, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color.hex("#ffc04d"), Color.hex("#ff8a1f")], startPoint: .top, endPoint: .bottom))
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().stroke(Color.hex("#ffc04d"), lineWidth: 4 * u))
                        .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                        .contentShape(Circle())
                }
                .demoFrame("home")
                .transition(.pop)
            }
        }
        .animation(Ease.pop, value: away)
    }
}

/// 上方中间的世界名牌：叶子图标，英文名大字，中文名和阶梯小字。
struct TitlePlate: View {
    @Environment(\.unit) private var u
    let pack: WorldPack

    var body: some View {
        HStack(spacing: 12 * u) {
            Image(systemName: pack.symbol ?? "sparkles")
                .font(.system(size: 22 * u, weight: .bold))
                .foregroundStyle(Style.ink.opacity(0.7))
            VStack(spacing: 0) {
                Text(pack.en)
                    .font(.system(size: 26 * u, weight: .heavy, design: .rounded))
                Text("\(pack.name) · Lv.\(pack.level)")
                    .font(.system(size: 13 * u, weight: .semibold, design: .rounded))
                    .opacity(0.7)
            }
            .foregroundStyle(Style.ink)
        }
        .padding(.horizontal, 28 * u)
        .padding(.vertical, 10 * u)
        .glass(Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// 右上的星星计数：活过来了几个 / 一共几个。主角没涂完时只数主角。多了一个时，等星星飞到（StarFlight）才跳一下、加上去。
struct StarCount: View {
    struct Count: Equatable {
        let done: Int
        let total: Int
    }

    @Environment(\.unit) private var u
    let count: Count
    /// 现在写着的数。
    @State private var shown: Count
    @State private var pops: CGFloat = 0
    @State private var coming: Task<Void, Never>?

    init(count: Count) {
        self.count = count
        _shown = State(initialValue: count)
    }

    var body: some View {
        HStack(spacing: 8 * u) {
            Image(systemName: "star.fill")
                .font(.system(size: 24 * u))
                .foregroundStyle(Color.hex("#ffc83d"))
                .shadow(color: Color.hex("#ffb020").opacity(0.5), radius: 4 * u)
                .beat(.pop, pops)
            Text("\(shown.done)/\(shown.total)")
                .font(.system(size: 22 * u, weight: .heavy, design: .rounded))
                .foregroundStyle(Style.ink)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 18 * u)
        .frame(height: Style.secondary * u)
        .glass(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("活过来了 \(count.done) 个，一共 \(count.total) 个")
        .onChange(of: count) { old, now in
            coming?.cancel()
            guard now.done > old.done, !UIAccessibility.isReduceMotionEnabled else {
                withAnimation(.easeOut(duration: 0.4)) { shown = now }
                return
            }
            coming = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(StarFlight.seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { shown = now }
                playBeat($pops, seconds: 0.4)
            }
        }
    }
}

/// 右下发光的画笔：点一下，镜头飞到一个还没涂的东西，自己进画板。小手只指着世界里要涂的那个（HeroHint），这里不再放第二只。
struct BrushButton: View {
    @Environment(\.unit) private var u
    /// 画笔拿在手里：按钮鼓起来、变成金色，等她点想重涂的东西。
    let isHeld: Bool
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        PressButton(name: "去涂色", action: action) {
            Image(systemName: "paintbrush.pointed.fill")
                .font(.system(size: 36 * u, weight: .bold))
                .foregroundStyle(LinearGradient(colors: [Color.hex("#a98bff"), Style.violet], startPoint: .top, endPoint: .bottom))
                .frame(width: 96 * u, height: 96 * u)
                .background(Circle().fill(isHeld ? Color.hex("#ffe27a") : Color.white))
                .overlay(Circle().stroke(LinearGradient(colors: [Color.hex("#ffe27a"), Color.hex("#ffb020")], startPoint: .top, endPoint: .bottom), lineWidth: 4 * u))
                .shadow(color: Color.hex("#ffd36b").opacity(0.9), radius: pulse ? 22 * u : 12 * u)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 18 * u, weight: .bold))
                        .foregroundStyle(Color.hex("#ffc83d"))
                        .offset(x: -10 * u, y: -8 * u)
                        .opacity(pulse ? 1 : 0.4)
                }
                .scaleEffect(isHeld ? 1.14 : 1)
        }
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// 任务和挑战时浮在世界上的东西（D02 风格）：引导角色的气泡里是题目，点气泡再听一遍；
/// 挑战时上方是星星进度（只显示走到哪，不显示对错，没有爱心生命值）。
struct QuestOverlay: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var quest: Quest

    var body: some View {
        VStack {
            HStack {
                if quest.kind == .challenge {
                    RoundButton(name: "回到世界", symbol: "chevron.backward", tint: Style.violet, action: model.leaveQuest)
                        .demoFrame("quest-back")
                }
                Spacer()
                if quest.kind == .challenge {
                    HStack(spacing: 6 * u) {
                        ForEach(0..<quest.questions.count, id: \.self) { i in
                            Image(systemName: "star.fill")
                                .font(.system(size: 20 * u))
                                .foregroundStyle(i < quest.index ? Color.hex("#ffc83d") : Color.white.opacity(0.75))
                                .shadow(color: i < quest.index ? Color.hex("#ffb020").opacity(0.6) : .clear, radius: 4 * u)
                                .scaleEffect(i == quest.index - 1 ? 1.35 : 1)
                                .animation(.spring(response: 0.35, dampingFraction: 0.45), value: quest.index)
                        }
                    }
                    .padding(.horizontal, 20 * u)
                    .frame(height: Style.secondary * u)
                    .glass(Capsule())
                    .allowsHitTesting(false)
                }
                Spacer()
                Color.clear.frame(width: Style.secondary * u, height: 1)
            }
            Spacer()
            HStack {
                if let world = model.world { HomeButton(world: world) }
                Spacer()
            }
            .padding(.bottom, 20 * u)
            HStack(alignment: .bottom, spacing: 4 * u) {
                SpeakerAvatar().allowsHitTesting(false)
                if let cue = model.cue, cue.speaker != .host || !model.isAsking {
                    // 出题之前先说要做什么、答对了夸一句、小动物插一句：题目先让开，气泡里是正在说的那句
                    SpeechBubble(text: cue.text, symbols: cue.symbols, picture: cue.picture, isTalking: model.isTalking)
                        .id(cue.id)
                        .transition(.bubble)
                        .allowsHitTesting(false)
                        .padding(.bottom, 18 * u)
                } else if let prompt = quest.current?.prompt {
                    if let image = model.picture(for: quest) { HelpPicture(image: image).allowsHitTesting(false) }
                    PressButton(name: "再听一遍", action: model.ask) {
                        SpeechBubble(text: prompt, symbols: quest.current?.askSymbols ?? [], isTalking: model.isTalking)
                    }
                    .padding(.bottom, 18 * u)
                }
                Spacer()
            }
        }
        .edgeMargin()
        .animation(Ease.settle, value: model.cue)
        .animation(Ease.settle, value: model.isAsking)
        // 换下一题：上一题的小图收起来，不是突然没了
        .animation(Ease.settle, value: quest.index)
        .transition(.opacity)
    }
}

/// 听不懂时跳出来的小图，和题目说的是同一个东西。
struct HelpPicture: View {
    @Environment(\.unit) private var u
    let image: UIImage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24 * u, style: .continuous)
        Image(uiImage: image).resizable().scaledToFit()
            .frame(width: 160 * u, height: 120 * u)
            .background(Color.white)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white, lineWidth: 5 * u))
            .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
            .padding(.bottom, 10 * u)
            .transition(.bubble)
            .accessibilityHidden(true)
    }
}

/// 我的创作（D11 的简化版）：孩子涂过、活过来的东西，按世界分组；点一件，飞去它所在的世界看它。
struct CreationsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    private var columns: Int { screen.isPhone ? 4 : 6 }

    private struct Work: Identifiable {
        let world: WorldPack
        let element: WorldPack.Element
        var id: String { world.id + "/" + element.id }
    }

    private struct Shelf: Identifiable {
        let pack: WorldPack
        let works: [Work]
        /// 给小动物许愿画的，和换颜色前的旧样子。
        let wishes: [Wish]
        /// 每天的小惊喜。
        let gifts: [DayGift]
        /// 种在菜地里的。
        let crops: [Crop]
        /// 白纸上随便画的。
        let drawns: [Drawn]
        var id: String { pack.id }
    }

    private var groups: [Shelf] {
        model.packs.compactMap { pack in
            let works = pack.elements
                .filter { model.store.art(world: pack.id, element: $0.id)?.isAwake == true }
                .map { Work(world: pack, element: $0) }
            let wishes = model.wishes.gallery(in: pack.id)
            let gifts = model.days.store.gallery(in: pack.id)
            let crops = model.gardener.store.planted(in: pack.id)
            let drawns = model.draws.store.gallery(in: pack.id)
            guard !works.isEmpty || !wishes.isEmpty || !gifts.isEmpty || !crops.isEmpty || !drawns.isEmpty else { return nil }
            return Shelf(pack: pack, works: works, wishes: wishes, gifts: gifts, crops: crops, drawns: drawns)
        }
    }

    var body: some View {
        ZStack {
            if let image = Art.image("universe-bg") {
                Image(uiImage: image).resizable().scaledToFill().ignoresSafeArea().blur(radius: 6)
            } else {
                StarField()
            }
            VStack(spacing: 18 * u) {
                HStack {
                    RoundButton(name: "关上我的创作", symbol: "chevron.backward", tint: Style.violet) {
                        model.closeCreations()
                    }
                    Spacer()
                    HStack(spacing: 10 * u) {
                        Image(systemName: "star.fill").foregroundStyle(Color.hex("#ffc83d"))
                        Text("My Creations")
                    }
                    .font(.system(size: 26 * u, weight: .heavy, design: .rounded))
                    .foregroundStyle(Style.ink)
                    .padding(.horizontal, 28 * u)
                    .frame(height: Style.secondary * u)
                    .glass(Capsule())
                    Spacer()
                    Color.clear.frame(width: Style.secondary * u, height: 1)
                }
                if groups.isEmpty {
                    Spacer()
                    VStack(spacing: 16 * u) {
                        SpeakerAvatar(size: 120)
                        SpeechBubble(text: "Color something, and it comes alive!", symbols: ["paintbrush.pointed.fill", "arrow.right", "sparkles"], hasTail: false)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24 * u) {
                            ForEach(groups) { shelf in
                                Text("\(shelf.pack.en) · \(shelf.pack.name)")
                                    .font(.system(size: 22 * u, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.3), radius: 3 * u)
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(168 * u), spacing: 16 * u), count: columns), spacing: 16 * u) {
                                    // 一张接一张冒出来；往下翻时新露出来的那排也是
                                    ForEach(Array(shelf.works.enumerated()), id: \.element.id) { i, work in card(work).popIn(order: i % columns) }
                                    ForEach(Array(shelf.wishes.enumerated()), id: \.element.id) { i, wish in card(wish, in: shelf.pack).popIn(order: (shelf.works.count + i) % columns) }
                                    ForEach(Array(shelf.gifts.enumerated()), id: \.element.id) { i, gift in card(gift).popIn(order: (shelf.works.count + shelf.wishes.count + i) % columns) }
                                    ForEach(shelf.crops) { crop in card(crop.word, image: model.gardener.store.picture(of: crop), symbol: "leaf.fill").popIn(order: 0) }
                                    ForEach(shelf.drawns) { one in card("wow", image: model.draws.store.picture(of: one), symbol: "scribble.variable").popIn(order: 0) }
                                }
                            }
                        }
                        .padding(.horizontal, 8 * u)
                    }
                }
            }
            .edgeMargin()
        }
    }

    /// 为许愿画的：点一下念它的名字。
    private func card(_ wish: Wish, in pack: WorldPack) -> some View {
        let name = wish.word ?? (wish.kind == .keepsake ? pack.element(wish.who)?.spoken : nil) ?? "surprise"
        return card(name, image: model.wishes.picture(of: wish), symbol: wish.kind == .keepsake ? "clock.arrow.circlepath" : wish.kind == .surprise ? "gift.fill" : "heart.fill")
    }

    /// 每天的惊喜，打开以后的样子。
    private func card(_ gift: DayGift) -> some View {
        card(model.days.content?.shape(gift.form)?.word ?? "surprise", image: model.days.store.picture(of: gift), symbol: "sun.max.fill")
    }

    private func card(_ name: String, image: UIImage?, symbol: String) -> some View {
        PressButton(name: name, action: { model.voice.say(name.capitalizedFirst + "!") }) {
            VStack(spacing: 6 * u) {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 148 * u, height: 111 * u)
                .background(RoundedRectangle(cornerRadius: 16 * u, style: .continuous).fill(Color.white))
                .clipShape(RoundedRectangle(cornerRadius: 16 * u, style: .continuous))
                Image(systemName: symbol)
                    .font(.system(size: 16 * u, weight: .bold))
                    .foregroundStyle(Color.hex("#ff6fae"))
            }
            .padding(10 * u)
            .glass(RoundedRectangle(cornerRadius: 24 * u, style: .continuous))
        }
    }

    private func card(_ work: Work) -> some View {
        PressButton(name: work.element.label, action: {
            model.visit(world: work.world.id, element: work.element.id)
        }) {
            VStack(spacing: 6 * u) {
                Group {
                    if let image = model.store.texture(world: work.world.id, element: work.element.id) {
                        Image(uiImage: UIImage(cgImage: image)).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 148 * u, height: 111 * u)
                .background(RoundedRectangle(cornerRadius: 16 * u, style: .continuous).fill(Color.white))
                .clipShape(RoundedRectangle(cornerRadius: 16 * u, style: .continuous))
                Text(work.element.label.capitalizedFirst)
                    .font(.system(size: 16 * u, weight: .bold, design: .rounded))
                    .foregroundStyle(Style.ink)
            }
            .padding(10 * u)
            .glass(RoundedRectangle(cornerRadius: 24 * u, style: .continuous))
        }
    }
}
