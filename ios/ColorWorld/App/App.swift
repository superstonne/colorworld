import SwiftUI

@main
struct ColorWorldApp: App {
    @StateObject private var model = Demo.isOn ? Demo.makeModel() : AppModel()

    init() { UndoHistory.clearFiles() }

    var body: some Scene {
        WindowGroup {
            // 这一层还在安全区里面，量得到手机灵动岛有多宽；RootView 自己铺满屏幕
            GeometryReader { safe in
                RootView(inset: max(safe.safeAreaInsets.leading, safe.safeAreaInsets.trailing))
            }
                .environmentObject(model)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    /// 左右安全区里大的那个，iPad 是 0。
    let inset: CGFloat

    var body: some View {
        GeometryReader { geo in
            let screen = Screen(size: geo.size, inset: inset, isPhone: UIDevice.current.userInterfaceIdiom == .phone)
            ZStack {
                // 和启动画面同一种夜空蓝，打开时不闪白
                Color("LaunchSky").ignoresSafeArea()
                // 垫在预览后面，和画板自己的底色一样，直接换上；淡的是画板那一层
                if model.boardSettled || model.boardLingers { BoardView.backdrop.ignoresSafeArea().transition(.identity) }
                if let world = model.world {
                    WorldView(world: world, onTap: { model.tapped($0, at: $1) }, onTapNothing: { model.tappedSky(at: $0) }, onLongPress: { model.longPressed($0) },
                              canHold: { model.canRepaint($0) })
                        // 上面盖着别的画面时，手指碰不到世界
                        .allowsHitTesting(model.worldTouchable && model.board == nil && !model.showUniverse && !model.showCreations)
                        .ignoresSafeArea()
                    // 和 3D 画面用同一套坐标，所以也铺满屏幕
                    ZStack {
                        if let hero = model.hintHero, !Demo.isShot { HeroHint(world: world, element: hero).transition(.opacity) }
                        if let target = model.questHint, !Demo.isShot { HeroHint(world: world, element: target).id(target).transition(.opacity) }
                        if model.wishShown, let wish = model.wish, model.board == nil, model.quest == nil {
                            WishBubble(world: world, wish: wish, picture: model.wishPicture, action: model.acceptWish).id(wish.id).transition(.opacity)
                        }
                        // 许愿的泡泡已经在它头上了，就不再冒声波
                        if let who = model.cue?.speaker.role, model.board == nil, !(model.wishShown && model.wish?.who == who),
                           // 想起来的那张画也在头上，同样不叠
                           model.days.thought?.who != who {
                            TalkMark(world: world, who: who, mouth: { model.voice.mouth }).id(who).transition(.opacity)
                        }
                        DayOverlay(days: model.days, world: world, isClear: !model.mustStop(.day))
                        if let lit = model.lit, model.board == nil { TapRing(world: world, lit: lit).id(lit.id) }
                        if let pen = model.pen, model.board == nil, !Demo.isShot { PenPrompt(pen: pen, action: model.usePen).id(pen.id).transition(.asymmetric(insertion: .identity, removal: .opacity)) }
                        if let ripple = model.ripple, model.board == nil { TouchRipple(ripple: ripple).id(ripple.id) }
                    }
                    // 小手、声波、小画笔换地方时淡出淡入
                    .animation(Ease.fade, value: model.hintHero)
                    .animation(Ease.fade, value: model.questHint)
                    .animation(Ease.fade, value: model.cue)
                    .animation(Ease.fade, value: model.board?.id)
                    .ignoresSafeArea()
                }
                // 世界还没画出第一帧时盖着加载画面：朝着她点的那座小岛飞过去，飞到了就穿进去
                if let island = model.island {
                    IslandView(play: island)
                        .allowsHitTesting(model.board == nil && !model.showUniverse && !model.showCreations)
                        .transition(.opacity)
                }
                if model.loadError == nil, !model.worldVisible, !model.showUniverse, model.island == nil {
                    LoadingView(pack: model.loading, onTap: model.playedWhileWaiting)
                        .ignoresSafeArea()
                        .transition(.asymmetric(insertion: .opacity, removal: .dive(at: .center)))
                }
                if model.worldVisible, model.quest == nil, model.passage == nil, model.board == nil, !model.talking, !Demo.isShot {
                    WorldControls().allowsHitTesting(model.worldTouchable).transition(.opacity)
                }
                if model.worldVisible, model.quest == nil, model.passage == nil, model.board == nil, !Demo.isShot, let world = model.world {
                    TalkLayer(talk: model.talk, world: world).allowsHitTesting(model.worldTouchable).ignoresSafeArea()
                    BuddyLayer(buddy: model.buddy).ignoresSafeArea()
                    if let garden = world.pack.garden { SeedTray(gardener: model.gardener, garden: garden).allowsHitTesting(model.worldTouchable) }
                    if world.pack.parade != nil { BalloonTray(play: model.parade).allowsHitTesting(model.worldTouchable) }
                    if world.pack.tent != nil { TentTray(play: model.tent).allowsHitTesting(model.worldTouchable) }
                    if world.pack.tale?.cheer != nil { TaleTray(play: model.tale).allowsHitTesting(model.worldTouchable) }
                    if world.pack.tale?.skills != nil { SkillTray(play: model.tale).allowsHitTesting(model.worldTouchable) }
                    if world.pack.movie != nil { MovieTray(play: model.movie).allowsHitTesting(model.worldTouchable) }
                    DrawTray(play: model.draws).allowsHitTesting(model.worldTouchable)
                    if world.pack.toys != nil { ToysTray(play: model.toys).allowsHitTesting(model.worldTouchable) }
                    if world.pack.feast != nil { FeastTray(play: model.feast).allowsHitTesting(model.worldTouchable) }
                    if world.pack.welcome != nil { WelcomeTray(play: model.welcome).allowsHitTesting(model.worldTouchable) }
                    if world.pack.mirror != nil { MirrorView(play: model.mirror).allowsHitTesting(model.worldTouchable).ignoresSafeArea() }
                    if world.pack.shop != nil { WardrobeTray(wardrobe: model.wardrobe).allowsHitTesting(model.worldTouchable) }
                }
                if let quest = model.quest {
                    if let give = quest.current?.give { FeedTray(quest: quest, give: give).ignoresSafeArea().transition(.opacity) }
                    QuestOverlay(quest: quest)
                }
                if model.awakening {
                    // 唤醒仪式时点任何地方都跳过
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                        .onTapGesture { model.skipAwakening() }
                }
                if let board = model.board {
                    BoardView(board: board)
                        .environment(\.unit, screen.board)
                        .id(board.id)
                        .transition(model.boardLeaps ? .opacity : .grow(from: model.boardSpot))
                }
                if let star = model.star { StarFlight(star: star).id(star.id).ignoresSafeArea() }
                if let burst = model.sparkles {
                    SparkleBurst().id(burst).allowsHitTesting(false)
                }
                if model.showUniverse {
                    UniverseView(progress: model.progress).transition(.dive(at: model.universeSpot))
                }
                if let step = model.passage {
                    PassageVeil(step: step, skip: model.skipPassage).transition(.opacity)
                }
                if let error = model.loadError {
                    // 给家长看的，孩子照样能点别的小岛
                    Text(error)
                        .font(.callout)
                        .padding(12)
                        .background(.regularMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 24)
                        .transition(.opacity)
                }
                if model.showCreations {
                    CreationsView().transition(.grow(from: model.creationsSpot))
                }
                if model.resting {
                    RestOverlay().transition(.opacity)
                }
                if !Demo.isOn { LaunchVeil() }
                if Demo.screen == "child" {
                    FingerOverlay()
                }
            }
            .animation(Ease.fade, value: model.loadError)
            .onReceive(NotificationCenter.default.publisher(for: .paintChanged)) { note in
                guard let engine = model.board?.engine, (note.object as AnyObject?) === engine else { return }
                model.world?.preview.refresh(engine)
            }
            .demoFrame("root")
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in model.sound.resume() }
            .sheet(isPresented: $model.showParent) {
                ParentView(book: model.book, progress: model.progress)
                    .presentationSizing(.page)
                    .preferredColorScheme(model.appearance == "light" ? .light : model.appearance == "dark" ? .dark : nil)
            }
            .environment(\.unit, screen.unit)
            .environment(\.screen, screen)
            .task {
                guard !Demo.isTesting else { return }
                // 真正使用时停在主界面，点小岛才进世界；只有演示会自己走进去
                guard Demo.isOn else {
                    // 让宇宙先动起来，再在后面准备
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    return model.prepare()
                }
                Demo.beforeWorld(model)
                if Demo.screen == "universe" { return }
                if Demo.screen == "island" { return await Demo.island(model) }
                // 试覆盖安装：旧版搭的小岛，新版打开看看
                if Demo.screen == "saved", UserDefaults.standard.string(forKey: "world") == "island" { return model.openIsland() }
                if model.world == nil, let first = Demo.firstPack(model) { await model.enter(first) }
                Demo.afterLaunch(model)
                if Demo.screen == "tour" { await Demo.tour(model) }
                if Demo.screen == "preview" { await Demo.preview(model) }
                if Demo.screen == "gate" { await Demo.gate(model) }
                if Demo.screen == "leap" { await Demo.leap(model) }
                if Demo.screen == "relay" { await Demo.relay(model) }
                if Demo.screen == "repaint" { await Demo.repaint(model) }
                if Demo.screen == "reenter" { await Demo.reenter(model) }
                if Demo.screen == "feet" { await Demo.feet(model) }
                if Demo.screen == "motions" { await Demo.motions(model) }
                if Demo.screen?.hasPrefix("visit-") == true { await Demo.visit(model) }
                if Demo.screen?.hasPrefix("pets-") == true { await Demo.pets(model) }
                if Demo.screen?.hasPrefix("stories-") == true { await Demo.stories(model) }
                if Demo.screen == "everyworld" { await Demo.everyWorld(model) }
                if Demo.screen == "alive" { await Demo.alive(model) }
                if Demo.screen == "stories" { await Demo.stories(model) }
                if Demo.screen == "child" { await Demo.child(model) }
                if Demo.screen?.hasPrefix("lush") == true { await Demo.lush(model) }
            }
        }
        .ignoresSafeArea()
    }
}

/// 截图和测试用的演示模式：启动参数 -demo world|rainbow|board|awake|door|universe|parent|wish|wishrainbow|wishunicorn|wishboard|wishsay|talk|teach|gems|gatequest|gateopen|skyfew|skymany|skyrainbow|skypink|skycastle|tour|gate|relay|motions|alive|stories|child（后七个录像用，child 见 DemoChild.swift）。
/// 每天的惊喜：daygift 门口有颗蛋，dayhatch 蛋打开，dayguest、dayflower、dayletter 另外三种，daydusk 傍晚，daynight 晚上大家睡着。
/// feet 录像用：森林一点没涂，看小动物脚下那一圈闪不闪。
/// reenter 录像用：森林全涂好，去彩虹王国再回来，看加载画面和揭开的那一下。
/// 森林画面：half 涂了一半（一半东西涂好，兔子和一棵树只画了一点）；repaint 录像用，一棵树涂好、重涂，再关掉、打开新画面。
/// 聊天：chats 森林里挨个聊、边说边做动作（假的回答，不联网），再点空地叫小动物过去；rabbitoff 连不上时。
/// 小任务里玩的：feedwhat 它自己说想吃什么，feedwho 听给谁，feed 两样一起听，whojump 看谁在跳（见 DemoPlay.swift）。
/// 开口说：talktap 没开麦克风，chatcall 叫名字，chatchoose 二选一，chatguess 猜包裹。
/// 作品放在临时文件夹，不会碰孩子真正的画；不出声音。
enum Demo {
    static let screen = UserDefaults.standard.string(forKey: "demo")
    /// App 打开的时刻，截图前后要做的事按它算。
    static let began = Date()
    static var isOn: Bool { screen != nil || isTesting }
    /// 云端给实景拍照（DemoLush.swift）。
    static var isShot: Bool { screen?.hasPrefix("lush-") == true }
    /// 云海用不透明的画法拍一张，和半透明的比。
    static var isSolidSea: Bool { lushWords.contains("solid") }
    /// lush-water-rainbow 拆成 water、rainbow：拍什么、拍哪个世界。
    static var lushWords: [String] { isShot ? (screen ?? "").split(separator: "-").dropFirst().map(String.init) : [] }
    /// 启动参数 -lushRaw YES：新画面的颜色不换成 P3，在真机上对比哪种才准。
    static let isLushRaw = UserDefaults.standard.bool(forKey: "lushRaw")
    /// 单元测试时 App 只当宿主，不自动打开 3D 世界（云端的模拟器可能没有 GPU）。
    static var isTesting: Bool { NSClassFromString("XCTestCase") != nil }

