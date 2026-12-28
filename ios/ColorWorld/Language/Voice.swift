import Foundation

/// 念英语和中文：排好先后，交给声音的来源（LineSource）去放，告诉界面现在是谁在说。
/// 连着点时打断上一句，只念最后一个；iPad 静音时不念。
@MainActor
final class Voice {
    var enabled = true { didSet { if !enabled { stop() } } }
    /// 小动物开口后面的中文谁来说。true：主播转述（「兔子想吃苹果！」），动物只说英文；false：动物自己说（「我想吃苹果！」）。
    /// 只改这一处就能换回来，句子、声音、头像都跟着走。
    static var hostSpeaksChinese = true
    /// 声音从哪来，排在前面的先问。录好的先放，没录的那句用系统朗读。
    var sources: [any LineSource] = Demo.isOn ? [SilentSpeech()] : [RecordedSpeech(), SystemSpeech()]
    /// 这个世界里谁是什么声音。
    var cast = Cast.bundled
    /// 换人说了，或者同一个人换了一句（真的出声的那一刻）；都说完了是 nil。
    var onTurn: ((SpokenLine?) -> Void)?

    private var queue = TurnQueue()
    private weak var source: (any LineSource)?
    /// 等几秒再补的那句中文。说了别的、孩子动手了，就不补了。
    private var later: Task<Void, Never>?
    private var laterWho: Speaker?
    /// 开口前停的那一下；和说完了没人报时的保险。
    private var opening: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    /// 现在的说话人嘴张多大，0–1。头像和世界里的身体用同一个数，所以一起动、一起停。
    var mouth: Float { queue.isSounding ? min(max(source?.mouth ?? 0, 0), 1) : 0 }

    /// 小动物的话到这里为止，排着队的、等着补的中文、主播正在替它转述的都算；主播自己的照说。
    func stopRoles() {
        if (queue.waiting + [queue.playing].compactMap { $0 }).contains(where: { ($0.retells ?? $0.speaker).role != nil }) { stop() }
        if laterWho?.role != nil { cancelLater() }
    }

