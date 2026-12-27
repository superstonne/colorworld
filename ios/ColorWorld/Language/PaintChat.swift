import Foundation

/// 涂色时旁边的人偶尔说一句她正在涂的东西："It has two ears."、"Two blue ears!"。
/// 只说她刚涂的，不夸不评，也不要她回答。她动笔时不说，两句之间隔得开；她不等说完就接着涂，后面就说得更少。
/// 部位写在内容包的 body 里，没写的东西不说。和界面、声音无关，可以单独测试；时间都是秒。
struct PaintChat {
    enum Kind { case colour, part, both }

    /// 一种颜色怎么说。
    struct Tint: Equatable {
        let en: String
        let zh: String
    }

    struct Line: Equatable {
        let kind: Kind
        let en: String
        let zh: String
        /// 让她听到了哪些词（掌握度里的名字），第一个决定要不要补中文。
        let heard: [String]
    }

    /// 两句至少隔多久；说得少了最多隔多久；一张画最多几句。
    static let gap = 14.0, longest = 60.0, most = 6
    /// 停笔多久才开口；停了太久就不提刚才那一笔了。
    static let quiet = 1.2, fresh = 10.0
    /// 一个部位听过几遍，才把颜色和数目合起来说。
    static let familiar = 2

    static func key(_ part: String) -> String { "part:" + part }

    let parts: [WorldPack.BodyPart]
    /// 现在两句隔多久。换一张画也接着用。
    private(set) var wait: Double
    private var spokeAt: Double
    private var edit: (region: Int, tint: Tint?, at: Double)?
    private var said: Set<String> = []
    private var last: Kind?

    init(parts: [WorldPack.BodyPart], now: Double, wait: Double = PaintChat.gap) {
        self.parts = parts
        self.wait = wait
        spokeAt = now
    }

    /// 她刚涂了哪一块。tint 是 nil：魔法笔，或者没教过的颜色。
    mutating func painted(_ region: Int, tint: Tint?, at now: Double) { edit = (region, tint, now) }

    /// 撤销了、擦掉了：刚才那一笔不算。
    mutating func forget() { edit = nil }

    /// 没等说完她就接着涂了：少说一点。
    mutating func skipped() { wait = min(wait * 1.5, Self.longest) }
    /// 听完了：慢慢回到平常。
    mutating func listened() { wait = max(wait / 1.5, Self.gap) }

    /// 现在能不能说、说什么。fills：每一块整块填的是什么颜色；times：这个词听过几遍。
    mutating func next(now: Double, isDrawing: Bool, isTalking: Bool, fills: [Int: Tint], times: (String) -> Int) -> Line? {
        guard !isDrawing, !isTalking, said.count < Self.most, now - spokeAt >= wait,
              let edit, (Self.quiet...Self.fresh).contains(now - edit.at) else { return nil }
        let colour = edit.tint.map { Line(kind: .colour, en: "Ooh, what colour is it? It's \($0.en)!", zh: "是什么颜色呀？是\($0.zh)！", heard: ["color:" + $0.en]) }
        let part = parts.first { $0.regions.contains(edit.region) }.flatMap { line(for: $0, fills: fills, times: times) }
        let options = (last == nil ? [colour, part] : [part, colour]).compactMap { $0 }.filter { !said.contains($0.en) }
        guard let chosen = options.first(where: { $0.kind != last }) ?? options.first else { return nil }
        said.insert(chosen.en)
        last = chosen.kind
        spokeAt = now
        self.edit = nil
        return chosen
    }

    private func line(for part: WorldPack.BodyPart, fills: [Int: Tint], times: (String) -> Int) -> Line? {
        let key = Self.key(part.word), n = part.count ?? 1
        // 这个部位每一块都填了同一种颜色，才说它是什么颜色
        let tints = part.regions.map { fills[$0] }
        let first: Tint? = tints.first ?? nil
        let tint = tints.allSatisfy { $0 == first } ? first : nil
        let isKnown = times(key) >= Self.familiar
        if let tint {
            let zh = part.zh.replacingOccurrences(of: part.name, with: "\(tint.zh)的\(part.name)"), heard = [key, "color:" + tint.en]
            if n == 1 {
                let thing = "a \(tint.en) \(part.word)".replacingOccurrences(of: "a orange", with: "an orange")
                return isKnown ? Line(kind: .both, en: thing.capitalizedFirst + "!", zh: zh + "！", heard: heard)
                    : Line(kind: .part, en: "It has \(thing).", zh: "它有\(zh)。", heard: heard)
            }
            if isKnown { return Line(kind: .both, en: "\(Count.word(n) ?? "\(n)") \(tint.en) \(Count.plural(part.word))!".capitalizedFirst, zh: zh + "！", heard: heard) }
        }
        // 只有一个的，光说 "It has a tail." 没意思，等它涂满颜色再说
        guard n > 1 else { return nil }
        return Line(kind: .part, en: "It has \(Count.phrase(n, part.word)).", zh: "它有\(part.zh)。", heard: [key])
    }
}
