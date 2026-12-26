import AVFoundation
import Speech

/// 听孩子说话的耳朵。测试和截图时换成假的。
@MainActor
protocol Ears: AnyObject {
    /// 开始听。words 是可能会说的词；heard 给几种听写结果；level 给音量和这一小段有多长（秒）。
    func start(words: [String], heard: @escaping @MainActor ([String]) -> Void, level: @escaping @MainActor (Float, Double) -> Void) throws
    func stop()
}

/// 用苹果的语音识别听，声音只在这台 iPad 里处理：不上传，不存录音，听完就丢。
/// 这台 iPad 不能在本机识别时一律不开麦克风，绝不改用联网识别。
@MainActor
final class Listener: Ears {
    enum Trouble: Error { case notOnDevice, noInput }

    private static let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    /// 这台 iPad 能不能在本机识别英语。
    static var isSupported: Bool { recognizer?.supportsOnDeviceRecognition == true }
    static var isAllowed: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }

    /// 识别连着几次没能工作（例如系统关了听写）。听到过字就归零。
    private(set) var failures = 0
    /// 正占着麦克风。
    private var isOpen = false
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    /// 请家长同意用麦克风和语音识别。
    static func ask() async -> Bool {
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        return await speechPermission()
    }

    // 下面几个 nonisolated 的：系统在别的线程回调，闭包不能带着主线程的身份
    private nonisolated static func speechPermission() async -> Bool {
        await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
    }

    func start(words: [String], heard: @escaping @MainActor ([String]) -> Void, level: @escaping @MainActor (Float, Double) -> Void) throws {
        stop()
        guard let recognizer = Self.recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else { throw Trouble.notOnDevice }
        let session = AVAudioSession.sharedInstance()
        isOpen = true
        do {
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Trouble.noInput }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.taskHint = .confirmation      // 等的是一两个词
            request.contextualStrings = Array(words.prefix(100))
            self.engine = engine
            self.request = request
            task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] lines, failed in
                guard let self, self.request === request else { return }
                if !lines.isEmpty {
                    self.failures = 0
                    heard(lines)
                } else if failed {
                    self.failures += 1
                }
            })
            // 不写死格式：刚接上、拔掉耳机时格式会变，对不上系统会直接让 App 退出
            input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tap(into: request, level: level))
            engine.prepare()
            try engine.start()
        } catch {
            failures += 1
            stop()
            throw error
        }
    }

    func stop() {
        guard isOpen else { return }
        isOpen = false
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        request?.endAudio()
        task?.cancel()
        engine = nil
        request = nil
        task = nil
        // 还回去：朗读和音乐接着用原来的方式放
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
    }

    private nonisolated static func results(_ body: @escaping @MainActor ([String], Bool) -> Void) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let lines = result?.transcriptions.map(\.formattedString) ?? []
            let failed = error.map { !isCalm($0 as NSError) } ?? false
            Task { @MainActor in body(lines, failed) }
        }
    }

    /// 没人说话、我们自己停的，不算识别坏了。
    private nonisolated static func isCalm(_ error: NSError) -> Bool { [203, 216, 301, 1110].contains(error.code) }

    private nonisolated static func tap(into request: SFSpeechAudioBufferRecognitionRequest,
                                        level: @escaping @MainActor (Float, Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<count { sum += samples[i] * samples[i] }
            let loud = (sum / Float(count)).squareRoot(), seconds = Double(count) / buffer.format.sampleRate
            Task { @MainActor in level(loud, seconds) }
        }
    }
}

/// 演示和测试用的耳朵：不碰麦克风，过一会儿「听到」准备好的话。
@MainActor
final class PretendEars: Ears {
    var lines: [String]
    var after: Double
    private var run: Task<Void, Never>?

    init(_ lines: [String], after: Double) {
        self.lines = lines
        self.after = after
    }

    func start(words: [String], heard: @escaping @MainActor ([String]) -> Void, level: @escaping @MainActor (Float, Double) -> Void) throws {
        run?.cancel()
        run = Task { [lines, after] in
            var time = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled else { return }
                time += 0.05
                let isTalking = !lines.isEmpty && time > after && time < after + 0.6
                level(isTalking ? 0.12 : 0.004, 0.05)
                if time > after + 0.6, !lines.isEmpty { heard(lines) }
            }
        }
    }

    func stop() { run?.cancel() }
}
