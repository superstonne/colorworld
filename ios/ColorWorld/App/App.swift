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
                if let scene = model.scene {
                    WorldView(scene: scene).ignoresSafeArea()
                } else {
                    Color.hex("#f7f1e3").ignoresSafeArea()
                }
                if let board = model.board {
                    BoardView(board: board)
                        .id(board.id)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .environment(\.unit, u)
            .onAppear {
                if model.scene == nil, let first = model.packs.first { model.enter(first, viewSize: geo.size) }
                Demo.afterLaunch(model)
            }
        }
        .ignoresSafeArea()
    }
}

/// 截图和测试用的演示模式：启动参数 -demo world|board|awake。
/// 作品放在临时文件夹，不会碰孩子真正的画；不出声音。
enum Demo {
    static let screen = UserDefaults.standard.string(forKey: "demo")
    static var isOn: Bool { screen != nil || NSClassFromString("XCTestCase") != nil }

    @MainActor
    static func makeModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("demo-worlds", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return AppModel(store: ArtStore(root: root))
    }

    /// 按演示要求摆好画面。
    @MainActor
    static func afterLaunch(_ model: AppModel) {
        guard let screen, let pack = model.pack, let rabbit = pack.elements.first(where: { $0.kind == .actor }) else { return }
        switch screen {
        case "board":
            model.open(rabbit)
            if let engine = model.board?.engine { paint(engine) }
        case "awake":
            model.open(rabbit)
            if let engine = model.board?.engine { paint(engine) }
            model.finishBoard()
        default:
            break
        }
    }

    /// 给一张纸涂上几种颜色，再画一笔，像孩子画的。
    @MainActor
    static func paint(_ engine: PaperEngine) {
        let colors = ["#ff8fa3", "#5ac8fa", "#ffd60a", "#a259e6", "#34c759", "#ff9f0a"]
        for (i, region) in engine.sheet.inside.sorted().enumerated() {
            guard let p = engine.sheet.point(in: region) else { continue }
            engine.color = colors[i % colors.count]
            engine.tool = .fill
            engine.fill(at: p)
        }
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