    @MainActor
    static func makeModel() -> AppModel {
        _ = began
        // 试覆盖安装：打开模拟器里旧版留下的存档（tools/upgrade-test.sh）
        if screen == "saved" { return AppModel() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("demo-worlds", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return AppModel(store: ArtStore(root: root), book: LanguageBook(file: nil), packs: WorldPack.bundled(drafts: wantsDrafts), progressFile: nil)
    }

    /// visit-farm 录 farm 这个世界（DemoPlay.swift），stories-farm 录它的小故事，pets-farm 凑近看每只动物；everyworld 把所有世界走一遍。
    static var visited: String? {
        for kind in ["visit-", "stories-", "pets-"] { if let screen, screen.hasPrefix(kind) { return String(screen.dropFirst(kind.count)) } }
        return nil
    }

    /// 没定好的世界（world.json 的 draft）只有点名要看时才放进来。
    static var wantsDrafts: Bool { screen?.hasPrefix("toy") == true || visited != nil || UserDefaults.standard.string(forKey: "world") != nil }

    /// 先进哪个世界：加了 -world farm 就是那个；rainbow、gems、wishrainbow、wishunicorn 和 skycastle 去有宝石的彩虹王国。
    /// 云端截图只能传一个名字，所以名字最后写 -世界 也行，例如 lush-home-rainbow。
    @MainActor
    static func firstPack(_ model: AppModel) -> WorldPack? {
        let names = [UserDefaults.standard.string(forKey: "world"), visited] + lushWords.map(Optional.init)
        if let chosen = model.packs.first(where: { names.contains($0.id) }) { return chosen }
        if screen == "shop" { return model.packs.first { $0.shop != nil } }
        if screen == "wear" { return model.packs.first { $0.shop != nil } }
        if screen?.hasPrefix("toy") == true { return model.packs.first { $0.toys != nil } }
        if screen == "movie" || screen == "forget" || screen == "saystars" { return model.packs.first { $0.movie != nil } }
        if screen == "tidy" { return model.packs.first { $0.tidy != nil } }
        if screen == "tale" { return model.packs.first { $0.tale?.cheer != nil } }
        if screen == "seek" { return model.packs.first { $0.tale?.seek != nil } }
        if let screen, screen.hasPrefix("plot-") { return model.packs.first { $0.id == screen.dropFirst(5) } }
        if screen == "skills" { return model.packs.first { $0.tale?.skills != nil } }
        if screen == "feast" { return model.packs.first { $0.feast != nil } }
        if screen == "patrol" { return model.packs.first { $0.patrol != nil } }
        if screen == "welcome" { return model.packs.first { $0.welcome != nil } }
        if screen == "tent" { return model.packs.first { $0.tent != nil } }
        if screen == "doing" { return model.packs.first { $0.doing != nil } }
        if screen == "parade" { return model.packs.first { $0.parade != nil } }
        if screen == "mirror" { return model.packs.first { $0.mirror != nil } }
        if screen == "spring" { return model.packs.first { $0.spring != nil } }
        if screen == "garden" { return model.packs.first { $0.garden != nil } }
        return ["rainbow", "gems", "wishrainbow", "wishunicorn", "skycastle"].contains(screen ?? "") ? model.packs.first { !$0.gems.isEmpty } : model.packs.first { $0.id == "forest" } ?? model.packs.first
    }

    /// 按演示要求摆好画面。
    /// 不依赖 3D 世界的画面，在加载世界之前就打开。
    @MainActor
    static func beforeWorld(_ model: AppModel) {
        switch screen {
        case "universe":
            model.unlockAll()
            model.showUniverse = true
        case "parent":
            model.showParent = true
        case "child", "island":
            DemoLog.setUp(packs: model.packs)
        default:
            break
        }
    }

    @MainActor
    static func afterLaunch(_ model: AppModel) {
        guard let screen, let pack = model.pack,
              let rabbit = pack.elements.first(where: { $0.kind == .actor }) ?? pack.elements.first else { return }
        switch screen {
        case "half":
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                let halfway = [rabbit.id, "tree1"]
                paintAll(model) { !halfway.contains($0) && $1 % 2 == 0 }
                for element in pack.elements where halfway.contains(element.id) {
                    model.open(element)
                    if let engine = model.board?.engine, let region = engine.sheet.inside.sorted().first, let p = engine.sheet.point(in: region) {
                        engine.color = "#5ac8fa"
                        engine.tool = .fill
                        _ = engine.fill(at: p)
                    }
                    model.closeBoard()
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
            }
        case "board":
            Task { @MainActor in
                // 世界先露面再进画板，和真的一样，不然画板后面是加载画面
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                model.open(rabbit)
                if let engine = model.board?.engine { paint(engine) }
            }
        case "creations":
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                model.openCreations(from: .center)
            }
        case "awake":
            model.open(rabbit)
            if let engine = model.board?.engine { paint(engine) }
            model.finishBoard()
        case "door":
            model.refreshDoor()
        case "rainbow":
            // 没涂过的彩虹王国；48 秒后算她用过四种颜色，彩虹亮四道，给第二张截图
            Task { @MainActor in
                while !model.worldVisible || Date().timeIntervalSince(began) < 48 { try? await Task.sleep(nanoseconds: 200_000_000) }
                model.world?.refreshRainbow(colors: ["#ff3b30", "#ffd60a", "#34c759", "#007aff"])
            }
        // 看涂过的天空：几道颜色、叠了很多笔、彩虹、整片粉色，skycastle 是彩虹王国里的几道颜色；打开 48 秒后镜头转到背面、放低，给第二张截图
        case "skyfew", "skymany", "skyrainbow", "skypink", "skycastle":
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                guard let world = model.world, let sky = pack.sky, let sheet = pack.sheet(for: sky) else { return }
                let engine = PaperEngine(artID: sky.id, sheet: sheet)
                paintSky(engine, how: screen)
                guard let image = engine.textureImage() else { return }
                world.wakeNow(sky.id, image: image)
                let rest = max(6, 48 - Date().timeIntervalSince(began))
                try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                world.setCamera(yaw: world.yaw + 2.2, pitch: world.pitch * 0.5, distance: world.distance)
            }
        case "daygift", "dayhatch", "dayguest", "dayflower", "dayletter", "daydusk", "daynight":
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                switch screen {
                case "daydusk": model.days.light.preview = .dusk
                case "daynight": model.days.light.preview = .night
                default:
                    model.days.demo(screen == "dayguest" ? .guest : screen == "dayflower" ? .flower : screen == "dayletter" ? .letter : .egg)
                    guard screen != "daygift", let gift = model.days.store.waiting else { return }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    model.paint(gift)
                    guard let engine = model.board?.engine else { return }
                    paint(engine, colors: ["#5ac8fa", "#ffd60a", "#ff8fa3"], scribble: true)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    model.finishBoard()
                }
            }
        case "chats":
            Demo.chats(model)
        case "gems":
            // 宝石小任务：先凑近看一样东西，再出题，镜头要自己退回来，宝石都看得见。题目一直留着
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                if let near = pack.heroes.first { model.world?.focus(on: near, close: false) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let asks = Ladder.questions(.shape, in: pack, book: model.book, painted: [:])
                if let heart = asks.first(where: { $0.phrase == "heart" }) ?? asks.first { model.demoTask(heart) }
            }
        case "gatequest", "gateopen":
            // gatequest：挑战走到一半，门框上亮着四颗星；gateopen：门打开，光涌出来，一直停着
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                model.world?.showDoor(true)
                if screen == "gatequest" {
                    model.startChallenge()
                    await answer(model, count: 4)
                } else if let world = model.world {
                    world.gate.prepare(8)
                    for k in 0..<8 { world.gate.collect(k, from: world.target) }
                    world.watchDoor()
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    world.gate.open()
                }
            }
        case "talk", "teach", "talktap", "chatcall", "chatchoose", "chatguess":
            // 对小动物说话（假耳朵，3 秒后「听到」Jump）、教小熊：反复演，截图总能拍到
            Demo.talk(model)
        case "feedwhat", "feedwho", "feed", "whojump":
            // 喂食三步、看谁在做动作：反复出题，40 秒一次，截图总能拍到
            Demo.play(model)
        case "animals":
            // 涂色时陪聊、「它会不会」：先慢慢涂兔子，再一只只问
            Demo.animals(model)
        case "shop":
            // 店里的玩法：客人来买、帮忙找被风吹跑的，小动物试穿
            Demo.shop(model)
        case "wear":
            // 试穿：兔子把九件衣服一件件换上
            Demo.wear(model)
        case "toyshow", "toycup", "toybear", "toypuzzle":
            // 玩具房：我带了什么、插笔筒、玩具熊没有玩具、拼图
            Demo.toys(model, String(screen.dropFirst(3)))
        case "toytea":
            // 玩具茶会：和水果宴一样，盘子在野餐垫上
            Demo.feast(model)
        case "draw":
            // 画什么就能玩什么：几种画，吃和坐都演一遍
            Demo.draw(model)
        case "movie", "forget", "saystars":
            // 我的星空电影：挑三样放一段；forget 是帮它记起来
            Demo.movie(model, isMovie: screen == "movie", speaks: screen == "saystars")
        case "tidy":
            // 一起收拾：文具乱飞，找到，听一句放哪里
            Demo.tidy(model)
        case "skills":
            // 本领大集合：点一个动作，会的一起做
            Demo.tale(model, skills: true)
        case let name where name.hasPrefix("plot-"):
            // 有几幕的小故事：plot-farm 录农场那个
            Demo.tale(model)
        case "tale", "seek":
            // 要她帮忙的小故事：tale 是躲起来难过的，seek 是找妈妈
            Demo.tale(model)
        case "feast":
            // 水果宴：盘子盖着露一点，猜是什么，掀开分给大家
            Demo.feast(model)
        case "patrol":
            // 潜水艇巡游：问谁在哪里，灯照过去，说它在做什么
            Demo.patrol(model)
        case "welcome":
            // 迎接客人：敲门、问好、说心情，难过的送样东西，最后跳舞
            Demo.welcome(model)
        case "tent":
            // 帐篷里是谁：钻进去，露出一点，先猜错一次再猜对
            Demo.tent(model)
        case "doing":
            // 它在做什么：一处处点，小动物去玩，再听动作找是谁
            Demo.doing(model)
        case "parade":
            // 彩虹大游行：点气球摊，发气球，走一圈，气球飞上天
            Demo.parade(model)
        case "mirror":
            // 照镜子：点镜子，随便点几处，再数有几个
            Demo.mirror(model)
        case "spring":
            // 颜色喷泉：点喷泉，问什么颜色就喷什么颜色，最后成了彩虹
            Demo.spring(model)
        case "garden":
            // 菜地：画一个长一排，摘一个数一声，小动物来要
            Demo.garden(model)
        case "rabbitoff":
            // 会聊天的兔子连不上时：关着时照旧，打开后它睡一会儿，涂色照常
            Demo.rabbitOff(model)
        case "wishsay":
            // 许愿说整句 "I want an apple!"：先让她会这几个词，停在泡泡亮着的时候（40 秒后它自己走开）
            for word in Food.all.map(\.word) {
                model.book.answered(word, correct: true, firstTry: true, hinted: true, picked: nil, inChallenge: false)
            }
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                while !model.offerWish() { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
        case "wish", "wishrainbow", "wishunicorn", "wishboard":
            // 全涂好，请一只来许愿；wish 再自动画好，拍乌云投下来。wishunicorn 请的是个子最大的那只
            Task { @MainActor in
                while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
                paintAll(model)
                let big = screen == "wishunicorn" ? model.world?.biggestWalker : nil
                while !model.offerWish(only: big) { try? await Task.sleep(nanoseconds: 500_000_000) }
                while !model.wishShown { try? await Task.sleep(nanoseconds: 200_000_000) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                model.acceptWish()
                guard let engine = model.board?.engine else { return }
                paint(engine, colors: ["#ff3b30", "#a2845e", "#34c759"], scribble: false)
                guard screen != "wishboard" else { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                model.finishBoard()
            }
        default:
            break
        }
    }

    /// 录像用：从飞进森林开始一路走完首期流程，每一步停一会儿，看得清。
    @MainActor
    static func tour(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func color(_ id: String) async {
            guard let element = model.pack?.element(id) else { return }
            model.open(element)
            await wait(2.5)
            if let engine = model.board?.engine { await paintSlowly(engine) }
            await wait(2)
            model.finishBoard()
            while model.awakening { await wait(0.3) }  // 唤醒仪式
        }
        while !model.worldVisible { await wait(0.5) }
        await wait(5)                       // 黑白的生命森林
        await color("rabbit")
        await wait(10)                      // 兔子带着画回到草地上走
        await color("tree1")
        await wait(5)
        model.refreshDoor()                 // 守护者之门
        await wait(5)
        model.startChallenge()
        await wait(7)
        model.leaveQuest()
        await wait(2)
        model.unlockAll()
        model.openUniverse()
        await wait(5)
        guard let rainbow = model.packs.first(where: { $0.id == "rainbow" }) else { return }
        model.travel(to: rainbow)
        while model.world?.pack.id != "rainbow" { await wait(0.5) }
        await wait(6)                       // 黑白的彩虹王国
        await color("unicorn")
        await wait(10)                      // 独角兽活了，彩虹按用过的颜色亮起
        model.startChallenge()              // 魔法宝石挑战
        await wait(8)
        model.leaveQuest()
        await wait(2)
        model.showParent = true
        await wait(5)
        model.showParent = false
    }

    /// 答对接下来的几题：等题目念出来再点。
    @MainActor
    static func answer(_ model: AppModel, count: Int) async {
        try? await Task.sleep(nanoseconds: 5_200_000_000)
        for _ in 0..<count {
            guard let world = model.world, let id = model.quest?.current?.targets.sorted().first else { return }
            if let e = world.gemEntity(id) ?? world.entities[id] { model.tapped(e) }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    /// 录像用：主角全涂好 → 门出现 → 挑战 → 开门穿过去 → 新小岛解锁 → 飞进彩虹王国。
    @MainActor
    static func gate(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.3) }
        paintAll(model)
        await wait(4)
        await model.revealDoor()
        await wait(6)
        guard let door = model.world?.doorEntity, let id = model.pack?.id, let next = model.nextWorld(after: id) else { return }
        model.tapped(door)
        await answer(model, count: 10)
        while !model.showUniverse { await wait(0.3) }
        while model.newWorld != nil { await wait(0.3) }
        await wait(5)
        model.travel(to: next)
        while model.world?.pack.id != next.id || !model.worldVisible { await wait(0.3) }
        await wait(12)
    }

    /// 查小预览用：让它依次出现在画面的四个角和上边中间，看哪里画得出来。
    @MainActor
    static func preview(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        for id in ["rabbit", "tree1", "frog"] {
            guard let element = model.pack?.element(id), let world = model.world else { return }
            model.open(element)
            await wait(1.5)
            if let engine = model.board?.engine { paint(engine, scribble: false) }
            await wait(4)
            let own = world.previewSlot, size = world.viewSize
            for p in [(0.08, 0.92), (0.92, 0.92), (0.08, 0.3), (0.5, 0.06)] {
                world.previewSlot = CGRect(x: size.width * p.0 - 60, y: size.height * p.1 - 60, width: 120, height: 120)
                await wait(3)
            }
            world.previewSlot = own
            model.closeBoard()
            await wait(3)
        }
    }

    /// 录像用：跟着接力一个接一个涂，直到主角全都活过来、大家庆祝。
    @MainActor
    static func relay(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        await wait(7)
        let palette = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a", "#ff3b30", "#0a84ff"]
        for k in 0..<10 {
            guard let id = model.world?.invited, let element = model.pack?.element(id) else { break }
            model.open(element)
            await wait(1.8)
            if let engine = model.board?.engine { paint(engine, colors: Array(palette[(k % 8)...] + palette[..<(k % 8)]), scribble: false) }
            await wait(1.2)
            model.finishBoard()
            while model.awakening { await wait(0.2) }
            await wait(k < 3 ? 9 : 6)
        }
        await wait(30)
    }

    /// 录像用：涂几只小动物，看它们从画纸里跳到岛上。
    @MainActor
    static func leap(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        await wait(6)
        for (k, id) in ["rabbit", "cat", "bird", "frog", "fish"].enumerated() {
            guard let element = model.pack?.element(id) else { continue }
            model.open(element)
            await wait(2)
            if let engine = model.board?.engine {
                if k == 0 { await paintSlowly(engine) } else { paint(engine, colors: ["#ff9f0a", "#5ac8fa", "#ff8fa3", "#ffd60a", "#a259e6", "#34c759"], scribble: false) }
            }
            await wait(1.5)
            model.finishBoard()
            await wait(0.5)
            while model.awakening { await wait(0.1) }
            await wait(4)
        }
        await wait(60)
    }

    /// 录像用：把点按、涂色、完成、答对这些小动作各放一遍，约一分钟，查动画有没有漏、顺不顺。
    @MainActor
    static func motions(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func tap(_ id: String) async {
            guard let world = model.world, let entity = world.entities[id] else { return }
            model.tapped(entity, at: world.circle(around: id)?.center)
            await wait(2)
        }
        while !model.worldVisible { await wait(0.5) }
        await wait(5)
        guard let world = model.world, let tree = world.pack.element("tree1") else { return }
        // 天空、草地荡开一圈光，树摇一摇
        model.tappedSky(at: CGPoint(x: world.viewSize.width * 0.3, y: world.viewSize.height * 0.15))
        await wait(2)
        await tap("grass1")
        await tap("tree1")
        // 填色溅起颜色，撤销淡淡退掉
        model.open(tree)
        await wait(2)
        if let engine = model.board?.engine {
            await paintSlowly(engine)
            await wait(1)
            for _ in 0..<2 {
                engine.undo()
                await wait(0.8)
            }
        }
        // 活过来，星星飞进计数；再点它，散开她用过的颜色
        model.finishBoard()
        while model.awakening { await wait(0.2) }
        await wait(6)
        await tap("tree1")
        // 小动物开口：头像、嘴、泡泡、身体一起换；说到一半换另一只；一问一答；说到一半点别的，换回主播
        model.say("I am a rabbit!", symbols: ["heart.fill"], chinese: "我是兔子！", told: "它是兔子！", as: .role("rabbit"))
        await wait(5)
        model.say("Do you want to play with me today?", symbols: ["gift.fill"], as: .role("cat"))
        await wait(1)
        model.say("Hello, my friend!", symbols: ["hand.wave.fill"], as: .role("dog"))
        model.say("Hello, dog!", symbols: ["heart.fill"], as: .role("cat"), interrupts: false)
        await wait(3.2)
        await tap("rabbit")
        await wait(4)
        // 答对一题
        model.demoTask(word: "rabbit")
        await wait(3)
        await tap("rabbit")
        await wait(3)
        model.openUniverse()
        await wait(4)
    }

    /// 录像用：看实景变来变去顺不顺。一棵树第一次涂好、换颜色重涂，再像家长那样关掉、打开新画面。
    @MainActor
    static func repaint(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        guard let world = model.world, let tree = world.pack.element("tree1") else { return }
        paintAll(model) { id, _ in id != tree.id }
        await wait(20)      // 等花草长完
        for colors in [["#34c759", "#8e5a3c"], ["#ff8fa3", "#5ac8fa"]] {
            model.open(tree)
            await wait(2)
            if let engine = model.board?.engine { paint(engine, colors: colors, scribble: false) }
            await wait(1.5)
            model.finishBoard()
            while model.awakening { await wait(0.3) }
            await wait(8)
        }
        for on in [false, true] {
            UserDefaults.standard.set(on, forKey: LushSwitch.key)
            world.refreshLush()
            await wait(15)
        }
    }

    /// 录像用：涂好的森林重新进一次，揭开时就该是实景。
    @MainActor
    static func reenter(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        paintAll(model)
        model.unlockAll()
        await wait(3)
        for id in ["rainbow", "forest"] {
            guard let pack = model.packs.first(where: { $0.id == id }) else { return }
            model.openUniverse()
            await wait(3)
            model.travel(to: pack)
            while model.world?.pack.id != id || !model.worldVisible { await wait(0.3) }
            await wait(5)
        }
        // 都涂好了：拿起画笔，点一棵树，直接接着涂
        model.suggest()
        await wait(3)
        if let tree = model.world?.entities["tree1"] { model.tapped(tree) }
        await wait(4)
        model.closeBoard()
    }

    /// 录像用：一点没涂的森林，先看全景，再凑近兔子、小猫、小狗。每处镜头不动 6 秒，再慢慢转一圈，看脚下闪不闪。
    @MainActor
    static func feet(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        await wait(4)
        guard let world = model.world else { return }
        let home = CameraPose(target: world.target, distance: world.distance, pitch: world.pitch, yaw: world.yaw)
        var poses = [home]
        for id in ["rabbit", "cat", "dog"] {
            guard let at = world.pack.element(id)?.home, at.count == 3 else { continue }
            poses.append(CameraPose(target: SIMD3(Float(at[0]), Float(at[1]) + 0.25, Float(at[2])), distance: 4.5, pitch: -0.45, yaw: home.yaw))
        }
        for pose in poses {
            world.setCamera(yaw: pose.yaw, pitch: pose.pitch, distance: pose.distance, target: pose.target)
            await wait(6)
            let steps = 16 * 30
            for k in 1...steps {
                world.setCamera(yaw: pose.yaw + Float(k) / Float(steps) * 2 * .pi, pitch: pose.pitch, distance: pose.distance, target: pose.target)
                await wait(1.0 / 30)
            }
        }
    }

    /// 录像用：整个世界一下子全涂上颜色、全活过来，镜头慢慢绕岛转，看「涂完以后」的整体样子。
    @MainActor
    static func alive(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        paintAll(model)
        await orbit(model, seconds: 60)
        guard let rainbow = model.packs.first(where: { $0.id == "rainbow" }) else { return }
        model.unlockAll()
        model.travel(to: rainbow)
        while model.world?.pack.id != "rainbow" { await wait(0.5) }
        paintAll(model)
        await orbit(model, seconds: 40)
    }

    /// 录像用：全涂好，四个小故事各演一遍，镜头对着演的地方。
    @MainActor
    static func stories(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.5) }
        paintAll(model)
        guard let world = model.world else { return }
        await wait(6)
        for kind in [StoryPlan.Kind.nap, .water, .hello, .bridge] where world.stories.kinds.contains(kind) {
            while !world.stories.start(kind) { await wait(0.3) }
            while world.stories.isPlaying {
                let stage = world.stories.roles.filter { !$0.isOver }.map { $0.actor.center }
                if !stage.isEmpty {
                    let middle = stage.reduce(SIMD3<Float>.zero, +) / Float(stage.count)
                    let target = world.target + (middle - world.target) * 0.04
                    world.setCamera(yaw: 0.05, pitch: -0.4, distance: kind == .hello ? 11 : 8, target: target)
                }
                await wait(1.0 / 30)
            }
            await wait(1)
        }
    }