    /// 说一句英语，像对小朋友说话。
    /// chinese 接在后面说；给了 seconds 就先等这么久，孩子没反应才说。
    /// helper 是换个人来说中文，头像跟着换；不写就还是他自己，算同一次开口。
    /// interrupts: false 是等前面的人说完再说，两个角色一问一答时用。
    func say(_ text: String, chinese: String? = nil, after seconds: Double? = nil, as who: Speaker = .host, cue: UUID = UUID(),
             helper: (who: Speaker, cue: UUID)? = nil, interrupts: Bool = true) {
        speak(text, .english, as: who, cue: cue, interrupts: interrupts)
        guard let chinese else { return }
        let helper = helper ?? (who, cue)
        guard let seconds, interrupts else { return speak(chinese, .chinese, as: helper.who, for: who, cue: helper.cue, interrupts: false) }
        // 记的是原来说话的人：离开小动物时，替它转述的也不用说了
        laterWho = who
        later = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.speak(chinese, .chinese, as: helper.who, for: who, cue: helper.cue, interrupts: false)
        }
    }

    /// 接在正在说的英文后面，不打断它。
    func addChinese(_ text: String, as who: Speaker = .host) {
        let last = queue.waiting.last ?? queue.playing
        speak(text, .chinese, as: who, cue: last?.speaker == who ? last?.cue ?? UUID() : UUID(), interrupts: false)
    }

    /// 孩子动手了，等着补的中文不用说了。
    func cancelLater() {
        later?.cancel()
        later = nil
        laterWho = nil
    }

    /// 慢慢地只说那个词，听不懂整句时用。
    func saySlowly(_ word: String, as who: Speaker = .host) { speak(word, .english, as: who, cue: UUID(), slow: true) }

    func sayChinese(_ text: String, as who: Speaker = .host) { speak(text, .chinese, as: who, cue: UUID()) }

    /// 正在念，或者还有排着队没念的。
    var isBusy: Bool { queue.playing != nil || !queue.waiting.isEmpty }

    func stop() {
        cancelLater()
        hush()
        queue.stop()
        onTurn?(nil)
    }

    private func speak(_ text: String, _ language: SpokenLine.Language, as who: Speaker, for original: Speaker? = nil, cue: UUID, interrupts: Bool = true, slow: Bool = false) {
        if interrupts { cancelLater() }
        guard enabled, !text.isEmpty else { return }
        let line = SpokenLine(cue: cue, text: text, language: language, speaker: who, sound: cast.sound(of: who), isSlow: slow, retells: original == who ? nil : original, gap: interrupts ? 0.05 : 0.35)
        if interrupts {
            hush()
            queue.cut(in: line)
        } else {
            queue.add(line)
        }
        advance()
    }

    /// 正在放的马上停。
    private func hush() {
        opening?.cancel()
        watchdog?.cancel()
        source?.stop()
        source = nil
    }

    private func advance() {
        guard let line = queue.next() else { return }
        opening = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(line.gap * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.play(line)
        }
    }

    private func play(_ line: SpokenLine) {
        source = sources.first { one in
            one.play(line, onStart: { [weak self] in self?.started(line) }, onEnd: { [weak self] in self?.ended(line) })
        }
        guard source != nil else { return ended(line) }
        // 声音那边一直没报说完：过一阵就当说完了，头像不会卡在别人身上
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((line.seconds * 2.5 + 4) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.queue.playing?.id == line.id else { return }
            self.source?.stop()
            self.ended(line)
        }
    }

    private func started(_ line: SpokenLine) {
        if queue.started(line.id) { onTurn?(line) }
    }

    private func ended(_ line: SpokenLine) {
        guard queue.ended(line.id) else { return }
        watchdog?.cancel()
        source = nil
        if queue.onAir == nil { onTurn?(nil) }
        advance()
    }

    /// "A pink rabbit!"：颜色教过就念英文，没教过就只念名字。
    static func describe(word: String, color hex: String?, size: String? = nil) -> String {
        let words = [size, english(hex), word].compactMap { $0 }
        return words.count == 1 ? word.capitalizedFirst + "!" : article(words.joined(separator: " ")).capitalizedFirst + "!"
    }

    /// 教过的颜色的英文；白纸和没教过的没有。
    static func english(_ hex: String?) -> String? {
        guard let hex, hex != Paper.white else { return nil }
        return PaintColor.find(hex)?.en
    }

    /// 不能一个一个数的东西，说 some。
    static let uncounted: Set<String> = ["milk", "corn", "hay", "mud"]
    /// 一大片、数不了的：前面什么都不加，"That's grass!"、"Blue water!"。
    static let plain: Set<String> = ["grass", "water", "sand", "snow", "seaweed", "coral", "bunting", "treasure"]
    /// 天上只有一个的："That's the sun!"。带颜色的还是 a blue sky、a yellow sun。
    static let only: Set<String> = ["sky", "sun", "moon"]

    /// 说它是什么时用："It's milk"，不说 "It's some milk"。
    static func named(_ phrase: String) -> String {
        if let last = phrase.split(separator: " ").last, uncounted.contains(String(last)) { return phrase }
        return article(phrase)
    }

    /// "It's a ball"；积木、裤子这样成堆成双的说 "They're blocks"，一组东西说 "They're balloons"。phrase 都写一个时的样子。
    static func itIs(_ phrase: String, isMany: Bool = false) -> String {
        if isMany { return "They're " + Count.plural(phrase) }
        return (Count.isPair(phrase) ? "They're " : "It's ") + named(phrase)
    }

    /// pants、shorts 前面什么都不加。
    /// "a big bird"、"an apple"、"a unicorn"、"some milk"。
    static func article(_ phrase: String) -> String {
        if Count.isPair(phrase) { return phrase }
        if only.contains(phrase) { return "the " + phrase }
        if let last = phrase.split(separator: " ").last, plain.contains(String(last)) { return phrase }
        if let last = phrase.split(separator: " ").last, uncounted.contains(String(last)) { return "some " + phrase }
        let vowel = "aeiou".contains(phrase.first ?? "x") && !phrase.hasPrefix("uni")
        return (vowel ? "an " : "a ") + phrase
    }

    /// 「粉色的兔子」：和英文说的是同一件事，英文没说颜色，中文也不说。
    static func describeChinese(name: String, color hex: String?, size: String? = nil) -> String {
        let name = (size.flatMap { ["big": "大", "small": "小", "long": "长", "short": "短"][$0] } ?? "") + name
        guard let hex, hex != Paper.white, let c = PaintColor.find(hex), c.en != nil else { return name }
        return c.spokenName + "的" + name
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
