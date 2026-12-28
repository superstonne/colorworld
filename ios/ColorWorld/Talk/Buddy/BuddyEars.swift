import AVFoundation
import os
import Speech

/// 听她说话的耳朵。
@MainActor
protocol BuddyHearing: AnyObject {
    /// isWaiting：先开着麦克风等她开口，只留最后一小段；begin 以后才开始听写。level 给响度和这一小段有多长（秒）。
    func start(words: [String], isWaiting: Bool, level: @escaping @MainActor (Float, Double) -> Void) throws
    /// 等着的时候她开口了：从刚才那一小段接着听写。
    func begin()
    /// 她停了一下：先把听到的认出来，也许就说完了。只在 iPad 上算，不去问中转。
    func hurry()
    /// 她又接着说了：刚才先认的作废，从头连着听。
    func goOn()
    /// 松开了：给出她说的话。没说话、没听清是空的；系统的听写根本没工作就抛出 HearingFault。
    func finish() async throws -> String
    func stop()
}

/// 系统听写报的错，原样留着。
struct HearingFault: Error, Equatable {
    var domain: String
    var code: Int

    /// 没人说话、没听出字、我们自己停的，不算听写坏了。
    var isCalm: Bool { [203, 216, 301, 1110].contains(code) }
    /// 系统的「启用听写」关着。这时系统照样说支持离线识别，一用才报错。
    var isClosed: Bool { domain == "kLSRErrorDomain" && code == 201 }

    /// 给家长看的话。
    var advice: String {
        let how = "请到系统「设置 → 通用 → 键盘」里打开「启用听写」，加上中文和英语键盘，连着 Wi-Fi 等几分钟，再到下面「试一试离线听写」说一句。"
        return isClosed ? "系统的「启用听写」没有打开，所以小伙伴听不到她说话。" + how + "要是本来就开着，也可能是「屏幕使用时间」里的内容限制关掉了 Siri 与听写。" : "系统的离线听写没能工作（\(domain) \(code)），所以小伙伴听不到她说话。" + how
    }
}

/// 每次听写怎么样了：什么时候、多长、多响、听出几个字、报了什么错。绝不写她说了什么。只存在这台 iPad 里，留最近 40 条。
enum HearingLog {
    static let key = "buddyHearing"
    private static let log = Logger(subsystem: "com.colorworld.app", category: "hearing")
    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ text: String) {
        log.notice("\(text, privacy: .public)")
        UserDefaults.standard.set(Array((lines + [Date().ISO8601Format() + " " + text]).suffix(40)), forKey: key)
    }
}

/// 中文、英文都只用这台 iPad 自带的识别，强制离线；缺哪一种就不开，绝不改用联网识别。
/// 录音只在内存里放到听写完，不存、不传。
///
/// 她会中英文混着说，系统一次只认一种语言，所以中文、英文各听一遍，边说边同时听。
/// 苹果没有写明本机识别能不能同时跑两个：有一种被挤掉，就从头补听，以后改成先中文后英文。
@MainActor
final class BuddyEars: BuddyHearing {
    enum Trouble: Error { case notOnDevice, noInput }

    private static let recognizers = [("中文", "zh-CN"), ("英语", "en-US")].map { ($0.0, SFSpeechRecognizer(locale: Locale(identifier: $0.1))) }
    /// 这台 iPad 不能离线识别的语言，都能就是空的。
    static var missing: [String] { recognizers.filter { $0.1?.supportsOnDeviceRecognition != true }.map(\.0) }
    nonisolated static let longest = 20.0

    /// 一种语言听下来的结果。isLate：等到时间了，系统还没给最后的结果。
    struct Outcome: Equatable {
        var heard = BuddyWire.Heard()
        var fault: HearingFault?
        var isLate = false

        var brief: String {
            var parts = ["\(heard.text.count) 字"]
            if let fault { parts.append("错误 \(fault.domain) \(fault.code)") }
            if isLate { parts.append("等不到结果") }
            return parts.joined(separator: "，")
        }
    }

    /// 上一次听写的详细结果，给家长中心的「试一试」看。peak 是最响的时候，0–1，没换算过。
    private(set) var last: (zh: Outcome, en: Outcome, seconds: Double, peak: Float)?
    /// 比这还轻，等于没录到声音。
    nonisolated static let quiet: Float = 0.0005

