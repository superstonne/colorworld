import SwiftUI

/// 整个 App 的状态：当前世界、正在画的元素、设置、声音。
@MainActor
final class AppModel: ObservableObject {
    let store: ArtStore
    let voice = Voice()
    let sound = Sound()
    let packs: [WorldPack]

    @Published private(set) var scene: WorldScene?
    /// 正在画的元素。
    @Published private(set) var board: Board?
    @Published var stayInside = true

    /// 一次涂色：元素 + 它的涂色纸。
    struct Board: Identifiable {
        let element: WorldPack.Element
        let engine: PaperEngine
        var id: String { element.id }
    }

    /// 刚被点过一次的元素；再点一次进入画板。
    private var focused: (id: String, at: Date)?
    private var autoOpen: Task<Void, Never>?

    init(store: ArtStore = ArtStore(), packs: [WorldPack] = WorldPack.bundled()) {
        self.store = store
        self.packs = packs
    }

    var pack: WorldPack? { scene?.pack }

    /// 进一个世界。viewSize 是屏幕大小。
    func enter(_ pack: WorldPack, viewSize: CGSize) {
        let scene = WorldScene(pack: pack, store: store, viewSize: viewSize)
        scene.onTap = { [weak self] element in self?.tapped(element) }
        self.scene = scene
    }

    // MARK: 点元素

    private func tapped(_ element: WorldPack.Element) {
        guard board == nil, let scene else { return }
        autoOpen?.cancel()
        let awake = store.art(world: scene.pack.id, element: element.id)?.isAwake == true
        if let focused, focused.id == element.id, Date().timeIntervalSince(focused.at) < 4 {
            open(element)
            return
        }
        focused = (element.id, Date())
        if let word = element.spoken {
            let color = awake ? store.art(world: scene.pack.id, element: element.id)?.mainColor : nil
            voice.say(awake ? Voice.describe(word: word, color: color) : word.capitalizedFirst + "!")
        }
        sound.tone(880, 0.1, volume: 0.1)
        scene.focus(on: element)
        // 还没涂过的：念完名字停一下，自己进画板
        guard !awake else { return }
        autoOpen = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.open(element)
        }
    }

    func open(_ element: WorldPack.Element) {
        autoOpen?.cancel()
        focused = nil
        guard board == nil, let pack, let sheet = pack.sheet(for: element) else { return }
        let engine = store.open(world: pack.id, element: element.id, sheet: sheet)
        engine.stayInside = stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.store.save(world: pack.id, element: element.id, engine: engine)
        }
        withAnimation(.easeInOut(duration: 0.35)) { board = Board(element: element, engine: engine) }
    }

    /// 不画了，回到世界。画过的都已经自动存了。
    func closeBoard() {
        withAnimation(.easeInOut(duration: 0.35)) { board = nil }
    }

    /// 画好了：切部件、存起来、回到世界活过来。
    func finishBoard() {
        guard let board, let scene, let pack else { return }
        let element = board.element, engine = board.engine
        let scale = scene.textureScale(element)
        let parts: [PartImage]
        switch element.kind {
        case .actor: parts = Cutout.parts(of: engine, parts: element.parts ?? [], outputScale: scale)
        case .scenery: parts = Cutout.whole(of: engine, outputScale: scale).map { [$0] } ?? []
        }
        store.save(world: pack.id, element: element.id, engine: engine, awake: true, parts: parts)
        closeBoard()
        sound.fanfare()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            scene.awaken(element, parts: parts)
            scene.focus(on: element)
            try? await Task.sleep(nanoseconds: 900_000_000)
            if let word = element.spoken { self?.voice.say(Voice.describe(word: word, color: engine.mainColor())) }
        }
    }
}
