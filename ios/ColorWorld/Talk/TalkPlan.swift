import Foundation

/// 「开口说」的规则：说哪一句、听到的算哪一句。和界面、麦克风无关，可以单独测试。
/// 只鼓励，不判断对错：听出别的口令就做那个，听不清就做请她说的那个，所以怎么说都有回应。
enum TalkPlan {
    /// 一个口令玩过几次，才带出下一个新的；玩过几次，才在后面加上小动物的名字。
    static let enough = 2, whole = 3

    /// 已经开了的口令：一次只多一个新的。出过声或点过它就算玩过，不肯开口的孩子也能往下走。
    static func open(_ all: [Command], turns: [String: Int], enough: Int = TalkPlan.enough) -> [Command] {
        guard let next = all.firstIndex(where: { turns[$0.id, default: 0] < enough }) else { return all }
        return Array(all[...next])
    }

    /// 请孩子对这只动物说哪一句：玩得最少的，不和上次一样。
    static func next(for behavior: String?, open: [Command], turns: [String: Int], last: String?) -> Command? {
        let able = open.filter { $0.fits(behavior) }
        let fresh = able.filter { $0.id != last }
        // min 遇到一样多的取第一个，所以次序跟着内容文件
        return (fresh.isEmpty ? able : fresh).min { turns[$0.id, default: 0] < turns[$1.id, default: 0] }
    }

    /// 整句怎么说，跟着语言阶梯走，一次只加一个新东西：
    /// "Jump!" → 口令熟了、名字也会了："Jump, rabbit!" → 大小也会了："Jump, big bird!"
    static func line(_ command: Command, noun: String?, size: String?, turns: Int, knows: (String) -> Bool) -> String {
        guard turns >= whole, let noun, knows(noun) else { return command.say + "!" }
        guard turns >= whole * 2, let size, knows("size:" + size) else { return "\(command.say), \(noun)!" }
        return "\(command.say), \(size) \(noun)!"
    }

    // MARK: 听到了什么

    /// 系统给的几种听写结果里，有没有哪个说法。wanted 是正在等的那个，先看它。
    static func match<Key: Hashable>(_ heard: [String], among sayings: [(key: Key, hears: [String])], wanted: Key?) -> Key? {
        let lines = heard.map(plain).filter { !$0.isEmpty }
        let ordered = sayings.filter { $0.key == wanted } + sayings.filter { $0.key != wanted }
        // 每个说法里第一个是标准的词。先比标准的，「hello」不会被当成听错了的「yellow」
        for saying in ordered where lines.contains(where: { has($0, saying.hears.prefix(1)) }) { return saying.key }
        for saying in ordered where lines.contains(where: { has($0, saying.hears.dropFirst()) }) { return saying.key }
        // 差一个字母也算，只对四个字母以上的
        for saying in ordered {
            guard let word = saying.hears.first, word.count >= 4, !word.contains(" ") else { continue }
            if lines.contains(where: { $0.split(separator: " ").contains { isNear(String($0), word) } }) { return saying.key }
        }
        return nil
    }

    /// 听到的就是这个词（单数、复数都算），不是读音像的别的词。
    static func isClear(_ heard: [String], hears: [String]) -> Bool {
        guard let word = hears.first else { return false }
        return heard.map(plain).contains { has($0, [word, word + "s"]) }
    }

    private static func plain(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter }.joined(separator: " ")
    }

    private static func has(_ line: String, _ words: ArraySlice<String>) -> Bool {
        words.contains { " \(line) ".contains(" \($0) ") }
    }

    /// 只差一个字母（换、多、少）。
    static func isNear(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        let restA = a[i...], restB = b[i...]
        if a.count == b.count { return restA.dropFirst().elementsEqual(restB.dropFirst()) }
        return a.count > b.count ? restA.dropFirst().elementsEqual(restB) : restA.elementsEqual(restB.dropFirst())
    }
}

/// 从音量看孩子有没有出声、说完没有。识别不出是什么词时，靠它知道她开口了。
struct VoiceGate {
    /// 出声多久才算开口（秒），咳一下、碰一下不算；说完静多久就不等了。
    static let least = 0.18, hush = 1.0
    /// 屋里平常有多吵。上限很低：她一开始就在说话时，不会把她的声音当成噪声。
    private var floor: Float = 0.006
    private(set) var voiced = 0.0
    private(set) var quiet = 0.0

    var spoke: Bool { voiced >= Self.least }
    var isDone: Bool { spoke && quiet >= Self.hush }

    /// level 是这一小段的音量（均方根，0–1）。
    mutating func hear(_ level: Float, seconds: Double) {
        if level > max(0.012, floor * 3) {
            voiced += seconds
            quiet = 0
        } else {
            quiet += seconds
            floor += (min(level, 0.02) - floor) * 0.1
            if !spoke, quiet > 0.4 { voiced = 0 }
        }
    }
}
