import Foundation

/// 「现在轮到谁」：所有会自己找上孩子的玩法，开始前都来问这一张表。
/// 以前每个玩法各记各的条件，谁漏了一条就会和别人撞上；现在新加玩法只要在这里写清楚它让着谁。
///
/// 先后规则：
/// 1. 孩子自己的动作最大。她去涂色、开门、换页面，别的马上让开（AppModel.makeWay）。
/// 2. 台上一次只有一件事：题目、开口说、许愿、惊喜、小人换装、小动物穿衣服、种菜、门、活过来的仪式，谁先上台别人就等。
/// 3. 一起到点时，每天的惊喜最先（它一天只来一次），然后才是门、小任务、许愿、小动物来说话。
/// 4. 小故事是背景：有正事要用动物，它就早点散场。
enum Turns {
    /// 现在有哪些事占着。
    struct Busy: OptionSet, Hashable {
        let rawValue: Int
        /// 看不到世界：在宇宙、我的创作、家长中心、休息，或者还在加载。
        static let covered = Busy(rawValue: 1 << 0)
        /// 门正在出现、正在打开。
        static let passage = Busy(rawValue: 1 << 1)
        static let board = Busy(rawValue: 1 << 2)
        static let awakening = Busy(rawValue: 1 << 3)
        static let quest = Busy(rawValue: 1 << 4)
        static let talk = Busy(rawValue: 1 << 5)
        /// 小动物在许愿，到乌云送完、吃完。
        static let wish = Busy(rawValue: 1 << 6)
        /// 惊喜、长大的花、小动物想起她，正演着。
        static let day = Busy(rawValue: 1 << 7)
        /// 小人正在换上新的样子。
        static let kid = Busy(rawValue: 1 << 8)

        /// 有惊喜等着来；大家要睡了；小手正指着门口的惊喜。
        static let dayNext = Busy(rawValue: 1 << 9)
        static let bedtime = Busy(rawValue: 1 << 10)
        static let pointing = Busy(rawValue: 1 << 11)

        /// 画笔拿在手里；小画笔亮着；马上要自己进画板；手指按着世界。
        static let brush = Busy(rawValue: 1 << 12)
        static let pen = Busy(rawValue: 1 << 13)
        static let opening = Busy(rawValue: 1 << 14)
        static let held = Busy(rawValue: 1 << 15)
        /// 涂色接力正在庆祝、交棒；有人正说着话；小故事正演着。
        static let relay = Busy(rawValue: 1 << 16)
        static let speech = Busy(rawValue: 1 << 17)
        static let story = Busy(rawValue: 1 << 18)
        /// 她点了一只，正问着「它会不会」。她自己点别的，它马上让开，所以不算台上的。
        static let asking = Busy(rawValue: 1 << 19)
        /// 小动物正在换上她画的衣服（Wear/）。
        static let wear = Busy(rawValue: 1 << 20)
        /// 菜地里正长出来、正数着、小动物正来要（Garden/）。
        static let garden = Busy(rawValue: 1 << 21)
        /// 喷泉正喷着颜色，正问着是什么颜色（Spring/）。
        static let spring = Busy(rawValue: 1 << 22)
        /// 正照着镜子（Mirror/）。
        static let mirror = Busy(rawValue: 1 << 23)
        /// 正发气球、正游行（Parade/）。
        static let parade = Busy(rawValue: 1 << 24)

        /// 小动物正在各处玩，正问着它在做什么（Doing/）。
        static let doing = Busy(rawValue: 1 << 25)
        /// 正猜帐篷里是谁（Tent/）。
        static let tent = Busy(rawValue: 1 << 26)
        /// 客人正敲门、正问好（Welcome/）。
        static let welcome = Busy(rawValue: 1 << 27)
        /// 潜水艇正巡游（Patrol/）。
        static let patrol = Busy(rawValue: 1 << 28)
        /// 正开水果宴（Feast/）。
        static let feast = Busy(rawValue: 1 << 29)
        /// 正演要她帮忙的小故事（Tale/）。
        static let tale = Busy(rawValue: 1 << 30)
        /// 正一起收拾（Tidy/）。
        static let tidy = Busy(rawValue: 1 << 31)
        /// 正在玩具房里玩（Toys/）。
        static let toys = Busy(rawValue: 1 << 32)
        /// 正放她的电影（Movie/）。
        static let movie = Busy(rawValue: 1 << 33)
        /// 正玩她随便画的东西（Draw/）。
        static let draw = Busy(rawValue: 1 << 34)

        /// 台上的：一次只能有一件。
        static let stage: Busy = [.covered, .passage, .board, .awakening, .quest, .talk, .wish, .day, .kid, .wear, .garden, .spring, .mirror, .parade, .doing, .tent, .welcome, .patrol, .feast, .tale, .tidy, .toys, .movie, .draw]
        /// 她手上正忙着。
        static let hands: Busy = [.brush, .pen, .opening, .held]
        /// 过几秒自己就完的，不算「不能来」，只算「等一下」。
        static let passing: Busy = [.relay, .speech, .story]
    }

    enum Play: CaseIterable {
        /// 每天的惊喜；魔法门出现；小任务；许愿；小动物自己来找她说话；小人第一次走出来。
        case day, door, task, wish, invitation, kid
        /// 她自己点「对它说话」「教小熊」。
        case talk
        /// 动物自己演的小故事；晚上一只只睡着；接力请她涂下一个时说的那句。
        case story, sleep, invite
        /// 她点涂好的小动物，问「它会不会」。
        case ask
        /// 画好了一件衣服，或者在衣柜里挑了一件，小动物来换上。
        case wear
    }

    /// 有这些事的时候，它先不来。
    static func blocks(_ play: Play) -> Busy {
        let calm = Busy.stage.union(.hands).union([.relay, .speech, .asking])
        switch play {
        case .day: return calm.union([.story, .pointing])
        case .door, .kid: return calm.union([.dayNext, .bedtime, .pointing])
        // 找一找的题不用动物演，小故事演着也能问；要演的题在 offerTask 里等故事散场
        case .task: return calm.union([.dayNext, .bedtime, .pointing])
        case .wish, .invitation: return calm.union([.dayNext, .bedtime, .pointing, .story])
        case .talk: return Busy.stage.union([.dayNext, .bedtime, .brush, .pen])
        case .story: return Busy.stage.union([.dayNext, .bedtime, .asking])
        case .sleep: return Busy.stage.union([.speech, .asking])
        case .invite: return Busy.stage.union(.asking)
        // 等活过来的庆祝、正说着的话都完了再换，不抢；小画笔亮着没关系
        case .wear: return calm.subtracting(.pen).union([.dayNext, .bedtime])
        case .ask: return Busy.stage.union([.dayNext, .bedtime, .brush, .relay])
        }
    }

    static func may(_ play: Play, _ now: Busy) -> Bool { blocks(play).isDisjoint(with: now) }

    /// 正在台上的 mine 要不要马上收场：别的事也上来了，多半是孩子自己去做的。
    static func mustStop(_ mine: Busy, _ now: Busy) -> Bool { !Busy.stage.union(.opening).subtracting(mine).isDisjoint(with: now) }

    /// 小任务没人理多久就收起来（秒），从她最后一次动手算起。要演的题动物都站着等，也不能一直等。
    static func isIgnored(isPlay: Bool, quiet seconds: Double) -> Bool { seconds > (isPlay ? 30 : 25) }
}
