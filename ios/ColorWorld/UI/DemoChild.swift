import RealityKit
import SwiftUI

// 验收录像用的「孩子试玩」演示（启动参数 -demo child，见 docs/QUALITY.md「最终交付」）。
// 不直接调函数跳步骤，而是像孩子一样：手指（半透明圆点）移过去点、拖、捏、转、长按，
// 点世界里的东西走 AppModel.tapped，和真的点一样念词、飞镜头、自己进画板。
// App 说的话和提示音不出声，写进 Documents/demo-log.json，云端录完后配音、加字幕。

/// 界面上各个按钮在屏幕上的位置（全局坐标），演示时手指照着去点。只在演示模式里记。
@MainActor
enum DemoFrames {
    static var all: [String: CGRect] = [:]
    static func center(_ key: String) -> CGPoint? { all[key].map { CGPoint(x: $0.midX, y: $0.midY) } }
}

extension View {
    /// 记下这个控件在屏幕上的位置，演示录像的手指要点它。
    @ViewBuilder
    func demoFrame(_ key: String) -> some View {
        if Demo.screen == "child" {
            background(GeometryReader { g in
                Color.clear
                    .onAppear { DemoFrames.all[key] = g.frame(in: .global) }
                    .onChange(of: g.frame(in: .global)) { _, frame in DemoFrames.all[key] = frame }
            })
        } else {
            self
        }
    }
}

extension Notification.Name {
    /// 演示时「点」了画板上的颜色或工具：userInfo 里是 color 或 tool。
    static let demoPick = Notification.Name("ColorWorld.demoPick")
    /// 演示时长按了某个长按按钮：object 是按钮的名字。
    static let demoHold = Notification.Name("ColorWorld.demoHold")
}

/// 屏幕上的手指：一个点是单指，两个点是双指。
@MainActor
final class DemoFinger: ObservableObject {
    static let shared = DemoFinger()
    @Published var dots: [CGPoint] = []
    @Published var down = false
    /// 左上角闪一下的品红方块：录像和事件记录对时间用（成片会剪掉）。
    @Published var sync = false
}