    /// 每个元素都涂上随机的鲜艳颜色、画一笔，直接活过来。
    @MainActor
    static func paintAll(_ model: AppModel, where wanted: (String, Int) -> Bool = { _, _ in true }) {
        guard let world = model.world else { return }
        let pack = world.pack
        let palette = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a", "#ff3b30", "#007aff", "#ffb3c7", "#8e5a3c"]
        for (i, element) in pack.elements.enumerated() where wanted(element.id, i) {
            // 画完一个就放掉它的画纸，不然几十张一起占着，录像里的内存虚高
            autoreleasepool { () -> Void in
                guard let sheet = pack.sheet(for: element) else { return }
                let engine = model.store.open(world: pack.id, element: element.id, sheet: sheet)
                paint(engine, colors: backdrop(element.id) ?? palette.shuffled(), scribble: element.kind == .actor)
                guard let image = engine.textureImage() else { return }
                model.store.save(world: pack.id, element: element.id, engine: engine, awake: true, texture: image)
                world.wakeNow(element.id, image: image)
            }
        }
        model.updateCreated()
    }

    /// 像孩子那样涂天空，每次都一样，方便对比。画法和电脑上的对比图 docs/review/sky-clean-colors.png 对应。
    @MainActor
    static func paintSky(_ engine: PaperEngine, how: String) {
        engine.stayInside = false
        func line(_ color: String, _ points: [CGPoint], size: CGFloat = 26) {
            guard let first = points.first else { return }
            engine.tool = .pen
            engine.color = color
            engine.size = size
            engine.begin(at: first)
            for p in points.dropFirst() { engine.move(to: p) }
            engine.end()
        }
        func zigzag(_ color: String, x: CGFloat, y: CGFloat, count: Int) {
            line(color, (0..<count).map { CGPoint(x: x + CGFloat($0) * 30, y: y + ($0 % 2 == 0 ? 0 : 85)) })
        }
        let colors = ["#ff3b30", "#34c759", "#ffd60a", "#a259e6", "#007aff", "#ff8fa3"]
        switch how {
        case "skymany":
            // 40 笔叠在一起，位置打散但是固定
            for i in 0..<40 { zigzag(colors[i % 6], x: 40 + CGFloat(i * 263 % 560), y: 40 + CGFloat(i * 157 % 420), count: 6) }
        case "skyrainbow":
            for (i, color) in ["#ff3b30", "#ff9f0a", "#ffd60a", "#34c759", "#007aff", "#a259e6"].enumerated() {
                line(color, (0...30).map { k in
                    let t = CGFloat.pi * (1 - CGFloat(k) / 30)
                    return CGPoint(x: 400 + cos(t) * 300, y: 440 + CGFloat(i) * 32 - sin(t) * 300)
                }, size: 32)
            }
        case "skypink":
            engine.tool = .fill
            engine.color = "#ff8fa3"
            engine.fill(at: CGPoint(x: 400, y: 300))
        default:
            zigzag(colors[0], x: 50, y: 75, count: 14)
            zigzag(colors[1], x: 250, y: 250, count: 14)
            zigzag(colors[2], x: 100, y: 425, count: 14)
            zigzag(colors[3], x: 450, y: 125, count: 8)
        }
    }