    /// 两种语言都没听出字、又真的报了错，才算听写坏了；听出一种就能用。
    nonisolated static func fault(zh: Outcome, en: Outcome) -> HearingFault? {
        guard zh.heard.text.isEmpty, en.heard.text.isEmpty else { return nil }
        let real = [zh.fault, en.fault].compactMap { $0 }.filter { !$0.isCalm }
        return real.first { $0.isClosed } ?? real.first
    }

    /// 录到的响度换成圆钮外圈的大小，0–1：小声说话也看得出在动。
    nonisolated static func swell(_ loud: Float) -> Float { min(max((20 * log10(max(loud, 0.000_01)) + 55) / 40, 0), 1) }

    /// 旧的那套刚刚坏过、新的能用：以后直接用新的，不让她等两遍。
    private static var prefersNew = false

    private var engine: AVAudioEngine?
    private var changes: NSObjectProtocol?
    /// 她开口了，正在边说边听写。
    private var isBegun = false
    private var live: (zh: Hearing, en: Hearing?)?
    /// 还没完的听写，作废时一起停。
    private var busy: [Hearing] = []
    /// 先认的那一次。
    private var early: Task<(zh: Outcome, en: Outcome), Never>?
    /// 中文、英语同时听写。苹果没写明行不行；试出来不行，就改回说完再听一遍英语。
    private static var canPair = true
    private var tape = Tape()
    private var words: [String] = []