struct FingerOverlay: View {
    @ObservedObject private var finger = DemoFinger.shared

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            // 白色的世界上也看得清：深色半透明的指肚，白边，按下时缩小、变深
            ForEach(finger.dots.indices, id: \.self) { i in
                Circle()
                    .fill(Color(red: 0.2, green: 0.25, blue: 0.4).opacity(finger.down ? 0.55 : 0.32))
                    .overlay(Circle().stroke(Color.white.opacity(0.95), lineWidth: 3))
                    .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1).padding(-2))
                    .shadow(color: .black.opacity(0.3), radius: 6)
                    .frame(width: finger.down ? 48 : 58, height: finger.down ? 48 : 58)
                    .position(x: finger.dots[i].x - origin.x, y: finger.dots[i].y - origin.y)
            }
            if finger.sync {
                // 真正画到屏幕上时才记时间（主线程忙的时候设了也要晚一会儿才显示）
                Rectangle().fill(Color(red: 1, green: 0, blue: 1)).frame(width: 24, height: 24)
                    .position(x: 12 - origin.x, y: 12 - origin.y)
                    .onAppear { DemoLog.sync() }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 演示时 App 说了什么、什么时候换到下一步：写成带时间的记录。
@MainActor
enum DemoLog {
    static var on: Bool { ["child", "animals", "rabbitoff", "shop", "chats", "garden", "spring", "mirror", "parade", "wear", "doing", "tent", "welcome", "patrol", "feast", "tale", "seek", "tidy", "toyshow", "toycup", "toybear", "toypuzzle", "toytea", "movie", "forget", "saystars", "skills", "draw", "island"].contains(Demo.screen ?? "") || Demo.screen?.hasPrefix("plot-") == true || Demo.isPromo || Demo.screen?.hasPrefix("pets-") == true }
    private static var events: [[String: Any]] = []
    /// 英文词 → 中文名，从内容包里来。
    private static var names: [String: String] = [:]
    private static var animals: Set<String> = []
    private static let colors = ["red": "红色", "orange": "橙色", "yellow": "黄色", "green": "绿色", "blue": "蓝色",
                                 "purple": "紫色", "pink": "粉色", "brown": "棕色", "black": "黑色", "white": "白色"]
    private static let shapes = ["star": "星星", "heart": "爱心", "circle": "圆", "square": "方块", "triangle": "三角形"]
    private static let sentences = [
        "You did it! A new world is waiting!": "你做到了！新的世界在等你！",
        "Let's play more, and try again later!": "再玩一会儿，等一下再来试试！",
        "Hmm!": "嗯？",
        "Forest of Life!": "生命森林！",
        "Rainbow Kingdom!": "彩虹王国！",
    ]
    private static var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("demo-log.json")
    }

    static func setUp(packs: [WorldPack]) {
        for pack in packs {
            for e in pack.elements {
                if let w = e.spoken, names[w] == nil { names[w] = e.name }
                if e.kind == .actor, let w = e.spoken { animals.insert(w) }
            }
        }
        try? FileManager.default.removeItem(at: file)
    }

    static func step(_ title: String) { add(["kind": "step", "text": title]) }

    static func say(_ text: String, by who: Speaker = .host) {
        var event: [String: Any] = ["kind": "say", "text": text, "who": who.role ?? "host"]
        if let zh = translate(text) { event["zh"] = zh }
        add(event)
    }

    static func sound(_ name: String) { add(["kind": "sound", "text": name]) }

    static func sync() { add(["kind": "sync", "text": "sync"]) }

    private static func add(_ event: [String: Any]) {
        var e = event
        e["at"] = Date().timeIntervalSince1970
        events.append(e)
        if let data = try? JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted]) {
            try? data.write(to: file)
        }
    }

    private static func zh(_ word: String) -> String {
        if let n = names[word] { return n }
        // 宝石：big blue star → 大的蓝色星星
        let parts = word.split(separator: " ").map(String.init)
        if parts.count == 3, let c = colors[parts[1]], let s = shapes[parts[2]] {
            return (parts[0] == "big" ? "大的" : "小的") + c + s
        }
        return word
    }

    /// 把 App 说的英文翻成中文意思，放在字幕的第二行。
    static func translate(_ text: String) -> String? {
        if let s = sentences[text] { return s }
        if text.unicodeScalars.contains(where: { $0.value >= 0x4E00 }) { return nil } // 本来就是中文
        func between(_ a: String, _ b: String) -> String? {
            guard text.hasPrefix(a), text.hasSuffix(b), text.count > a.count + b.count else { return nil }
            return String(text.dropFirst(a.count).dropLast(b.count))
        }
        if let w = between("Yes! The ", "!") { return "对了！是\(zh(w))！" }
        if let w = between("That's an ", "!") ?? between("That's a ", "!") { return "那是\(zh(w))！" }
        if let w = between("Where is the ", "?") { return "\(zh(w))在哪里？" }
        if let w = between("Find the ", ".") { return "找到\(zh(w))。" }
        if let rest = between("An ", "!") ?? between("A ", "!") {
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            if parts.count == 2, let c = colors[parts[0]] {
                return (animals.contains(parts[1]) ? "一只" : "一个") + "\(c)的\(zh(parts[1]))！"
            }
        }
        if let w = between("", "!") { return "\(zh(w.lowercased()))！" }
        if let c = colors[text] { return c }
        return nil
    }
}

@MainActor
extension Demo {
    // MARK: 孩子试玩

    private static var finger: DemoFinger { DemoFinger.shared }

    private static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    private static var screenSize: CGSize { DemoFrames.all["root"]?.size ?? CGSize(width: 1180, height: 820) }

    /// 手指移到一个地方（看得见地滑过去）。
    private static func move(to p: CGPoint, _ seconds: Double = 0.6) async {
        withAnimation(.easeInOut(duration: seconds)) { finger.dots = [p] }
        await wait(seconds + 0.05)
    }

    /// 手指按下去再抬起来。
    private static func press(_ seconds: Double = 0.15) async {
        withAnimation(.easeOut(duration: 0.08)) { finger.down = true }
        await wait(seconds)
        withAnimation(.easeOut(duration: 0.1)) { finger.down = false }
    }

    private static func tap(_ key: String, then action: () -> Void) async {
        guard let p = DemoFrames.center(key) else { action(); return }
        await move(to: p)
        await press()
        action()
    }

    /// 世界里一个东西在屏幕上的位置；在镜头后面或出了屏幕就贴到边上。
    private static func point(of entity: Entity, in world: World3D) -> CGPoint {
        let s = screenSize
        let p = world.screenPoint(of: entity, in: s) ?? CGPoint(x: s.width / 2, y: s.height / 2)
        return CGPoint(x: min(max(p.x, 40), s.width - 40), y: min(max(p.y, 40), s.height - 40))
    }