    /// 天空、草地、水这些大块背景：孩子也常涂成接近现实的颜色；随机乱涂会把整个画面涂成一块怪色。
    static func backdrop(_ id: String) -> [String]? {
        let base = id.trimmingCharacters(in: .decimalDigits)
        switch base {
        case "sky": return ["#9fd8ff", "#bfe6ff"]
        case "sea", "cloud_base", "cloud", "cloud_big", "cloud_small": return ["#ffffff", "#f3f8ff"]
        case "grass", "garden", "tuft": return ["#6fd36a", "#9be36b"]
        case "sand": return ["#ffe0a3"]
        case "river", "pond": return ["#4fc3f7", "#7fd8ff"]
        case "mountain": return ["#9fd3a8", "#c5e7c9", "#ffffff"]
        default: return nil
        }
    }

    /// 镜头绕岛转：先在平常的高度转大半圈，再压低、靠近动物慢慢转一段。
    @MainActor
    static func orbit(_ model: AppModel, seconds: Double) async {
        guard let world = model.world else { return }
        let pitch = world.pitch, distance = world.distance, start = world.yaw
        let steps = Int(seconds * 30)
        for k in 0..<steps {
            let t = Float(k) / Float(steps)
            let high = t < 0.6
            // 压低那段不要太近，免得镜头钻进岛边的树里
            let p: Float = high ? pitch : -0.38
            let d: Float = high ? distance * 1.15 : distance * 0.85
            world.setCamera(yaw: start + t * 2 * .pi * 1.2, pitch: p, distance: d)
            try? await Task.sleep(nanoseconds: 33_000_000)
        }
    }

