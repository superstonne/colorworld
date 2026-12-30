import AVFoundation
import Speech

/// 系统 26 的新听写。旧的那套一个字也没听出来时，拿同一段录音再听一遍。
/// 同样只在这台 iPad 上识别，没有联网识别这回事；要联网的只有一件事：第一次从苹果下载语言模型。
/// 系统 18 没有它，就只用旧的那套。
@MainActor
enum BuddyDictation {
    /// 自己报的错：1 不支持这种语言，2 模型还没下载，3 录音换不成它要的格式。
    nonisolated static let domain = "BuddyDictation"
    nonisolated static let languages = ["zh-CN", "en-US"]
    /// 听完一种语言最多等几秒。
    nonisolated static let longest = 8.0
    private static var isPreparing = false

    @available(iOS 26.0, *)
    private static func model(for language: String) async -> DictationTranscriber? {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return nil }
        return DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])
    }

    /// 把中文、英文的模型先下载好。已经有了就什么也不做；没网就算了，下次再来。
    static func prepare() async {
        guard #available(iOS 26.0, *), !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        for language in languages {
            guard let module = await model(for: language) else {
                HearingLog.add("新听写不支持 \(language)")
                continue
            }
            do {
                guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { continue }
                HearingLog.add("新听写的模型 \(language)：开始下载")
                try await request.downloadAndInstall()
                HearingLog.add("新听写的模型 \(language)：好了")
            } catch {
                let why = error as NSError
                HearingLog.add("新听写的模型 \(language)：没下载成，\(why.domain) \(why.code)")
            }
        }
    }

    static func listen(_ language: String, to buffers: [AVAudioPCMBuffer], words: [String]) async -> BuddyEars.Outcome {
        guard #available(iOS 26.0, *) else { return BuddyEars.Outcome(fault: HearingFault(domain: domain, code: 1)) }
        do { return BuddyEars.Outcome(heard: try await hear(language, buffers, words)) } catch is CancellationError {
            return BuddyEars.Outcome(isLate: true)
        } catch let fault as HearingFault {
            return BuddyEars.Outcome(fault: fault)
        } catch {
            let why = error as NSError
            return BuddyEars.Outcome(fault: HearingFault(domain: why.domain, code: why.code))
        }
    }

    @available(iOS 26.0, *)
    private static func hear(_ language: String, _ buffers: [AVAudioPCMBuffer], _ words: [String]) async throws -> BuddyWire.Heard {
        guard let module = await model(for: language) else { throw HearingFault(domain: domain, code: 1) }
        guard await AssetInventory.status(forModules: [module]) == .installed else { throw HearingFault(domain: domain, code: 2) }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]), let sound = join(buffers, as: format) else {
            throw HearingFault(domain: domain, code: 3)
        }
        let analyzer = SpeechAnalyzer(modules: [module]), context = AnalysisContext()
        context.contextualStrings = [.general: Array(words.prefix(100))]
        try await analyzer.setContext(context)
        let reading = Task { () async throws -> BuddyWire.Heard in
            var text = "", sure: [Float] = []
            for try await result in module.results where result.isFinal {
                text += String(result.text.characters)
                for run in result.text.runs {
                    if let one = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] { sure.append(Float(one)) }
                }
            }
            return BuddyWire.Heard(text: text, sure: sure.isEmpty ? 0 : sure.reduce(0, +) / Float(sure.count))
        }
        // 到时间就叫停，不让她一直等
        let watchdog = Task {
            try await Task.sleep(nanoseconds: UInt64(longest * 1_000_000_000))
            await analyzer.cancelAndFinishNow()
            reading.cancel()
        }
        defer {
            watchdog.cancel()
            reading.cancel()
        }
        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        feed.yield(AnalyzerInput(buffer: sound))
        feed.finish()
        if let end = try await analyzer.analyzeSequence(input) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await reading.value
    }

    /// 一小段一小段的录音接成一整段，换成要的采样率和声道。
    nonisolated static func join(_ buffers: [AVAudioPCMBuffer], as format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let from = buffers.first?.format, let converter = AVAudioConverter(from: from, to: format) else { return nil }
        let same = buffers.filter { $0.format == from && $0.frameLength > 0 }
        let frames = same.reduce(0.0) { $0 + Double($1.frameLength) } * format.sampleRate / from.sampleRate
        guard frames >= 1, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 4096) else { return nil }
        let pile = Pile(same)
        var problem: NSError?
        let status = converter.convert(to: out, error: &problem) { _, state in
            guard let next = pile.next() else {
                state.pointee = .endOfStream
                return nil
            }
            state.pointee = .haveData
            return next
        }
        return status != .error && out.frameLength > 0 ? out : nil
    }

    /// 转换器一段一段来要，要完就没了。
    private final class Pile: @unchecked Sendable {
        private var rest: ArraySlice<AVAudioPCMBuffer>
        init(_ all: [AVAudioPCMBuffer]) { rest = all[...] }
        func next() -> AVAudioPCMBuffer? { rest.popFirst() }
    }
}
