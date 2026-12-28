import Foundation

/// 要在世界里演出来的题。站位和动作在 World/PlayScene.swift，盘子在 UI/FeedTray.swift，出题在 Ladder。
enum TaskPlay: Equatable {
    /// 一只在做动作："Who is jumping?"
    case act(command: String, who: String)
    /// 把吃的给小动物："Give the rabbit an apple."
    case give(Give)
    /// 客人走到店门口，点她要的那件："A red t-shirt, please!"
    case buy(who: String)
    /// 风把一样东西吹跑了，who 请她帮忙找："Where is my hat?"
    case seek(Seek)
}

/// 被风吹跑的一样东西。
struct Seek: Equatable {
    let id: String
    let who: String
    let spot: LostSpot
}

/// 一次喂食。
struct Give: Equatable {
    /// 一步比一步多听一样。
    enum Stage: String, CaseIterable {
        /// 它自己说想吃什么，只听吃的
        case what
        /// 盘子里只有一样，听给谁
        case who
        /// 给谁、给什么都要听
        case both

        /// 掌握度里的名字。
        var key: String { "give:" + rawValue }
    }

    let stage: Stage
    let food: String
    /// 该给谁（元素 id）。两只鸟都叫 bird，给哪只都对。
    let who: [String]
    /// 盘子里摆哪几样。
    let tray: [String]

    /// 把 food 给了 id，算哪个答案。
    func answer(_ food: String, to id: String) -> String {
        switch stage {
        case .what: return food
        case .who: return id
        case .both: return food + ">" + id
        }
    }

    var answers: Set<String> { Set(who.map { answer(food, to: $0) }) }
}