    /// 要点的东西在屏幕边上或外面：先拖一拖镜头把它找出来（孩子也是这样）。
    private static func bringIntoView(_ entity: Entity, _ model: AppModel) async {
        for _ in 0..<3 {
            guard let world = model.world else { return }
            let s = screenSize
            let raw = world.screenPoint(of: entity, in: s)
            if let p = raw, p.x > s.width * 0.15, p.x < s.width * 0.85, p.y > s.height * 0.18, p.y < s.height * 0.85 { return }
            let p = raw ?? CGPoint(x: s.width * 1.2, y: s.height / 2)
            let dx = min(max(s.width / 2 - p.x, -420), 420), dy = min(max(s.height * 0.55 - p.y, -300), 300)
            await drag(model, dx: dx, dy: dy, seconds: 1.0)
            await wait(0.4)
        }
    }

    /// 点世界里的一个元素（和孩子真的点一样，走 tapped）。
    private static func tapWorld(_ id: String, _ model: AppModel) async {
        guard let world = model.world, let entity = world.entities[id] else { return }
        await bringIntoView(entity, model)
        await move(to: point(of: entity, in: world), 0.8)
        await press()
        model.tapped(entity)
        // 不是主角的东西先冒小画笔，再点它一下
        await wait(0.6)
        if model.pen != nil { await tap("pen") { model.usePen() } }
    }

    private static func tapEntity(_ entity: Entity, _ model: AppModel) async {
        guard let world = model.world else { return }
        await bringIntoView(entity, model)
        await move(to: point(of: entity, in: world), 0.8)
        await press()
        model.tapped(entity)
    }

    /// 单指拖动看看四周。
    private static func drag(_ model: AppModel, dx: CGFloat, dy: CGFloat, seconds: Double = 1.4) async {
        guard let world = model.world else { return }
        let s = screenSize
        let start = CGPoint(x: s.width * 0.5 - dx / 2, y: s.height * 0.6 - dy / 2)
        await move(to: start)
        withAnimation(.easeOut(duration: 0.08)) { finger.down = true }
        let steps = Int(seconds * 30)
        for k in 1...steps {
            finger.dots = [CGPoint(x: start.x + dx * CGFloat(k) / CGFloat(steps), y: start.y + dy * CGFloat(k) / CGFloat(steps))]
            world.pan(dx: Float(dx) / Float(steps), dy: Float(dy) / Float(steps))
            await wait(1.0 / 30)
        }
        withAnimation(.easeOut(duration: 0.1)) { finger.down = false }
    }

