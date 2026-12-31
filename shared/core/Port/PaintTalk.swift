import Foundation

/// 涂色时陪聊：她涂一会儿，旁边的人说一句她正在涂的。规则在 Language/PaintChat.swift，这里只管接画板，和 iPad 的 AppModel 一样。
@MainActor
final class PaintTalk {
    private let teacher: Teacher
    private var chat: PaintChat
    private var isChatting = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// 内容包里没写身体的，不陪聊。wait：上一张画说到两句隔多久了，接着用。
    init?(_ teacher: Teacher, world: String, element: String, wait: Double?) {
        guard let parts = teacher.pack(world)?.element(element)?.body else { return nil }
        self.teacher = teacher
        chat = PaintChat(parts: parts, now: ProcessInfo.processInfo.systemUptime, wait: wait ?? PaintChat.gap)
    }

    var wait: Double { chat.wait }

    /// 她涂完了一下；region 是 nil：擦掉了、撤销了，刚才那一笔不算。color 空着：魔法笔。
    func painted(_ region: Int?, color: String) {
        if isChatting { ended(isSkipped: true) }
        if let region { chat.painted(region, tint: Self.tint(color), at: now) } else { chat.forget() }
    }

    /// 每 0.3 秒叫一次，有话说就给一句。fills：哪一块整块填了什么颜色。
    func next(isDrawing: Bool, isTalking: Bool, fills: [String: String]) -> Teacher.Said? {
        if isChatting {
            if isDrawing { ended(isSkipped: true) } else if !isTalking { ended(isSkipped: false) }
        }
        var tints: [Int: PaintChat.Tint] = [:]
        for (key, hex) in fills {
            if let region = Int(key), let tint = Self.tint(hex) { tints[region] = tint }
        }
        let book = teacher.book
        guard let line = chat.next(now: now, isDrawing: isDrawing, isTalking: isTalking, fills: tints, times: { book.words[$0]?.heard ?? 0 }) else { return nil }
        let said = teacher.say(line.en, line.zh, word: line.heard[0], again: false, waits: false)
        for one in line.heard { book.heard(one, in: "chat") }
        isChatting = true
        return said
    }

    private func ended(isSkipped: Bool) {
        isChatting = false
        if isSkipped { chat.skipped() } else { chat.listened() }
    }

    private static func tint(_ hex: String) -> PaintChat.Tint? {
        guard let en = Voice.english(hex), let zh = PaintColor.find(hex)?.spokenName else { return nil }
        return PaintChat.Tint(en: en, zh: zh)
    }

    /// 可能说到的每一句，打包时只带这些录音：真的让规则说一遍。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, zh: Set<String>) {
        var en: Set<String> = [], zh: Set<String> = []
        let tints: [PaintChat.Tint?] = [nil] + PaintColor.all.map { tint($0.hex) }
        for part in pack.elements.flatMap({ $0.body ?? [] }) {
            guard let region = part.regions.first else { continue }
            for tint in tints {
                var fills: [Int: PaintChat.Tint] = [:]
                if let tint { for one in part.regions { fills[one] = tint } }
                for heard in [0, PaintChat.familiar] {
                    var chat = PaintChat(parts: [part], now: 0)
                    // 说完颜色，再说部位
                    for k in 1...2 {
                        let at = Double(k) * 100
                        chat.painted(region, tint: tint, at: at)
                        guard let line = chat.next(now: at + 2, isDrawing: false, isTalking: false, fills: fills, times: { _ in heard }) else { continue }
                        en.insert(line.en)
                        zh.insert(line.zh)
                    }
                }
            }
        }
        return (en, zh)
    }
}
