import SwiftUI

@main
struct ColorWorldApp: App {
    @StateObject private var model = Demo.isOn ? Demo.makeModel() : AppModel()

    init() { UndoHistory.clearFiles() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width / 1194, geo.size.height / 834)
            ZStack {
                Color.hex("#f7f1e3").ignoresSafeArea()
                if let world = model.world {
                    WorldView(world: world, onTap: { model.tapped($0) }, onLongPress: { model.longPressed($0) })
                        .ignoresSafeArea()
                } else if let error = model.loadError {
                    Text(error).font(.title3).foregroundStyle(.secondary)
                }
                // 世界还没画出第一帧时盖着加载画面，不露出空白的米色底
                if model.loadError == nil, !model.worldVisible {
                    LoadingView().ignoresSafeArea().transition(.opacity)
                }
                if model.world != nil, model.quest == nil, model.board == nil {
                    WorldControls()
                }
                if let quest = model.quest {
                    QuestOverlay(quest: quest)
                }
                if model.awakening {
                    // 唤醒仪式时点任何地方都跳过
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                        .onTapGesture { model.skipAwakening() }
                }
                if let board = model.board {
                    BoardView(board: board)
                        .id(board.id)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if let burst = model.sparkles {
                    SparkleBurst().id(burst).allowsHitTesting(false)
                }
                if model.showUniverse {
                    UniverseView(progress: model.progress).transition(.opacity)
                }
                if model.playingIntro {
                    IntroView().transition(.opacity)
                }
                if model.resting {
                    RestOverlay().transition(.opacity)
                }
                if Demo.screen == "child" {
                    FingerOverlay()
                }
            }
            .demoFrame("root")
            .sheet(isPresented: $model.showParent) {
                ParentView(book: model.book, progress: model.progress)
                    .presentationSizing(.page)
                    .preferredColorScheme(model.appearance == "light" ? .light : model.appearance == "dark" ? .dark : nil)
            }
            .environment(\.unit, u)
            .task {
                guard !Demo.isTesting else { return }
                Demo.beforeWorld(model)
                if model.world == nil, let first = model.packs.first { await model.enter(first) }
                Demo.afterLaunch(model)
                if Demo.screen == "tour" { await Demo.tour(model) }
                if Demo.screen == "alive" { await Demo.alive(model) }
                if Demo.screen == "child" { await Demo.child(model) }
            }
        }
        .ignoresSafeArea()
    }
}

/// 世界上的按钮：左上「我的宇宙」，右上家长区（长按 2 秒），左下世界创造进度环。不操作时很淡，不抢画面。
struct WorldControls: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u

    var body: some View {
        VStack {
            HStack {
                RoundButton(name: "我的宇宙", symbol: "sparkles") { withAnimation { model.showUniverse = true } }
                Spacer()
                HoldButton(name: "家长区，长按两秒", action: { model.showParent = true }) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 20 * u, weight: .bold))
                        .foregroundStyle(Style.ink.opacity(0.7))
                        .frame(width: Style.secondary * u, height: Style.secondary * u)
                        .glass(Circle())
                }
                .demoFrame("lock")
            }
            Spacer()
            HStack {
                CreationRing(value: model.created)
                Spacer()
            }
        }
        .padding(Style.margin * u)
        .opacity(0.85)
    }
}

/// 任务和挑战时浮在世界上的东西：再听一遍、挑战进度（只显示走到哪，不显示对错）、离开。
struct QuestOverlay: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var quest: Quest

    var body: some View {
        VStack {
            HStack {
                if quest.kind == .challenge {
                    RoundButton(name: "回到世界", symbol: "chevron.backward", action: model.leaveQuest)
                        .demoFrame("quest-back")
                }
                Spacer()
                if quest.kind == .challenge {
                    HStack(spacing: 8 * u) {
                        ForEach(0..<quest.questions.count, id: \.self) { i in
                            Circle()
                                .fill(i < quest.index ? Style.accent : Color.white.opacity(0.6))
                                .frame(width: 16 * u, height: 16 * u)
                        }
                    }
                    .padding(14 * u)
                    .glass(Capsule())
                }
                Spacer()
                Color.clear.frame(width: Style.secondary * u, height: 1)
            }
            Spacer()
            PressButton(name: "再听一遍", action: model.ask) {
                Image(systemName: "ear.fill")
                    .font(.system(size: 30 * u, weight: .bold))
                    .foregroundStyle(Style.ink)
                    .frame(width: Style.primary * u, height: Style.primary * u)
                    .glass(Circle())
            }
        }
        .padding(Style.margin * u)
        .transition(.opacity)
    }
}

/// 截图和测试用的演示模式：启动参数 -demo world|board|awake|door|universe|parent|tour|alive|child（后三个录像用，child 见 DemoChild.swift）。
/// 作品放在临时文件夹，不会碰孩子真正的画；不出声音。
enum Demo {
    static let screen = UserDefaults.standard.string(forKey: "demo")
    static var isOn: Bool { screen != nil || isTesting }
    /// 单元测试时 App 只当宿主，不自动打开 3D 世界（云端的模拟器可能没有 GPU）。
    static var isTesting: Bool { NSClassFromString("XCTestCase") != nil }

    @MainActor
    static func makeModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("demo-worlds", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return AppModel(store: ArtStore(root: root), book: LanguageBook(file: nil), packs: WorldPack.bundled(), progressFile: nil)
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
        case "tour":
            model.playingIntro = true
        case "child":
            DemoLog.setUp(packs: model.packs)
            model.playingIntro = true
        default:
            break
        }
    }

    @MainActor
    static func afterLaunch(_ model: AppModel) {
        guard let screen, let pack = model.pack,
              let rabbit = pack.elements.first(where: { $0.kind == .actor }) ?? pack.elements.first else { return }
        switch screen {
        case "board":
            model.open(rabbit)
            if let engine = model.board?.engine { paint(engine) }
        case "awake":
            model.open(rabbit)
            if let engine = model.board?.engine { paint(engine) }
            model.finishBoard()
        case "door":
            model.refreshDoor()
        default:
            break
        }
    }

    /// 录像用：从星空开场一路走完首期流程，每一步停一会儿，看得清。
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
        while model.playingIntro { await wait(0.5) }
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
        withAnimation { model.showUniverse = true }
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

    /// 每个元素都涂上随机的鲜艳颜色、画一笔，直接活过来。
    @MainActor
    static func paintAll(_ model: AppModel) {
        guard let world = model.world else { return }
        let pack = world.pack
        let palette = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a", "#ff3b30", "#007aff", "#ffb3c7", "#8e5a3c"]
        for element in pack.elements {
            guard let sheet = pack.sheet(for: element) else { continue }
            let engine = model.store.open(world: pack.id, element: element.id, sheet: sheet)
            paint(engine, colors: backdrop(element.id) ?? palette.shuffled(), scribble: element.kind == .actor)
            guard let image = engine.textureImage() else { continue }
            model.store.save(world: pack.id, element: element.id, engine: engine, awake: true, texture: image)
            world.wakeNow(element.id, image: image)
        }
        model.updateCreated()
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
