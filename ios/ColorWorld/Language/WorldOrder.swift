import Foundation

/// 世界按什么先后打开。先后写在各个内容包的 level 里，这里只管规则；和界面无关，可以单独测试。
enum WorldOrder {
    /// 走完 id 的门以后去哪。order 是从头到尾的世界。
    /// 第一次走完一扇门，打开的总是最靠前的、还没开的那个，所以换过先后的旧存档也不会漏掉哪个。
    /// 同一扇门再走一次不再开新的，只能去已经开了的下一个；开着的世界的门全走完了，还有没开的，就再开一个，不会卡住。
    static func next(after id: String, in order: [String], progress: Progress) -> String? {
        let open = order.filter { progress.unlocked.contains($0) }
        if let closed = order.first(where: { !progress.unlocked.contains($0) }), !progress.isDone(id) || open.allSatisfy(progress.isDone) { return closed }
        guard let after = following(id, in: order), progress.unlocked.contains(after) else { return nil }
        return after
    }

    /// 排在它后面的那一个，不管开没开。家长先看一遍时用。
    static func following(_ id: String, in order: [String]) -> String? {
        guard let k = order.firstIndex(of: id), k + 1 < order.count else { return nil }
        return order[k + 1]
    }

    /// 课堂上学到第 unit 单元，该开着哪些世界。starts 是每个世界从第几单元练起；没填、没有对照表的，一个也不多开。
    static func learned(_ unit: Int?, starts: [String: Int], in order: [String]) -> [String] {
        guard let unit else { return [] }
        return order.filter { id in starts[id].map { $0 <= unit } ?? false }
    }

    /// 每个世界从第几单元练起。对照表不进公开仓库，装到 iPad 前用 tools/add-course.py 放进安装包；没放就是空的。
    static let starts: [String: Int] = {
        guard let url = Bundle.main.url(forResource: "course", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
    }()
}
