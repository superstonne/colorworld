import AVFoundation

/// 点按和完成时的提示音，用代码合成，不需要音频文件。iPad 静音时不出声。
@MainActor
final class Sound {
    var enabled = true { didSet { if enabled { music?.play() } else { music?.pause() } } }
    private let engine = AVAudioEngine()
    private let players = (0..<6).map { _ in AVAudioPlayerNode() }
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)
    private var next = 0
    private var ready = false
    /// 录好的声音：安装包里 sounds 文件夹下的 <名字>.m4a，用过的留着。没有这个文件就不响。
    private var clips: [String: AVAudioPlayer] = [:]
    private var music: AVAudioPlayer?
    private static let musicVolume: Float = 0.16

    private static func file(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "sounds") }
    func has(_ name: String) -> Bool { Self.file(name) != nil }

    /// 放一个录好的声音，音乐让一让。
    func play(_ name: String, volume: Float, after delay: Double = 0) {
        if Demo.isOn {
            if DemoLog.on, enabled { DemoLog.sound(name) }
            return
        }
        guard enabled, let url = Self.file(name) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        guard let player = clips[name] ?? (try? AVAudioPlayer(contentsOf: url)) else { return }
        clips[name] = player
        player.volume = volume
        player.currentTime = 0
        player.play(atTime: player.deviceCurrentTime + delay)
        music?.setVolume(Self.musicVolume * 0.4, fadeDuration: 0.2)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((delay + player.duration) * 1_000_000_000))
            self?.music?.setVolume(Self.musicVolume, fadeDuration: 1)
        }
    }

    /// 世界的背景音乐，很轻，一直循环。换世界时换掉，没有就安静。
    func startMusic(_ name: String) {
        music?.stop()
        music = nil
        guard !Demo.isOn, let url = Self.file(name), let player = try? AVAudioPlayer(contentsOf: url) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        player.numberOfLoops = -1
        player.volume = 0
        music = player
        if enabled {
            player.play()
            player.setVolume(Self.musicVolume, fadeDuration: 3)
        } else {
            player.volume = Self.musicVolume
        }
    }

    /// 从别的 App 回来：接着放。
    func resume() { if enabled { music?.play() } }

    private func start() -> Bool {
        if !ready {
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
            for player in players {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            ready = true
        }
        if !engine.isRunning { try? engine.start() }
        return engine.isRunning
    }

    /// slide 是滑到的频率，nil 表示音高不变。
    func tone(_ frequency: Double, _ duration: Double = 0.12, volume: Float = 0.16, slide: Double? = nil) {
        if Demo.isOn {
            if DemoLog.on, enabled { DemoLog.sound("tick") }
            return // 测试和截图不播提示音，孩子试玩录像只记下来
        }
        guard enabled, start(), let format else { return }
        let count = AVAudioFrameCount(duration * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = count
        var phase = 0.0
        for i in 0..<Int(count) {
            let t = Double(i) / Double(count)
            let f = slide.map { frequency * pow($0 / frequency, t) } ?? frequency
            phase += 2 * .pi * f / format.sampleRate
            let attack = min(1, Float(i) / 120) // 开头渐入，避免爆音
            samples[i] = Float(sin(phase)) * volume * attack * Float(pow(0.005, t))
        }
        let player = players[next]
        next = (next + 1) % players.count
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
    }

    /// 答对：四个往上走的音，清脆。和英语游戏里一样。
    func right() {
        if Demo.isOn {
            if DemoLog.on { DemoLog.sound("right") }
            return
        }
        for (i, f) in [784.0, 1047, 1319, 1568].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.085) { [weak self] in
                self?.tone(f, 0.32, volume: 0.18)
            }
        }
    }

    /// 不是这个：两个往下走的低音，不刺耳。
    func wrong() {
        if Demo.isOn {
            if DemoLog.on { DemoLog.sound("wrong") }
            return
        }
        tone(300, 0.2, volume: 0.24, slide: 250)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.tone(225, 0.3, volume: 0.24, slide: 180)
        }
    }

    func fanfare() {
        if Demo.isOn {
            if DemoLog.on { DemoLog.sound("fanfare") }
            return
        }
        for (i, f) in [523.0, 659, 784, 1047].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.12) { [weak self] in
                self?.tone(f, 0.22, volume: 0.18)
            }
        }
    }
}
