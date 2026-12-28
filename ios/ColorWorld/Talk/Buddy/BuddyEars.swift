import AVFoundation
import Speech

/// 按住说话时的耳朵。
@MainActor
protocol BuddyHearing: AnyObject {
    func start(words: [String], level: @escaping @MainActor (Float) -> Void) throws
    /// 松开了：给出她说的话，什么也没听到是空的。
    func finish() async -> String
    func stop()
}

/// 中文、英文都只用这台 iPad 自带的识别，强制离线；缺哪一种就不开，绝不改用联网识别。
/// 录音只在内存里放到听写完，不存、不传。
///
/// 她会中英文混着说，系统一次只认一种语言，所以听两遍：说的时候听中文，松手后把同一段再听一遍英文。
/// 不同时听两种：苹果没有写明本机识别能不能同时跑两个。
@MainActor
final class BuddyEars: BuddyHearing {
    enum Trouble: Error { case notOnDevice, noInput }

    private static let recognizers = [("中文", "zh-CN"), ("英语", "en-US")].map { ($0.0, SFSpeechRecognizer(locale: Locale(identifier: $0.1))) }
    /// 这台 iPad 不能离线识别的语言，都能就是空的。
    static var missing: [String] { recognizers.filter { $0.1?.supportsOnDeviceRecognition != true }.map(\.0) }
    nonisolated static let longest = 20.0

    /// 上一次听写的详细结果，给家长中心的「试一试」看。
    private(set) var last: (zh: BuddyWire.Heard, en: BuddyWire.Heard, seconds: Double)?

    private var engine: AVAudioEngine?
    private var live: Hearing?
    private var tape = Tape()
    private var words: [String] = []

    func start(words: [String], level: @escaping @MainActor (Float) -> Void) throws {
        stop()
        guard Self.missing.isEmpty, let zh = Self.recognizers[0].1 else { throw Trouble.notOnDevice }
        self.words = words
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0)
            self.engine = engine
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Trouble.noInput }
            let live = Hearing(zh, words: words), tape = Tape()
            self.live = live
            self.tape = tape
            input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tap(into: live.request, tape, level))
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func finish() async -> String {
        guard let live, let en = Self.recognizers[1].1 else { return "" }
        let began = Date()
        closeMic()
        let zh = await live.finish()
        self.live = nil
        guard !Task.isCancelled else { return "" }
        let second = Hearing(en, words: words)
        for buffer in tape.all { second.request.append(buffer) }
        tape = Tape()
        let english = await second.finish()
        last = (zh, english, Date().timeIntervalSince(began))
        return BuddyWire.pick(zh: zh, en: english)
    }

    func stop() {
        closeMic()
        live?.cancel()
        live = nil
        tape = Tape()
    }

    private func closeMic() {
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // 还回去：小伙伴的声音和音乐用原来的方式放
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
    }

    /// 系统在录音的线程回调，闭包不能带着主线程的身份。
    private nonisolated static func tap(into request: SFSpeechAudioBufferRecognitionRequest, _ tape: Tape, _ level: @escaping @MainActor (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard tape.keep(buffer) else { return }
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<count { sum += samples[i] * samples[i] }
            let loud = (sum / Float(count)).squareRoot()
            Task { @MainActor in level(loud) }
        }
    }

    /// 留着刚说的这一段，好再听一遍英文。录音线程写、主线程读，所以上锁。
    private final class Tape: @unchecked Sendable {
        private let lock = NSLock()
        private var buffers: [AVAudioPCMBuffer] = [], seconds = 0.0
        var all: [AVAudioPCMBuffer] { lock.withLock { buffers } }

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
                return true
            }
        }
    }

    /// 一种语言的一次听写。
    @MainActor
    private final class Hearing {
        let request = SFSpeechAudioBufferRecognitionRequest()
        private var task: SFSpeechRecognitionTask?
        private var heard = BuddyWire.Heard(), isDone = false

        init(_ recognizer: SFSpeechRecognizer, words: [String]) {
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.contextualStrings = Array(words.prefix(100))
            task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] heard, isDone in
                guard let self else { return }
                if let heard { self.heard = heard }
                if isDone { self.isDone = true }
            })
        }

        /// 说完了，最多再等 3 秒；等不到最后的结果就用已经听到的。
        func finish() async -> BuddyWire.Heard {
            request.endAudio()
            for _ in 0..<60 where !isDone {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { break }
            }
            cancel()
            return heard
        }

        func cancel() {
            task?.cancel()
            task = nil
        }

        private nonisolated static func results(_ body: @escaping @MainActor (BuddyWire.Heard?, Bool) -> Void) -> (SFSpeechRecognitionResult?, Error?) -> Void {
            { result, error in
                let best = result?.bestTranscription, parts = best?.segments ?? []
                let sure = parts.isEmpty ? 0 : parts.map(\.confidence).reduce(0, +) / Float(parts.count)
                let heard = best.flatMap { $0.formattedString.isEmpty ? nil : BuddyWire.Heard(text: $0.formattedString, sure: sure) }
                let isDone = error != nil || result?.isFinal == true
                Task { @MainActor in body(heard, isDone) }
            }
        }
    }
}