    /// 像孩子一样一块一块地涂，再慢慢画一笔波浪线。
    @MainActor
    static func paintSlowly(_ engine: PaperEngine) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        let colors = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a"]
        for (i, region) in engine.sheet.inside.sorted().prefix(8).enumerated() {
            guard let p = engine.sheet.point(in: region) else { continue }
            engine.color = colors[i % colors.count]
            engine.tool = .fill
            _ = engine.fill(at: p)
            await wait(0.9)
        }
        let f = engine.sheet.frame
        engine.tool = .pen
        engine.color = "#ff3b30"
        engine.size = 12
        engine.stayInside = false
        engine.begin(at: CGPoint(x: f.minX + f.width * 0.2, y: f.midY))
        for k in 1...40 {
            let t = CGFloat(k) / 40
            engine.move(to: CGPoint(x: f.minX + f.width * (0.2 + 0.6 * t), y: f.midY + sin(t * 12) * f.height * 0.08))
            await wait(0.05)
        }
        engine.end()
    }

    /// 给一张纸涂上几种颜色，再画一笔，像孩子画的。
    @MainActor
    static func paint(_ engine: PaperEngine, colors: [String] = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a"],
                      scribble: Bool = true) {
        let points = engine.sheet.points()
        for (i, region) in engine.sheet.inside.sorted().enumerated() {
            guard let p = points[region] else { continue }
            engine.color = colors[i % colors.count]
            engine.tool = .fill
            engine.fill(at: p)
        }
        guard scribble else { return }
        let f = engine.sheet.frame
        engine.tool = .pen
        engine.color = "#ff3b30"
        engine.size = 12
        engine.stayInside = false
        engine.begin(at: CGPoint(x: f.minX + f.width * 0.2, y: f.midY))
        for k in 1...20 {
            let t = CGFloat(k) / 20
            engine.move(to: CGPoint(x: f.minX + f.width * (0.2 + 0.6 * t), y: f.midY + sin(t * 12) * f.height * 0.08))
        }
        engine.end()
    }
}

