import AVFoundation

/// iOS 系统朗读：什么都会说，排在最后兜底。
@MainActor
final class SystemSpeech: NSObject, LineSource {
    private let synth = AVSpeechSynthesizer()
    private lazy var voices: [SpokenLine.Language: AVSpeechSynthesisVoice?] = [.english: Self.bestVoice("en-US"), .chinese: Self.bestVoice("zh-CN")]
    private var now: (utterance: AVSpeechUtterance, line: SpokenLine, onStart: @MainActor () -> Void, onEnd: @MainActor () -> Void)?
    /// 正在念的词：几个字母、什么时候开始的。
    private var word: (letters: Int, at: Date)?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// 系统里这个语言音质最好的声音。
    private static func bestVoice(_ language: String) -> AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        return all.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }

    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        let u = AVSpeechUtterance(string: line.text)
        u.voice = voices[line.language] ?? nil
        // 中文本来就念得慢一些，快一点才自然
        u.rate = line.isSlow ? 0.26 : line.language == .chinese ? 0.45 : line.sound.rate
        u.pitchMultiplier = line.sound.pitch
        now = (u, line, onStart, onEnd)
        word = nil
        synth.speak(u)
        return true
    }

    func stop() {
        now = nil
        word = nil
        synth.stopSpeaking(at: .immediate)
    }

    var mouth: Float {
        guard let now, let word else { return 0 }
        return Lips.open(at: Date().timeIntervalSince(word.at) / (now.line.isSlow ? 1.5 : 1), letters: word.letters, chinese: now.line.language == .chinese)
    }

    private func isNow(_ id: ObjectIdentifier) -> Bool { now.map { ObjectIdentifier($0.utterance) == id } ?? false }

    private func began(_ id: ObjectIdentifier) {
        guard isNow(id) else { return }
        now?.onStart()
    }

    private func reached(_ letters: Int, _ id: ObjectIdentifier) {
        guard isNow(id) else { return }
        word = (letters, Date())
    }

    private func finished(_ id: ObjectIdentifier) {
        guard isNow(id), let done = now?.onEnd else { return }
        now = nil
        word = nil
        done()
    }
}

extension SystemSpeech: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.began(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance), letters = range.length
        Task { @MainActor in self.reached(letters, id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    /// 来电话这些情况系统自己停的，也算说完了。
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }
}

/// 演示录像用：不出声，按字数算时间，头像、嘴和动作照样走；说了什么写进 DemoLog，之后配音、加字幕。
@MainActor
final class SilentSpeech: LineSource {
    private var now: (line: SpokenLine, at: Date)?
    private var timer: Task<Void, Never>?

    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool {
        if DemoLog.on { DemoLog.say(line.text, by: line.speaker) }
        now = (line, Date())
        timer = Task { [weak self] in
            onStart()
            try? await Task.sleep(nanoseconds: UInt64(line.seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.now = nil
            onEnd()
        }
        return true
    }

    func stop() {
        timer?.cancel()
        now = nil
    }

    var mouth: Float { now.map { Lips.open(at: Date().timeIntervalSince($0.at), in: $0.line) } ?? 0 }
}
