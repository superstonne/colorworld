import Foundation

/// 每天的惊喜和白天黑夜的内容：几点天黑、门口在哪、会来什么。在 Resources/daily.json 里，加一位新朋友只改那里，不改代码。
struct DayContent: Decodable {
    struct Bedtime: Decodable {
        /// 几点以后小动物开始困（家长区可以改），她再玩几分钟以后才一只只去睡。
        let hour: Double, grace: Double
    }

    let clock: DayClock
    let bedtime: Bedtime
    /// 每个世界「门口」在哪 (x, z)。没写的世界自己找一块空地。
    let porch: [String: [Float]]
    /// 没有月亮的世界，夜里在哪里亮一轮。
    let moon: [String: [Float]]
    /// 惊喜轮着来的次序。
    let order: [DayGift.Kind]
    let egg: DayShape
    let letter: DayShape
    /// 从蛋里出来的：身体就是那颗蛋，所以她画在蛋上的每一笔都在它身上。
    let hatchlings: [DayShape]
    let flowers: [DayShape]
    /// 门口来的新客人，她给它涂色。
    let friends: [DayShape]

    func shape(_ id: String) -> DayShape? { ([egg, letter] + hatchlings + flowers + friends).first { $0.id == id } }

    static let bundled: DayContent? = {
        guard let url = Bundle.main.url(forResource: "daily", withExtension: "json") else { return nil }
        do { return try JSONDecoder().decode(DayContent.self, from: Data(contentsOf: url)) } catch {
            print("每天的惊喜读不出来：\(error)")
            return nil
        }
    }()
}

/// 一张线稿，写法和许愿的食物一样（见 Food）。
struct DayShape: Decodable {
    let id: String
    let word: String
    let zh: String
    let parts: [String]
    /// 从蛋里出来的才有：哪一块是那颗蛋（从 0 数）。它前面的块在身后（耳朵、脚），用她用得最多的颜色。
    let body: Int?
    /// 这几块颜色固定，不穿她的画：眼睛、嘴。
    let own: [String: String]?

    var food: Food { Food(word: word, zh: zh, parts: parts) }

    /// 每块的编号（画纸上从 2 数起）该是什么颜色；没有的那几块穿她的画。
    func fills(main: String) -> [String: String] {
        var all: [String: String] = [:]
        for k in parts.indices {
            if let color = own?[String(k)] { all[String(k + 2)] = color } else if let body, k < body { all[String(k + 2)] = main }
        }
        return all
    }

    /// 穿她的画的那几块。
    var skin: Set<Int> {
        guard let body else { return [] }
        return Set(parts.indices.filter { $0 >= body && own?[String($0)] == nil }.map { $0 + 2 })
    }
}