    func start(words: [String], isWaiting: Bool, level: @escaping @MainActor (Float, Double) -> Void) throws {
        stop()
        guard Self.missing.isEmpty else { throw Trouble.notOnDevice }
        let began = Date()
        self.words = words
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0)
            self.engine = engine
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Trouble.noInput }
            let tape = Tape()
            self.tape = tape
            if !isWaiting { begin() }
            input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tap(into: tape, level))
            engine.prepare()
            try engine.start()
            // 换成录音模式后，系统可能过一会儿才切好，那一下会把录音停掉：再打开
            changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.resume() }
            }
            HearingLog.add((isWaiting ? "等她开口：" : "开始：") + String(format: "开麦用了 %.2f 秒，", Date().timeIntervalSince(began)) + "\(Int(format.sampleRate)) Hz，\(format.channelCount) 声道，提示词 \(min(words.count, 100)) 个")
        } catch {
            let why = error as NSError
            HearingLog.add("打不开：\(why.domain) \(why.code)")
            stop()
            throw error
        }
    }

    func begin() {
        guard !isBegun else { return }
        isBegun = true
        plug()
    }

    /// 接上听写：录好的先补给它，后面的边录边给。
    private func plug() {
        // 新听写是整段认的，等停下来再说
        guard !Self.prefersNew, let zh = Self.recognizers[0].1, let en = Self.recognizers[1].1 else { return tape.feed([]) }
        let first = Hearing(zh, words: words), second = Self.canPair ? Hearing(en, words: words) : nil
        live = (first, second)
        busy = [first, second].compactMap { $0 }
        tape.feed(busy.map(\.request))
    }

    func hurry() {
        guard isBegun, early == nil else { return }
        let pair = live, sound = tape.all, peak = tape.peak
        live = nil
        tape.feed([], again: false)
        early = Task { await read(pair, sound, peak: peak) }
    }

    func goOn() {
        guard isBegun, early != nil else { return }
        drop()
        plug()
    }

    /// 正在认的都不要了。
    private func drop() {
        early?.cancel()
        early = nil
        live = nil
        for one in busy { one.cancel() }
        busy = []
    }

    func finish() async throws -> String {
        guard isBegun else {
            stop()
            return ""
        }
        let began = Date(), isEarly = early != nil
        closeMic()
        hurry()
        guard let early else { return "" }
        let length = tape.length, peak = tape.peak
        let (zh, english) = await early.value
        guard !Task.isCancelled else { return "" }
        drop()
        isBegun = false
        tape = Tape()
        let seconds = Date().timeIntervalSince(began)
        last = (zh, english, seconds, peak)
        HearingLog.add(String(format: "结束：录了 %.1f 秒，最响 %.4f，又等了 %.2f 秒出字", length, peak, seconds)
            + (isEarly ? "（停顿时先认好的）" : "") + (Self.prefersNew ? "，新听写" : Self.canPair ? "，中英同时" : "，先中后英") + "；中文 \(zh.brief)；英语 \(english.brief)")
        if let fault = Self.fault(zh: zh, en: english) { throw fault }
        return BuddyWire.pick(zh: zh.heard, en: english.heard)
    }

    /// 这一段录音，中文、英语各是什么。
    private func read(_ pair: (zh: Hearing, en: Hearing?)?, _ sound: [AVAudioPCMBuffer], peak: Float) async -> (zh: Outcome, en: Outcome) {
        var zh = Outcome(), english = Outcome()
        if let pair {
            pair.zh.end()
            pair.en?.end()
            zh = await pair.zh.finish()
            if let second = pair.en {
                english = await second.finish()
                guard !Task.isCancelled else { return (zh, english) }
                let isClosed = zh.fault?.isClosed == true || english.fault?.isClosed == true
                let isStuck = zh.isLate && zh.heard.text.isEmpty || english.isLate && english.heard.text.isEmpty
                if !isClosed, pair.zh.wasCut || second.wasCut || isStuck {
                    HearingLog.add("中英不能同时听写，改成先中后英：中文 \(zh.brief)；英语 \(english.brief)")
                    Self.canPair = false
                    if pair.zh.wasCut { zh = await again(0, sound) }
                    if second.wasCut, !Task.isCancelled { english = await again(1, sound) }
                }
            } else if !Task.isCancelled {
                english = await again(1, sound)
            }
        }
        guard !Task.isCancelled else { return (zh, english) }
        let before = (zh: zh, en: english), wasNew = Self.prefersNew
        // 旧的一个字也没听出来，可是录到了声音：用系统 26 的新听写再听一遍
        guard zh.heard.text.isEmpty, english.heard.text.isEmpty, peak >= Self.quiet else { return before }
        let old = Self.fault(zh: zh, en: english)
        if !wasNew { HearingLog.add("旧听写没听出来：中文 \(zh.brief)；英语 \(english.brief)。换新听写") }
        zh = await BuddyDictation.listen("zh-CN", to: sound, words: words)
        guard !Task.isCancelled else { return before }
        english = await BuddyDictation.listen("en-US", to: sound, words: words)
        guard !Task.isCancelled else { return before }
        guard zh.heard.text.isEmpty, english.heard.text.isEmpty else {
            if old != nil { Self.prefersNew = true }
            return (zh, english)
        }
        // 新的也不行：下次还从旧的试起；模型没下载就趁现在下载
        Self.prefersNew = false
        Task { await BuddyDictation.prepare() }
        HearingLog.add("新听写没听出来：中文 \(zh.brief)；英语 \(english.brief)")
        // 是坏了还是没听清，照旧的那套算：新的没下载好模型，不能说成听写坏了
        return wasNew ? (zh, english) : before
    }

    /// 同一段录音，用一种语言从头听一遍。
    private func again(_ which: Int, _ sound: [AVAudioPCMBuffer]) async -> Outcome {
        guard let recognizer = Self.recognizers[which].1 else { return Outcome() }
        let one = Hearing(recognizer, words: words)
        busy.append(one)
        for buffer in sound { one.request.append(buffer) }
        return await one.finish()
    }

    func stop() {
        closeMic()
        drop()
        isBegun = false
        tape = Tape()
    }

    /// 按着说话的时候录音被系统停了：接着录。
    private func resume() {
        guard let engine, !engine.isRunning else { return }
        engine.prepare()
        do {
            try engine.start()
            HearingLog.add("录音被系统停过一次，又打开了")
        } catch {
            let why = error as NSError
            HearingLog.add("录音被系统停了，打不开：\(why.domain) \(why.code)")
        }
    }

    private func closeMic() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // 还回去：小伙伴的声音和音乐用原来的方式放
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
    }

    /// 系统在录音的线程回调，闭包不能带着主线程的身份。
    private nonisolated static func tap(into tape: Tape, _ level: @escaping @MainActor (Float, Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard tape.keep(buffer) else { return }
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<count { sum += samples[i] * samples[i] }
            let loud = (sum / Float(count)).squareRoot(), seconds = Double(count) / buffer.format.sampleRate
            tape.note(loud)
            Task { @MainActor in level(loud, seconds) }
        }
    }

    /// 留着刚说的这一段，好再听一遍英文。录音线程写、主线程读，所以上锁。
    private final class Tape: @unchecked Sendable {
        private let lock = NSLock()
        private var buffers: [AVAudioPCMBuffer] = [], seconds = 0.0, loudest: Float = 0
        var all: [AVAudioPCMBuffer] { lock.withLock { buffers } }
        var length: Double { lock.withLock { seconds } }
        var peak: Float { lock.withLock { loudest } }

        /// 正在听写的，边录边给。
        private var requests: [SFSpeechAudioBufferRecognitionRequest] = []
        /// 还在等她开口：只留最后一小段，免得丢了第一个字。
        private var isWaiting = true
        private static let before = 0.8

        /// again：录好的先补给它们。
        func feed(_ new: [SFSpeechAudioBufferRecognitionRequest], again: Bool = true) {
            lock.withLock {
                isWaiting = false
                if again { for one in new { for buffer in buffers { one.append(buffer) } } }
                requests = new
            }
        }

        func note(_ loud: Float) { lock.withLock { loudest = max(loudest, loud) } }

        /// 太长了就不再收，返回 false。
        func keep(_ buffer: AVAudioPCMBuffer) -> Bool {
            guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return false }
            copy.frameLength = buffer.frameLength
            let from = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for (a, b) in zip(from, to) { if let source = a.mData, let target = b.mData { memcpy(target, source, Int(min(a.mDataByteSize, b.mDataByteSize))) } }
            return lock.withLock {
                guard seconds < BuddyEars.longest else { return false }
                seconds += Double(buffer.frameLength) / buffer.format.sampleRate
                buffers.append(copy)
                for one in requests { one.append(copy) }
                if isWaiting {
                    while let first = buffers.first, buffers.count > 1 {
                        let long = Double(first.frameLength) / first.format.sampleRate
                        guard seconds - long >= Self.before else { break }
                        buffers.removeFirst()
                        seconds -= long
                    }
                }
                return true
            }
        }
    }

    /// 一种语言的一次听写。
    @MainActor
    private final class Hearing {
        let request = SFSpeechAudioBufferRecognitionRequest()
        private var task: SFSpeechRecognitionTask?
        private var out = Outcome(), isDone = false, isAsked = false
        /// 还没说完就被系统停了：多半是另一种语言同时在听，挤掉了它。
        private(set) var wasCut = false

        init(_ recognizer: SFSpeechRecognizer, words: [String]) {
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            // 不用 .dictation：系统的「启用听写」关着时，有人遇到它直接报 201，换成不指定就能用
            request.taskHint = .unspecified
            request.contextualStrings = Array(words.prefix(100))
            task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] heard, fault, isDone in
                guard let self else { return }
                if let heard { self.out.heard = heard }
                if let fault, !self.isDone {
                    self.out.fault = fault
                    self.wasCut = !self.isAsked && fault.code != 1110      // 1110 是没听到说话
                }
                if isDone { self.isDone = true }
            })
        }

        /// 说完了，最多再等 3 秒；等不到最后的结果就用已经听到的。一个字都还没有就等到 6 秒：第一次用，系统要先把模型读进来。
        func finish() async -> Outcome {
            end()
            for n in 0..<120 where !isDone && (n < 60 || out.heard.text.isEmpty) {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { break }
            }
            out.isLate = !isDone
            cancel()
            return out
        }

        /// 没有更多声音了，给最后的结果吧。
        func end() {
            guard !isAsked else { return }
            isAsked = true
            request.endAudio()
        }

        func cancel() {
            isAsked = true
            task?.cancel()
            task = nil
        }

        private nonisolated static func results(_ body: @escaping @MainActor (BuddyWire.Heard?, HearingFault?, Bool) -> Void) -> (SFSpeechRecognitionResult?, Error?) -> Void {
            { result, error in
                let best = result?.bestTranscription, parts = best?.segments ?? []
                let sure = parts.isEmpty ? 0 : parts.map(\.confidence).reduce(0, +) / Float(parts.count)
                let heard = best.flatMap { $0.formattedString.isEmpty ? nil : BuddyWire.Heard(text: $0.formattedString, sure: sure) }
                let fault = error.map { $0 as NSError }.map { HearingFault(domain: $0.domain, code: $0.code) }
                let isDone = error != nil || result?.isFinal == true
                Task { @MainActor in body(heard, fault, isDone) }
            }
        }
    }
}
