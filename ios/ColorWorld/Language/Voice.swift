import AVFoundation

/// 念英语和中文。首期用 iOS 系统朗读（SPEC 第 12 节），以后换成预录音频时只换这里。
/// 连着点时打断上一句，只念最后一个；iPad 静音时不念。
@MainActor
final class Voice {
    var enabled = true
    /// 每说一句英语都告诉界面（引导角色的气泡显示这句话）。
    var onSay: ((String) -> Void)?
    private let synth = AVSpeechSynthesizer()
    private lazy var english = Self.bestVoice("en-US")
    private lazy var chinese = Self.bestVoice("zh-CN")

    /// 系统里这个语言音质最好的声音。
    private static func bestVoice(_ language: String) -> AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        return all.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }

    /// 英语：慢一点、稍高一点，像对小朋友说话。
    func say(_ text: String) {
        if enabled, !text.isEmpty { onSay?(text) }
        speak(text, voice: english, rate: 0.38, pitch: 1.12)
    }

    /// 慢慢地只说那个词，听不懂整句时用。
    func saySlowly(_ word: String) { speak(word, voice: english, rate: 0.26, pitch: 1.1) }

    func sayChinese(_ text: String) { speak(text, voice: chinese, rate: 0.45, pitch: 1.1) }

    func stop() { synth.stopSpeaking(at: .immediate) }

    private func speak(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float, pitch: Float) {
        // 演示录像：不出声，记下来，之后配音、加字幕
        if Demo.isOn {
            if DemoLog.on, enabled, !text.isEmpty { DemoLog.say(text) }
            return
        }
        guard enabled, !text.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = rate
        u.pitchMultiplier = pitch
        u.preUtteranceDelay = 0.05
        synth.speak(u)
    }

    /// "A pink rabbit!"：颜色教过就念英文，没教过就只念名字。
    static func describe(word: String, color hex: String?) -> String {
        guard let hex, hex != Paper.white, let en = PaintColor.find(hex)?.en else { return word.capitalizedFirst + "!" }
        let phrase = "\(en) \(word)"
        let article = "aeiou".contains(phrase.first ?? "x") ? "An" : "A"
        return "\(article) \(phrase)!"
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
