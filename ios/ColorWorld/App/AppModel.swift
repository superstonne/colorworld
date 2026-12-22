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
    /// 正在画的元素。
    @Published private(set) var board: Board?
    /// 正在进行的语言任务或守护者挑战。
    @Published private(set) var quest: Quest?
    @Published var stayInside = true

    struct Board: Identifiable {
        let element: WorldPack.Element
        let engine: PaperEngine
        var id: String { element.id }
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
    }

    var pack: WorldPack? { world?.pack }

    /// 进一个世界。
    func enter(_ pack: WorldPack) async {
        let world = World3D(pack: pack, store: store)
        do {
            try await world.load()
        } catch {
            loadError = "\(pack.name) 打不开：\(error.localizedDescription)"
            return
        }
        self.world = world
        progress.entered(pack.id)
        refreshDoor()
        scheduleTask()
    }

    // MARK: 点世界

    func tapped(_ entity: Entity) {
        guard board == nil, let world else { return }
        if world.isDoor(entity) {
            startChallenge()
            return
        }
        guard let element = world.element(for: entity) else { return }
        if quest != nil {
            answer(element)
            return
        }
        autoOpen?.cancel()
        let saved = store.art(world: world.pack.id, element: element.id)
        let awake = saved?.isAwake == true
        if let focused, focused.id == element.id, Date().timeIntervalSince(focused.at) < 4 {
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

    // MARK: 画板

    func open(_ element: WorldPack.Element) {
        autoOpen?.cancel()
        focused = nil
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
        withAnimation(.easeInOut(duration: 0.35)) { board = nil }
    }

    /// 画好了：存起来，回到世界活过来。
    func finishBoard() {
        guard let board, let world else { return }
        let element = board.element, engine = board.engine
        guard let image = engine.textureImage() else { return }
        store.save(world: world.pack.id, element: element.id, engine: engine, awake: true, texture: image)
        withAnimation(.easeInOut(duration: 0.35)) { self.board = nil }
        sound.fanfare()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            world.awaken(element.id, image: image)
            world.focus(on: element, close: false)
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, let word = element.spoken else { return }
            self.voice.say(Voice.describe(word: word, color: engine.mainColor()))
            if element.word != nil { self.book.heard(word, in: "wake") }
            self.refreshDoor()
        }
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
        guard let q = quest, let world else { return }
        switch q.answer(element: element.id, word: element.spoken) {
        case .correct(let word):
            sound.right()
            world.greet(element.id)
            if q.kind == .challenge { world.bringHome(element.id) }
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
                for id in current.targets { world.greet(id) }
            }
        case .finished:
            finish(q)
        }
    }

    private func finish(_ q: Quest) {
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
        world.showDoor(ready || Demo.screen == "door")
    }

    func startChallenge() {
        guard quest == nil, let pack else { return }
        progress.attempted(pack.id)
        start(Quest.challenge(world: pack, book: book))
    }

    func leaveQuest() {
        withAnimation { quest = nil }
    }

    func nextWorld(after id: String) -> WorldPack? {
        guard let level = packs.first(where: { $0.id == id })?.level else { return nil }
        return packs.first { $0.level == level + 1 }
    }
}
