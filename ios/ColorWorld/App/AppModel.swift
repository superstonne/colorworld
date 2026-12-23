import Metal
import RealityKit
import SwiftUI

/// 整个 App 的状态：当前世界、正在画的元素、语言任务和挑战、设置、声音。
@MainActor
final class AppModel: ObservableObject {
    let store: ArtStore
    let book: LanguageBook
    let progress: ProgressStore
    let voice = Voice()
    let sound = Sound()
    let packs: [WorldPack]

    @Published private(set) var world: World3D?
    @Published private(set) var loadError: String?
    /// 当前世界已经画出第一帧（之前盖着加载画面）。
    @Published private(set) var worldVisible = false
    /// 正在画的元素。
    @Published private(set) var board: Board?
    /// 正在进行的语言任务或守护者挑战。
    @Published private(set) var quest: Quest?
    // 家长区的设置，存在 UserDefaults
    @Published var stayInside = UserDefaults.standard.object(forKey: "stayInside") as? Bool ?? true {
        didSet { UserDefaults.standard.set(stayInside, forKey: "stayInside") }
    }
    @Published var soundOn = UserDefaults.standard.object(forKey: "soundOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundOn, forKey: "soundOn"); sound.enabled = soundOn }
    }
    @Published var voiceOn = UserDefaults.standard.object(forKey: "voiceOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceOn, forKey: "voiceOn"); voice.enabled = voiceOn }
    }
    /// 休息提醒：0 是关，否则是分钟。
    @Published var restMinutes = UserDefaults.standard.integer(forKey: "restMinutes") {
        didSet { UserDefaults.standard.set(restMinutes, forKey: "restMinutes"); playedSeconds = 0 }
    }
    /// 到时间了，画面被盖住，等家长长按小锁。
    @Published private(set) var resting = false
    /// 家长中心的外观：auto / light / dark。
    @Published var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "auto" {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance") }
    }
    /// 这个世界里活过来的东西占多少（0–1），角落的进度环用。
    @Published private(set) var created: Double = 0
    /// 唤醒仪式正在放（约 3 秒），点屏幕任何地方跳过。
    @Published private(set) var awakening = false
    /// 画板化成光点的那一下。
    @Published private(set) var sparkles: UUID?
    @Published var showParent = false
    @Published var showUniverse = false
    /// 我的创作（孩子涂过的东西，按世界分组）。
    @Published var showCreations = false
    /// 引导角色气泡里正在说的那句英语；几秒后自己收起。
    @Published private(set) var speech: String?
    private var speechTimer: Task<Void, Never>?
    /// 第一次打开的星空进场正在放。
    @Published var playingIntro = false
    private var playedSeconds = 0
    private var restTimer: Task<Void, Never>?

    struct Board: Identifiable {
        let element: WorldPack.Element
        let engine: PaperEngine
        var id: String { element.id }
    }

    /// 刚点到的东西，外面亮一圈金光。
    @Published private(set) var lit: Lit?
    /// 点了大块背景（草地、天空……）后冒出来的小画笔，点它才进画板。
    @Published private(set) var pen: Pen?
    private var penTimer: Task<Void, Never>?
    private var litTimer: Task<Void, Never>?

    struct Lit: Identifiable {
        let id = UUID()
        let element: String
        let at = Date()
        /// 光圈亮多久（秒）。
        static let seconds = 1.5
    }

    struct Pen: Identifiable {
        let id = UUID()
        let element: WorldPack.Element
        /// 手指点的位置（画面上的点）。
        let point: CGPoint
        static let seconds = 4.0
    }

    /// 刚被点过一次的元素；再点一次进入画板。
    private var focused: (id: String, at: Date)?
    private var autoOpen: Task<Void, Never>?
    private var taskTimer: Task<Void, Never>?
    private var tasksThisSession = 0
    private var taskVariant = 0
    /// 一次游玩里显性任务不超过 3 个（SPEC 5.5）。
    static let tasksPerSession = 3

    /// 孩子真正用的：作品、词汇和进度都存在 Documents 里。
    convenience init() {
        self.init(store: ArtStore(), book: LanguageBook(file: LanguageBook.defaultFile),
                  packs: WorldPack.bundled(), progressFile: ProgressStore.defaultFile)
    }

