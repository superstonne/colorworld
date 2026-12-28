import UIKit

/// 愿望和孩子为它画的画，存在 Documents/worlds/_wishes/<世界>/<愿望编号>/：
///   wish.json   谁许的、想要什么、画好了没有
///   其余和世界里的作品一样（见 ArtStore），没画完的下次接着画
/// 放在作品文件夹里面，家长清空作品时一起清掉。
@MainActor
final class WishStore {
    private let works: ArtStore
    private let arts: ArtStore
    private var known: [String: [Wish]] = [:]

    init(works: ArtStore) {
        self.works = works
        arts = ArtStore(root: works.root.appendingPathComponent("_wishes", isDirectory: true))
    }

    /// 这个世界的所有愿望，新的在前。
    func all(in world: String) -> [Wish] {
        if let list = known[world] { return list }
        let folder = arts.root.appendingPathComponent(world, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let list = names.compactMap { name -> Wish? in
            guard let data = try? Data(contentsOf: file(world, name)) else { return nil }
            return try? JSONDecoder().decode(Wish.self, from: data)
        }.sorted { $0.made > $1.made }
        known[world] = list
        return list
    }

    /// 许了还没画好的那个。
    func pending(in world: String) -> Wish? { all(in: world).first { $0.kind != .keepsake && $0.granted == nil } }

    /// 画好的，和换颜色前收起来的旧样子。换颜色的那幅画在动物自己身上，这里不重复放。
    func gallery(in world: String) -> [Wish] { all(in: world).filter { $0.granted != nil && $0.kind != .color } }

    func add(_ wish: Wish) {
        known[wish.world] = [wish] + all(in: wish.world).filter { $0.id != wish.id }
        write(wish)
    }

    func grant(_ wish: Wish) {
        var done = wish
        done.granted = Date()
        known[wish.world] = all(in: wish.world).map { $0.id == wish.id ? done : $0 }
        write(done)
    }

    // MARK: 画

    /// 打开这个愿望的画纸，接着上次画。
    func open(_ wish: Wish, sheet: Sheet) -> PaperEngine {
        arts.flush()
        return arts.open(world: wish.world, element: wish.id, sheet: sheet)
    }

    /// 每画一步存一次；done 时连整张画一起存。
    func save(_ wish: Wish, engine: PaperEngine, done: Bool = false) {
        arts.save(world: wish.world, element: wish.id, engine: engine, awake: done ? true : nil,
                  texture: done ? engine.textureImage(scale: 1) : nil)
        // 画写到盘上了，才能记「画好了」
        if done { arts.flush() }
    }

    func picture(of wish: Wish) -> UIImage? {
        arts.flush()
        return arts.texture(world: wish.world, element: wish.id).map { UIImage(cgImage: $0) }
    }

    /// 那张画用得最多的颜色。
    func color(of wish: Wish) -> String? {
        arts.flush()
        return arts.art(world: wish.world, element: wish.id)?.mainColor
    }

    /// 换颜色之前，把它现在的样子整份收起来。同一个愿分几次画，只收第一次的，后面的已经是涂了一半的新画。
    func keep(for wish: Wish) {
        let world = wish.world, element = wish.who
        guard !all(in: world).contains(where: { $0.keptFor == wish.id }) else { return }
        works.flush()
        let from = works.folder(world: world, element: element)
        guard works.texture(world: world, element: element) != nil else { return }
        let old = Wish(world: world, who: element, kind: .keepsake, word: nil, granted: Date(), keptFor: wish.id)
        let to = arts.folder(world: world, element: old.id), fm = FileManager.default
        do {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: to)
        } catch {
            print("旧画没收起来：\(error)")
            return
        }
        add(old)
    }

    /// 作品清空以后。
    func forget() {
        arts.flush()
        known = [:]
    }

    private func file(_ world: String, _ id: String) -> URL { arts.folder(world: world, element: id).appendingPathComponent("wish.json") }

    private func write(_ wish: Wish) {
        let url = file(wish.world, wish.id)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(wish).write(to: url, options: .atomic)
        } catch {
            print("愿望没存上：\(error)")
        }
    }
}