    /// 双指捏合（factor > 1 拉近）或旋转。
    private static func twoFingers(_ model: AppModel, zoom: Float = 1, turn: Float = 0, seconds: Double = 1.2) async {
        guard let world = model.world else { return }
        let s = screenSize
        let c = CGPoint(x: s.width * 0.5, y: s.height * 0.55)
        let r0: CGFloat = 90, r1 = r0 * CGFloat(zoom)
        func dots(_ t: CGFloat) -> [CGPoint] {
            let r = r0 + (r1 - r0) * t, a = CGFloat(turn) * t - 0.6
            return [CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r), CGPoint(x: c.x - cos(a) * r, y: c.y - sin(a) * r)]
        }
        withAnimation(.easeInOut(duration: 0.5)) { finger.dots = dots(0) }
        await wait(0.55)
        withAnimation(.easeOut(duration: 0.08)) { finger.down = true }
        let steps = Int(seconds * 30)
        for k in 1...steps {
            finger.dots = dots(CGFloat(k) / CGFloat(steps))
            if zoom != 1 { world.zoom(by: pow(zoom, 1 / Float(steps))) }
            if turn != 0 { world.turn(by: -turn / Float(steps)) }
            await wait(1.0 / 30)
        }
        withAnimation(.easeOut(duration: 0.1)) { finger.down = false }
        await wait(0.2)
    }

    /// 画板上「点」一个颜色或工具（和真的点按钮一样：选中、念颜色）。
    private static func pick(color: String? = nil, tool: Tool? = nil) async {
        let key = color.map { "color:\($0)" } ?? "tool:\(tool?.rawValue ?? "")"
        var info: [String: String] = [:]
        if let color { info["color"] = color }
        if let tool { info["tool"] = tool.rawValue }
        await tap(key) { NotificationCenter.default.post(name: .demoPick, object: nil, userInfo: info) }
        await wait(0.5)
    }

    /// 纸面坐标 → 屏幕坐标。
    private static func onScreen(_ p: CGPoint) -> CGPoint {
        guard let paper = DemoFrames.all["paper"] else { return p }
        let k = paper.width / Paper.size.width
        return CGPoint(x: paper.minX + p.x * k, y: paper.minY + p.y * k)
    }

    /// 在画板上涂：一块块填色（中间换颜色），再用画笔慢慢画一笔。
    private static func color(_ model: AppModel, fills: [String], stroke: String?, maxRegions: Int = 7) async {
        while model.board == nil { await wait(0.2) }
        await wait(1.2)
        guard let engine = model.board?.engine else { return }
        let points = engine.sheet.points()
        // 先涂大块，像孩子一样
        let regions = engine.sheet.inside.sorted { a, b in
            (points[a]?.y ?? 0) < (points[b]?.y ?? 0)
        }.prefix(maxRegions)
        await pick(tool: .fill)
        var current: String?
        for (i, region) in regions.enumerated() {
            guard let p = points[region] else { continue }
            let c = fills[i % fills.count]
            if c != current {
                await pick(color: c)
                current = c
            }
            await move(to: onScreen(p), 0.55)
            await press(0.12)
            _ = engine.fill(at: p)
            await wait(0.6)
        }
        if let stroke {
            await pick(tool: .pen)
            await pick(color: stroke)
            let f = engine.sheet.frame
            let start = CGPoint(x: f.minX + f.width * 0.25, y: f.midY)
            await move(to: onScreen(start), 0.5)
            withAnimation(.easeOut(duration: 0.08)) { finger.down = true }
            engine.begin(at: start)
            for k in 1...45 {
                let t = CGFloat(k) / 45
                let p = CGPoint(x: f.minX + f.width * (0.25 + 0.5 * t), y: f.midY + sin(t * 12) * f.height * 0.07)
                finger.dots = [onScreen(p)]
                engine.move(to: p)
                await wait(0.04)
            }
            engine.end()
            withAnimation(.easeOut(duration: 0.1)) { finger.down = false }
            await wait(0.8)
        }
        // 看一眼旁边转着的小模型
        if let preview = DemoFrames.all["color:#ff3b30"] {
            await move(to: CGPoint(x: preview.midX + 40, y: preview.minY - 90), 0.7)
            await wait(1.2)
        }
        await tap("done") { model.finishBoard() }
        await wait(0.5)
        while model.awakening { await wait(0.2) }
    }

    /// 回答挑战里的一题：找到对的东西点它（mistake 为真时先点错一个）。
    private static func answer(_ model: AppModel, mistake: Bool) async {
        guard let world = model.world, let q = model.quest, let current = q.current else { return }
        if mistake, let wrong = world.pack.elements.first(where: { $0.spoken != nil && !current.targets.contains($0.id) && $0.kind == .actor }),
           let e = world.entities[wrong.id] {
            await tapEntity(e, model)
            await wait(3.2)
        }
        guard let id = current.targets.sorted().first else { return }
        if id.hasPrefix("gem:"), let gem = world.gemEntity(id) {
            await tapEntity(gem, model)
        } else if let e = world.entities[id] {
            await tapEntity(e, model)
        }
        await wait(2.6)
    }

    /// 左上角闪 0.6 秒小品红方块（显示时记一条 sync），后期按它把配音字幕和画面对齐，成片里再抹掉。
    /// 要在 App 空闲的时候闪，主线程忙时显示会晚。
    private static func syncFlash() async {
        finger.sync = true
        await wait(0.6)
        finger.sync = false
        await wait(0.3)
    }

    @MainActor
    static func child(_ model: AppModel) async {
        DemoLog.step("第一次打开")
        while !model.worldVisible { await wait(0.3) }
        await wait(1.5)
        await syncFlash()
        await wait(0.5)

        // 黑白的森林：看看四周，找到小兔子
        DemoLog.step("找到小兔子")
        await drag(model, dx: 160, dy: 30)
        await wait(0.8)
        await twoFingers(model, zoom: 1.15)
        await wait(0.6)
        await twoFingers(model, turn: 0.3)
        await wait(1.2)
        await tapWorld("rabbit", model)          // "Rabbit!"，停一下自己进画板

        DemoLog.step("涂色画板")
        await color(model, fills: ["#ff8fa3", "#5ac8fa", "#ff9f0a", "#a259e6", "#ffd60a"], stroke: "#ff3b30")
        DemoLog.step("唤醒仪式")
        await wait(5)

        // 再涂几样
        DemoLog.step("再涂几样")
        await tapWorld("tree1", model)
        await color(model, fills: ["#34c759", "#a2845e", "#ff3b30"], stroke: nil, maxRegions: 4)
        await wait(3)
        await tapWorld("cat", model)
        await color(model, fills: ["#0a84ff", "#ffd60a", "#ff8fa3"], stroke: "#a259e6")
        await wait(4)

        // 世界里冒出一个小任务，先点错一次
        DemoLog.step("小任务")
        model.world?.overview(around: nil)
        await wait(1.5)
        model.demoTask(word: "bird")             // "Where is the bird?"
        await wait(3)
        if let duck = model.world?.entities["duck"] { await tapEntity(duck, model) }   // "That's a duck!"
        await wait(3.5)
        if let bird = model.world?.entities["bird"] { await tapEntity(bird, model) }   // "Yes! The bird!"
        await wait(3)

        // 长按已经涂过的兔子 1 秒，接着画
        DemoLog.step("长按重画")
        if let world = model.world, let rabbit = world.entities["rabbit"] {
            await move(to: point(of: rabbit, in: world), 0.8)
            await press(1.1)
            model.longPressed(rabbit)
        }
        await color(model, fills: ["#ff8fa3"], stroke: "#ffd60a", maxRegions: 0)
        await wait(3)

        // 守护者之门出现，点它开始挑战
        DemoLog.step("守护者之门")
        model.refreshDoor()
        model.world?.overview(around: nil)
        await wait(3)
        if let door = model.world?.doorEntity { await tapEntity(door, model) }
        DemoLog.step("守护者挑战")
        await wait(2.5)
        var n = 0
        while let q = model.quest, q.kind == .challenge, !q.isOver {
            await answer(model, mistake: n == 3)
            n += 1
            if n > 14 { break }
        }

        // 通过以后：我的宇宙里新星球亮起来，飞去彩虹王国
        while !model.showUniverse { await wait(0.3) }
        DemoLog.step("我的宇宙")
        await wait(3)
        if let rainbow = model.packs.first(where: { $0.id == "rainbow" }) {
            model.progress.unlock(rainbow.id)      // 门先开的是最靠前的那个，后面这段要用彩虹王国的宝石
            await tap("planet:\(rainbow.level)") { model.travel(to: rainbow) }
        }
        while model.world?.pack.id != "rainbow" || !model.worldVisible { await wait(0.3) }
        DemoLog.step("彩虹王国")
        await wait(2.5)
        await drag(model, dx: 140, dy: 0)
        await wait(1)
        await tapWorld("unicorn", model)
        await color(model, fills: ["#ff8fa3", "#a259e6", "#5ac8fa", "#ffd60a", "#34c759"], stroke: "#ff3b30")
        await wait(5)
        await tapWorld("balloon_big1", model)
        await color(model, fills: ["#ff3b30", "#ff9f0a", "#0a84ff"], stroke: nil, maxRegions: 5)
        await wait(4)

        // 彩虹的门：答几题再回到世界
        DemoLog.step("彩虹的门")
        model.refreshDoor()
        model.world?.overview(around: nil)
        await wait(2.5)
        if let door = model.world?.doorEntity { await tapEntity(door, model) }
        await wait(2.5)
        for _ in 0..<4 {
            guard model.quest != nil else { break }
            await answer(model, mistake: false)
        }
        await tap("quest-back") { model.leaveQuest() }
        await wait(1.5)
        await syncFlash()
        await wait(0.5)

        // 家长长按小锁 2 秒，看成长报告
        DemoLog.step("家长中心")
        if let p = DemoFrames.center("lock") {
            await move(to: p, 0.8)
            withAnimation(.easeOut(duration: 0.08)) { finger.down = true }
            NotificationCenter.default.post(name: .demoHold, object: "家长区，长按两秒")
            await wait(2.1)
            withAnimation(.easeOut(duration: 0.1)) { finger.down = false }
        }
        withAnimation { finger.dots = [] }
        await wait(8)
        DemoLog.step("完")
    }
}