    init(store: ArtStore, book: LanguageBook, packs: [WorldPack], progressFile: URL?) {
        self.store = store
        self.book = book
        self.packs = packs
        progress = ProgressStore(file: progressFile, first: packs.first?.id)
        sound.enabled = soundOn
        voice.enabled = voiceOn
        playingIntro = !progress.progress.sawIntro && !Demo.isOn
        startRestTimer()
        voice.onSay = { [weak self] text in self?.show(speech: text) }
    }

    /// 引导角色的气泡：显示这句话，5 秒后收起（任务进行中的题目一直显示在任务气泡里）。
    func show(speech text: String) {
        speechTimer?.cancel()
        withAnimation(.easeOut(duration: 0.25)) { speech = text }
        speechTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeIn(duration: 0.4)) { self.speech = nil }
        }
    }

    /// 气泡里要高亮的词：这个世界教的词和颜色词。
    var keywords: Set<String> {
        var words = Set(PaintColor.all.compactMap { $0.en?.lowercased() })
        for e in pack?.elements ?? [] { if let w = e.spoken { words.insert(w.lowercased()) } }
        words.insert("color")
        return words
    }

    /// 这个世界里涂过（活过来）的有几个、一共几个，右上角星星计数用。
    var paintedCount: (done: Int, total: Int) {
        guard let pack else { return (0, 0) }
        let done = pack.elements.filter { store.art(world: pack.id, element: $0.id)?.isAwake == true }.count
        return (done, pack.elements.count)
    }

    /// 右下角的画笔按钮：挑一个还没涂的东西（先挑角色），镜头飞过去、念名字，然后自己进画板。
    func suggest() {
        guard board == nil, quest == nil, !awakening, let world else { return }
        let pack = world.pack
        let blank = pack.elements.filter { store.art(world: pack.id, element: $0.id)?.isAwake != true && pack.sheet(for: $0) != nil }
        guard let element = blank.first(where: { $0.kind == .actor }) ?? blank.first(where: { $0.word != nil }) ?? blank.first else { return }
        autoOpen?.cancel()
        hidePen()
        if let word = element.spoken { voice.say(word.capitalizedFirst + "!") }
        if !element.isBackdrop { light(element, in: world) }
        world.focus(on: element, close: false)
        autoOpen = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.open(element)
        }
    }

    /// 从「我的创作」点一件作品：去它所在的世界，镜头飞过去，它开心地动一下。
    func visit(world id: String, element elementID: String) {
        withAnimation { showCreations = false; showUniverse = false }
        guard let target = packs.first(where: { $0.id == id }) else { return }
        Task { [weak self] in
            guard let self else { return }
            if self.pack?.id != id {
                self.travel(to: target)
                while self.world?.pack.id != id || !self.worldVisible { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            guard let world = self.world, let element = target.element(elementID) else { return }
            world.focus(on: element, close: false)
            world.greet(element.id)
            if let word = element.spoken {
                let art = self.store.art(world: id, element: elementID)
                self.voice.say(Voice.describe(word: word, color: art?.mainColor))
            }
        }
    }

    var pack: WorldPack? { world?.pack }

    /// 进一个世界。
    func enter(_ pack: WorldPack) async {
        guard MTLCreateSystemDefaultDevice() != nil, !World3D.unsupportedSimulator else {
            loadError = "这台设备不能显示 3D 世界"
            return
        }
        let world = World3D(pack: pack, store: store)
        do {
            try await world.load()
        } catch {
            loadError = "\(pack.name) 打不开：\(error.localizedDescription)"
            return
        }
        worldVisible = false
        self.world = world
        Task { [weak self] in
            while !world.hasRendered { try? await Task.sleep(nanoseconds: 50_000_000) }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.world === world else { return }
            withAnimation(.easeOut(duration: 0.4)) { self.worldVisible = true }
        }
        updateCreated()
        world.refreshRainbow(colors: colorsUsed(in: pack))
        progress.entered(pack.id)
        // 还什么都没涂：引导角色说一句，告诉她可以给东西涂色（D02 左下的气泡）
        if created == 0 {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, self.created == 0, self.board == nil, self.quest == nil, !self.playingIntro else { return }
                self.voice.say("Find something to give it color.")
            }
        }
        refreshDoor()
        scheduleTask()
    }

    // MARK: 点世界

    /// point 是手指在画面上的位置；演示脚本点实体时不给，就用它在画面上的中心。
    func tapped(_ entity: Entity, at point: CGPoint? = nil) {
        guard board == nil, let world else { return }
        hidePen()
        if world.isDoor(entity) {
            startChallenge()
            return
        }
        if let gem = world.gem(for: entity), let q = quest {
            answer(id: gem.id, word: gem.phrase, in: q)
            return
        }
        guard let element = world.element(for: entity) else { return }
        if quest != nil {
            if !element.isBackdrop { light(element, in: world) }
            answer(element)
            return
        }
        autoOpen?.cancel()
        if element.isBackdrop {
            focused = nil
            showPen(for: element, at: point ?? world.circle(around: element.id)?.center ?? CGPoint(x: world.viewSize.width / 2, y: world.viewSize.height / 2))
            return
        }
        light(element, in: world)
        let saved = store.art(world: world.pack.id, element: element.id)
        let awake = saved?.isAwake == true
        // 没涂过的：再点一下进画板。涂过的要长按 1 秒才重新画，免得孩子随手一点就离开世界
        if !awake, let focused, focused.id == element.id, Date().timeIntervalSince(focused.at) < 4 {
            open(element)
            return
        }
        focused = (element.id, Date())
        if let word = element.spoken {
            voice.say(awake ? Voice.describe(word: word, color: saved?.mainColor) : word.capitalizedFirst + "!")
            if element.word != nil { book.heard(word, in: "tap") }
        }
        sound.tone(880, 0.1, volume: 0.1)
        if awake { world.greet(element.id) }
        world.focus(on: element, close: false)
        // 还没涂过的：念完名字停一下，自己进画板
        guard !awake else { return }
        autoOpen = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.open(element)
        }
    }

    /// 马上看得出点中了谁：一圈金光，东西自己弹一下。
    private func light(_ element: WorldPack.Element, in world: World3D) {
        let now = Lit(element: element.id)
        lit = now
        world.pop(element.id)
        // 淡完就拿掉，不然它会一直占着每帧刷新
        litTimer?.cancel()
        litTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Lit.seconds + 0.1) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.lit?.id == now.id else { return }
            self.lit = nil
        }
    }

    /// 大块背景：镜头不动，在手指点的地方冒出小画笔，念出名字，4 秒后自己收起。
    private func showPen(for element: WorldPack.Element, at point: CGPoint) {
        let pen = Pen(element: element, point: point)
        self.pen = pen
        if let word = element.spoken {
            voice.say(word.capitalizedFirst + "!")
            if element.word != nil { book.heard(word, in: "tap") }
        }
        sound.tone(880, 0.1, volume: 0.1)
        penTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Pen.seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.pen?.id == pen.id else { return }
            self.pen = nil
        }
    }

    func hidePen() {
        penTimer?.cancel()
        pen = nil
    }

    /// 点了小画笔：进这块背景的画板。
    func usePen() {
        guard let element = pen?.element else { return }
        hidePen()
        open(element)
    }

    /// 长按 1 秒：接着上次的画重新画（SPEC 5.4）。
    func longPressed(_ entity: Entity) {
        guard board == nil, quest == nil, !awakening, let world, let element = world.element(for: entity) else { return }
        sound.tone(660, 0.12, volume: 0.1)
        open(element)
    }

    // MARK: 画板

    func open(_ element: WorldPack.Element) {
        autoOpen?.cancel()
        focused = nil
        hidePen()
        guard board == nil, let world, let sheet = world.pack.sheet(for: element) else { return }
        let pack = world.pack
        world.focus(on: element, close: true)
        let engine = store.open(world: pack.id, element: element.id, sheet: sheet)
        engine.stayInside = stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.store.save(world: pack.id, element: element.id, engine: engine)
        }
        if let word = element.word { book.heard(word, in: "paint") }
        withAnimation(.easeInOut(duration: 0.35)) { board = Board(element: element, engine: engine) }
    }

    /// 不画了，回到世界。画过的都已经自动存了；画过一点就先换上贴图。
    func closeBoard() {
        if let board, let world, !board.engine.isBlank, let image = board.engine.textureImage() {
            world.paint(board.element.id, with: image)
        }
        world?.leaveBoard()
        withAnimation(.easeInOut(duration: 0.35)) { board = nil }
    }

    /// 画好了：存起来，回到世界活过来。
    func finishBoard() {
        guard let board, let world else { return }
        let element = board.element, engine = board.engine
        guard let image = engine.textureImage() else { return }
        let old = store.texture(world: world.pack.id, element: element.id)
        let first = engine.log.first?.points.first?.at
        store.save(world: world.pack.id, element: element.id, engine: engine, awake: true, texture: image)
        // 角色：画板一收起就已经是她的颜色（环境元素的颜色等一下从第一笔处晕开）
        if element.kind == .actor { world.paint(element.id, with: image) }
        // 0–0.4 秒：画板化成光点
        sparkles = UUID()
        withAnimation(.easeInOut(duration: 0.35)) { self.board = nil }
        sound.fanfare()
        awakening = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            if element.kind == .actor { world.ceremonyView(element.id) } else { world.focus(on: element, close: false) }
            let ritual = Task { await world.awaken(element.id, image: image, old: old, from: first) }
            // 0.4–1.6 秒浮起、眨眼；这时念出她涂的颜色
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard let self else { return }
            if let word = element.spoken {
                self.voice.say(Voice.describe(word: word, color: engine.mainColor()))
                if element.word != nil { self.book.heard(word, in: "wake") }
            }
            await ritual.value
            self.endAwakening()
        }
    }

    /// 点一下跳过唤醒仪式（名字照样念）。
    func skipAwakening() {
        guard awakening else { return }
        world?.settleAwakening()
        endAwakening()
    }

    private func endAwakening() {
        guard awakening, let world else { return }
        awakening = false
        updateCreated()
        refreshDoor()
        world.refreshRainbow(colors: colorsUsed(in: world.pack))
    }

    /// 进度环：这个世界里活过来的东西占多少。
    func updateCreated() {
        guard let pack, !pack.elements.isEmpty else { return }
        let awake = pack.elements.filter { store.art(world: pack.id, element: $0.id)?.isAwake == true }.count
        withAnimation(.easeOut(duration: 0.8)) { created = Double(awake) / Double(pack.elements.count) }
    }

    /// 孩子在这个世界里用过的颜色，按第一次用的先后（填色 + 每笔的颜色），白色和橡皮不算。
    func colorsUsed(in pack: WorldPack) -> [String] {
        var seen = Set<String>(), order: [String] = []
        let arts = pack.elements.compactMap { store.art(world: pack.id, element: $0.id) }.sorted { $0.updated < $1.updated }
        for art in arts {
            for step in art.log where step.tool != Tool.eraser.rawValue && step.color != Paper.white {
                if seen.insert(step.color).inserted { order.append(step.color) }
            }
        }
        return order
    }

    // MARK: 语言任务（SPEC 5.5）

    /// 隔一会儿出一个小任务：某个角色「问」一句，她可以理会也可以不理。
    private func scheduleTask() {
        taskTimer?.cancel()
        guard !Demo.isOn else { return }
        taskTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64.random(in: 60...90) * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.offerTask()
            }
        }
    }

    func offerTask() {
        guard quest == nil, board == nil, tasksThisSession < Self.tasksPerSession, let pack,
              let q = Quest.task(world: pack, book: book, variant: taskVariant) else { return }
        taskVariant += 1
        tasksThisSession += 1
        start(q)
        // 25 秒没理就悄悄收起，不记录
        let current = q
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard let self, self.quest === current, current.firstTry.isEmpty else { return }
            withAnimation { self.quest = nil }
        }
    }

    private func start(_ q: Quest) {
        withAnimation { quest = q }
        ask()
    }

    /// 念题（也是「再听一遍」按钮）。
    func ask() {
        guard let q = quest?.current else { return }
        voice.say(q.prompt)
        book.heard(q.word, in: "task")
    }

    private func answer(_ element: WorldPack.Element) {
        guard let q = quest else { return }
        answer(id: element.id, word: element.spoken, in: q)
    }

    private func answer(id: String, word tapped: String?, in q: Quest) {
        guard let world else { return }
        switch q.answer(element: id, word: tapped) {
        case .correct(let word):
            sound.right()
            world.greet(id)
            world.cheerGem(id)
            if q.kind == .challenge { world.bringHome(id) }
            voice.say("Yes! The \(word)!")
            if q.isOver { finish(q) } else {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    self?.ask()
                }
            }
        case .other(let word):
            // 不说错：只说她点的是什么，再念一遍题，让对的东西发光
            voice.say(word.map { "That's a \($0)!" } ?? "Hmm!")
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard let self, let current = q.current else { return }
                self.voice.say(current.prompt)
                for id in current.targets { world.greet(id); world.cheerGem(id) }
            }
        case .finished:
            finish(q)
        }
    }

    private func finish(_ q: Quest) {
        if q.kind == .challenge { world?.showGems(false) }
        guard q.kind == .challenge else {
            withAnimation { quest = nil }
            return
        }
        let passed = q.passed
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard let self else { return }
            withAnimation { self.quest = nil }
            if passed {
                self.progress.passed(q.world)
                if let next = self.nextWorld(after: q.world) { self.progress.unlock(next.id) }
                self.sound.fanfare()
                self.voice.say("You did it! A new world is waiting!")
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                withAnimation { self.showUniverse = true }
            } else {
                // 不说失败：门还在，世界照常玩，没答好的词这几天会多出现
                self.voice.say("Let's play more, and try again later!")
            }
        }
    }

    // MARK: 守护者挑战（SPEC 5.6）

    func refreshDoor() {
        guard let world else { return }
        let ready = book.shareIndependent(world.pack.coreWords) >= 0.8 || progress.progress.guarded.contains(world.pack.id)
        world.showDoor(ready || ["door", "tour", "child"].contains(Demo.screen ?? ""))
    }

    /// 演示录像用：出一个指定的小任务（平常按掌握度挑词）。
    func demoTask(word: String) {
        guard quest == nil, let pack else { return }
        let q = Quest.Question(word: word, prompt: Quest.prompt(for: word, variant: 1), targets: pack.elements(for: word))
        start(Quest(kind: .task, world: pack.id, questions: [q], book: book))
    }

    func startChallenge() {
        guard quest == nil, let pack else { return }
        progress.attempted(pack.id)
        world?.showGems(true)
        start(Quest.challenge(world: pack, book: book))
    }

    func leaveQuest() {
        world?.showGems(false)
        withAnimation { quest = nil }
    }

    // MARK: 休息提醒（只算在前台玩的时间）

    private func startRestTimer() {
        restTimer?.cancel()
        restTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                guard self.restMinutes > 0, !self.resting, !self.showParent,
                      UIApplication.shared.applicationState == .active else { continue }
                self.playedSeconds += 1
                if self.playedSeconds >= self.restMinutes * 60 {
                    self.voice.stop()
                    withAnimation { self.resting = true }
                }
            }
        }
    }

    /// 家长长按小锁 2 秒，继续玩，计时归零。
    func endRest() {
        playedSeconds = 0
        withAnimation { resting = false }
    }

    // MARK: 世界之间

    func introFinished() {
        progress.sawIntro()
        withAnimation(.easeInOut(duration: 0.8)) { playingIntro = false }
        guard created == 0 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, self.created == 0, self.board == nil else { return }
            self.voice.say("Find something to give it color.")
        }
    }

    /// 从「我的宇宙」进一个已解锁的世界。
    func travel(to pack: WorldPack) {
        guard progress.isUnlocked(pack.id) else { return }
        withAnimation { showUniverse = false }
        guard pack.id != self.pack?.id else { return }
        quest = nil
        board = nil
        worldVisible = false
        world = nil
        Task { await enter(pack) }
    }

    /// 家长区：重置全部进度和作品（第一个世界保留解锁）。
    func resetEverything() {
        store.clearAll()
        book.reset()
        progress.reset(first: packs.first?.id)
        worldVisible = false
        world = nil
        if let first = packs.first { Task { await enter(first) } }
    }

    /// 家长区：直接解锁所有世界（测试用）。
    func unlockAll() {
        for p in packs { progress.unlock(p.id) }
    }

    func nextWorld(after id: String) -> WorldPack? {
        guard let level = packs.first(where: { $0.id == id })?.level else { return nil }
        return packs.first { $0.level == level + 1 }
    }
}
