import AVFoundation
import CryptoKit

/// 录好的台词，排在系统朗读前面。没录的那句返回 false，自动改用系统朗读。
/// 文件在 Resources/voices/<谁>/<编号>.m4a，要录哪些由 tools/voice-lines.py 从内容包里列出来，代码里不写死任何世界。
@MainActor
final class RecordedSpeech: NSObject, LineSource {
    private let folder: URL?
    private var now: (player: AVAudioPlayer, onEnd: @MainActor () -> Void)?
    /// 整句没录、拆开放的时候，后面还有哪几段。
    private var rest: [URL] = []
    private var next: Task<Void, Never>?

    /// folder 只在测试里换。
    init(folder: URL? = Bundle.main.url(forResource: "voices", withExtension: nil)) {
        self.folder = folder
        super.init()
    }

    /// 文件名，和 tools/voice-lines.py 的 number 一样。
    nonisolated static func number(_ text: String, language: SpokenLine.Language, slow: Bool = false) -> String {
        let key = "\(language.rawValue)|\(slow ? "slow" : "normal")|\(text)"
        return SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 大家共用的那个声音放在这个文件夹。
    nonisolated static let shared = "shared"

    /// 这个人用哪个声音：cast.json 里写了 name 就用它，没写用元素 id，主播是 host。他自己没录过这句，就用大家共用的。
    func file(for line: SpokenLine) -> URL? { file(line.text, for: line) }

    /// 要放的录音，一段接一段。整句录过就是一段；没录的英文拆开看，每一段都录过才算，差一段也不行。
    func files(for line: SpokenLine) -> [URL] {
        if let whole = file(for: line) { return [whole] }
        guard line.language == .english, !line.isSlow else { return [] }
        return parts(line.text, for: line) ?? []
    }

    private func parts(_ text: String, for line: SpokenLine) -> [URL]? {
        let pieces = Self.pieces(text)
        guard !pieces.isEmpty else { return nil }
        var all: [URL] = []
        for piece in pieces {
            if let one = file(piece, for: line) { all.append(one) } else if let more = parts(piece, for: line) { all += more } else { return nil }
        }
        return all
    }

    /// 怎么拆，和 tools/voice-lines.py 的 pieces 一样："Look! A blue cat!" 拆成两句，"Red, blue!" 拆成 "Red!" "Blue!"。拆不开的是空的。
    nonisolated static func pieces(_ text: String) -> [String] {
        let ends: Set<Character> = [".", "!", "?"]
        var parts: [String] = [], part = ""
        for letter in text {
            // 上一句的标点完了，又来了别的字：新的一句
            if let last = part.last, ends.contains(last), !ends.contains(letter) {
                parts.append(part)
                part = ""
            }
            if !part.isEmpty || letter != " " { part.append(letter) }
        }
        if let last = part.last, ends.contains(last) { parts.append(part) }
        if parts.count > 1 { return parts }
        guard text.contains(","), text.hasSuffix("!") else { return [] }
        return text.dropLast().split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces).capitalizedFirst + "!" }
    }

    private func file(_ text: String, for line: SpokenLine) -> URL? {
        let who = line.sound.name ?? line.speaker.role ?? "host"
        let name = Self.number(text, language: line.language, slow: line.isSlow) + ".m4a"
        return [who, Self.shared].lazy.compactMap { self.folder?.appendingPathComponent($0).appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool {
        let urls = files(for: line)
        guard let first = urls.first else { return false }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        guard let player = start(first, onEnd: onEnd) else { return false }
        rest = Array(urls.dropFirst())
        let id = ObjectIdentifier(player)
        // 约好的：不在 play 里直接叫，等这一轮走完
        Task { [weak self] in
            guard let self, self.isNow(id) else { return }
            onStart()
        }
        return true
    }

    private func start(_ url: URL, onEnd: @escaping @MainActor () -> Void) -> AVAudioPlayer? {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.isMeteringEnabled = true
        player.delegate = self
        guard player.play() else { return nil }
        now = (player, onEnd)
        return player
    }

    func stop() {
        next?.cancel()
        rest = []
        now?.player.stop()
        now = nil
    }

    var mouth: Float {
        guard let player = now?.player, player.isPlaying else { return 0 }
        player.updateMeters()
        return Self.open(decibels: player.averagePower(forChannel: 0))
    }

    /// 录音都调到差不多响：-38 分贝以下当没声音，-14 分贝张到最大。
    nonisolated static func open(decibels: Float) -> Float { min(max((decibels + 38) / 24, 0), 1) }

    private func isNow(_ id: ObjectIdentifier) -> Bool { now.map { ObjectIdentifier($0.player) == id } ?? false }

    private func finished(_ id: ObjectIdentifier) {
        guard isNow(id), let done = now?.onEnd else { return }
        now = nil
        guard !rest.isEmpty else { return done() }
        let url = rest.removeFirst()
        // 两段中间停一下，像一句话里的停顿
        next = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.start(url, onEnd: done) == nil else { return }
            self.rest = []
            done()
        }
    }
}

extension RecordedSpeech: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id) }
    }
}
