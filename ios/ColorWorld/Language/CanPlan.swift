import Foundation

/// 「它会不会」：点涂好的小动物，问一句 "Can it fly?"，停一下，再做给她看。
/// 她说、她点、她不理都一样，没有对错，不记分。会什么、不会什么写在内容包的 can、cannot 里；两边都没写的是说不清，不问。
/// 和界面无关，可以单独测试。
enum CanPlan {
    struct Ask: Equatable {
        /// 问的是哪个动作。
        let command: Command
        /// 它会不会。
        let isAble: Bool
        /// 接着做给她看的：会就做这个，不会就做一个它会的。
        let shown: Command
        /// 问的时候说名字（"Can the fish fly?"），还是先说它是什么，再用 it（"What is it? It's a fish! Can it fly?"）。
        let usesName: Bool

        func question(_ noun: String) -> String { "Can \(usesName ? "the " + noun : "it") \(command.say.lowercased())?" }
        func questionChinese(_ name: String) -> String { "\(usesName ? name : "它")会\(command.zh)吗？" }
        var answer: String { isAble ? "Yes! Look!" : "No! It can \(shown.say.lowercased())!" }
        var answerChinese: String { isAble ? "会！你看！" : "不会！它会\(shown.zh)！" }
    }

    /// 问完停几秒，等她自己说。
    static let pause = 2.5

    /// 这次问什么。会的、不会的轮着来，先问会的；听得少的动作先来，不和上次一样。
    /// 不会的动作它演不出来，所以只问她在别处听过的。
    static func next(can: [String], cannot: [String], behavior: String?, commands: [Command], round: Int, last: String?, heard: (Command) -> Int) -> Ask? {
        func pick(_ list: [Command]) -> Command? {
            let fresh = list.filter { $0.id != last }
            return (fresh.isEmpty ? list : fresh).min { heard($0) < heard($1) }
        }
        let able = commands.filter { can.contains($0.id) && $0.fits(behavior) }
        guard let best = able.min(by: { heard($0) > heard($1) }), let yes = pick(able) else { return nil }
        let usesName = round / 2 % 2 == 1
        if round % 2 == 1, let no = pick(commands.filter { cannot.contains($0.id) && heard($0) > 0 }) {
            return Ask(command: no, isAble: false, shown: best, usesName: usesName)
        }
        return Ask(command: yes, isAble: true, shown: yes, usesName: usesName)
    }

    /// "It can fly. What is it?" 能问哪几个动作，点到谁算对。
    /// 每只动物都写清楚会不会的才问：有一只说不清，她点了它就没法回答。
    static func riddles(in world: WorldPack, commands: [Command]) -> [(command: Command, targets: Set<String>)] {
        let animals = world.elements.filter { $0.kind == .actor && $0.word != nil }
        return commands.compactMap { c in
            let yes = animals.filter { $0.can?.contains(c.id) == true }, no = animals.filter { $0.cannot?.contains(c.id) == true }
            guard !yes.isEmpty, !no.isEmpty, yes.count + no.count == animals.count else { return nil }
            return (c, Set(yes.map(\.id)))
        }
    }
}
