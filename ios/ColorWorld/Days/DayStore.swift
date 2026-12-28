import UIKit

/// 每天的惊喜存在 Documents/worlds/_days/gifts/<编号>/：gift.json 是哪天来的什么，其余和别的作品一样（见 ArtStore）。
/// 放在作品文件夹里面，家长清空作品时一起清掉。只存在这台 iPad 里。
@MainActor
final class DayStore {
    /// 今天说过「我记得」了没有，上次说的是哪一件。
    private struct Log: Codable {
        var recalled: Int?
        var told: String?
    }

    private static let shelf = "gifts"
    private let arts: ArtStore
    private(set) var gifts: [DayGift]
    private var log: Log

    init(works: ArtStore) {
        arts = ArtStore(root: works.root.appendingPathComponent("_days", isDirectory: true))
        let root = arts.root
        let folder = root.appendingPathComponent(Self.shelf, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        gifts = names.compactMap { name in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name).appendingPathComponent("gift.json")) else { return nil }
            return try? JSONDecoder().decode(DayGift.self, from: data)
        }.sorted { $0.made < $1.made }
        log = (try? Data(contentsOf: root.appendingPathComponent("log.json"))).flatMap { try? JSONDecoder().decode(Log.self, from: $0) } ?? Log()
    }

    /// 还没打开的那个，最多一个。
    var waiting: DayGift? { gifts.last { $0.opened == nil } }
    /// 画好的，新的在前。
    func gallery(in world: String) -> [DayGift] { gifts.filter { $0.world == world && $0.opened != nil }.reversed() }

    /// 新来的，或者改过的。
    func keep(_ gift: DayGift) {
        if let i = gifts.firstIndex(where: { $0.id == gift.id }) { gifts[i] = gift } else { gifts.append(gift) }
        write(gift, to: arts.folder(world: Self.shelf, element: gift.id).appendingPathComponent("gift.json"))
    }

    // MARK: 说过的事

    func hasRecalled(on day: Int) -> Bool { log.recalled == day }
    var told: String? { log.told }

    /// 今天说过了；picture 是说的哪一件，没有可说的就是 nil。
    func recalled(_ picture: String?, on day: Int) {
        log.recalled = day
        if let picture { log.told = picture }
        write(log, to: arts.root.appendingPathComponent("log.json"))
    }

    // MARK: 画

    /// 打开画纸，接着上次画。
    func open(_ gift: DayGift, sheet: Sheet) -> PaperEngine {
        arts.flush()
        return arts.open(world: Self.shelf, element: gift.id, sheet: sheet)
    }

    /// 每画一步存一次；done 时连整张画一起存。picture 是打开以后的样子（蛋里出来的小家伙），没给就是她画的那张纸。
    func save(_ gift: DayGift, engine: PaperEngine, done: Bool = false, picture: CGImage? = nil) {
        arts.save(world: Self.shelf, element: gift.id, engine: engine, awake: done ? true : nil,
                  texture: done ? picture ?? engine.textureImage(scale: 1) : nil)
        // 画写到盘上了，才能记「画好了」
        if done { arts.flush() }
    }

    func picture(of gift: DayGift) -> UIImage? {
        arts.flush()
        return arts.texture(world: Self.shelf, element: gift.id).map { UIImage(cgImage: $0) }
    }

    func color(of gift: DayGift) -> String? {
        arts.flush()
        return arts.art(world: Self.shelf, element: gift.id)?.mainColor
    }

    /// 作品清空以后。
    func forget() {
        arts.flush()
        gifts = []
        log = Log()
    }

    private func write(_ value: some Encodable, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            print("每天的惊喜没存上：\(error)")
        }
    }
}