extension Sheet {
    /// 每一块里的一个点（纸面坐标），一次扫完整张图；重心落在块外面时用块里扫到的中间那个点。
    func points() -> [Int: CGPoint] {
        let w = TracedArt.width
        var sum: [Int: (x: Int, y: Int, n: Int)] = [:]
        for (i, label) in art.labels.enumerated() where label != 0 {
            let s = sum[Int(label)] ?? (0, 0, 0)
            sum[Int(label)] = (s.x + i % w, s.y + i / w, s.n + 1)
        }
        let k = Paper.size.width / CGFloat(w)
        var result: [Int: CGPoint] = [:]
        for (region, s) in sum {
            let cx = s.x / s.n, cy = s.y / s.n
            if Int(art.labels[cy * w + cx]) == region {
                result[region] = CGPoint(x: CGFloat(cx) * k, y: CGFloat(cy) * k)
            } else if let p = point(in: region) {
                result[region] = p
            }
        }
        return result
    }

    /// 一块里面的某个点（纸面坐标），演示和测试用来点它。
    func point(in region: Int) -> CGPoint? {
        let w = TracedArt.width
        var sx = 0, sy = 0, n = 0
        for (i, label) in art.labels.enumerated() where Int(label) == region {
            sx += i % w
            sy += i / w
            n += 1
        }
        guard n > 0 else { return nil }
        // 重心可能落在块外面（例如月牙），那就找块里离重心最近的点
        let k = Paper.size.width / CGFloat(w)
        let cx = sx / n, cy = sy / n
        if Int(art.labels[cy * w + cx]) == region { return CGPoint(x: CGFloat(cx) * k, y: CGFloat(cy) * k) }
        var best = (d: Int.max, x: 0, y: 0)
        for (i, label) in art.labels.enumerated() where Int(label) == region {
            let x = i % w, y = i / w, d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
            if d < best.d { best = (d, x, y) }
        }
        return CGPoint(x: CGFloat(best.x) * k, y: CGFloat(best.y) * k)
    }
}
