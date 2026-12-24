import AVFoundation

/// 念英语和中文。首期用 iOS 系统朗读（SPEC 第 12 节），以后换成预录音频时只换这里。
/// 连着点时打断上一句，只念最后一个；iPad 静音时不念。
@MainActor
final class Voice {
    var enabled = true
    /// 等几秒再补的那句中文。说了别的、孩子动手了，就不补了。
    private var later: Task<Void, Never>?
    private let synth = AVSpeechSynthesizer()
    private lazy var english = Self.bestVoice("en-US")
    private lazy var chinese = Self.bestVoice("zh-CN")

    /// 系统里这个语言音质最好的声音。
    private static func bestVoice(_ language: String) -> AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        return all.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }

    /// 谁在说。小动物各有各的声音：同一个系统声音，高低快慢不同。
    struct Tone: Equatable {
        var pitch: Float = 1.12
        var rate: Float = 0.38
        static let guide = Tone()

        static func animal(_ id: String) -> Tone {
            let k = (Actor.trait(.curious, of: id) - 0.75) / 0.55      // 0–1，每只固定
            return Tone(pitch: 1.3 + k * 0.4, rate: 0.36 + (1 - k) * 0.03)
        }
    }

    /// 英语：慢一点、稍高一点，像对小朋友说话。
    /// chinese 接在后面说；给了 seconds 就先等这么久，孩子没反应才说。
    func say(_ text: String, chinese: String? = nil, after seconds: Double? = nil, tone: Tone = .guide) {
        speak(text, voice: english, rate: tone.rate, pitch: tone.pitch)
        guard let chinese else { return }
        let pitch = tone == .guide ? 1.1 : tone.pitch
        guard let seconds else { return addChinese(chinese, pitch: pitch) }
        later = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.addChinese(chinese, pitch: pitch)
        }
    }

    /// 接在正在说的英文后面，不打断它。
    func addChinese(_ text: String, pitch: Float = 1.1) { speak(text, voice: chinese, rate: 0.45, pitch: pitch, interrupts: false) }

    /// 孩子动手了，等着补的中文不用说了。
    func cancelLater() {
        later?.cancel()
        later = nil
    }

    /// 慢慢地只说那个词，听不懂整句时用。
    func saySlowly(_ word: String) { speak(word, voice: english, rate: 0.26, pitch: 1.1) }

    func sayChinese(_ text: String) { speak(text, voice: chinese, rate: 0.45, pitch: 1.1) }

    func stop() {
        cancelLater()
        synth.stopSpeaking(at: .immediate)
    }

    private func speak(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float, pitch: Float, interrupts: Bool = true) {
        if interrupts { cancelLater() }
        // 演示录像：不出声，记下来，之后配音、加字幕
        if Demo.isOn {
            guard DemoLog.on, enabled, !text.isEmpty else { return }
            if interrupts { DemoLog.say(text); return }
            // 接在英文后面的中文：录像里也晚一点出现，不和英文叠在一起
            Task {
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                DemoLog.say(text)
            }
            return
        }
        guard enabled, !text.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        if interrupts { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = rate
        u.pitchMultiplier = pitch
        u.preUtteranceDelay = interrupts ? 0.05 : 0.35
        synth.speak(u)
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

    /// "a big bird"、"an apple"、"a unicorn"。
    static func article(_ phrase: String) -> String {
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
