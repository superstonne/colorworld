import AVFoundation
import CryptoKit

/// 录好的台词，排在系统朗读前面。没录的那句返回 false，自动改用系统朗读。
/// 文件在 Resources/voices/<谁>/<编号>.m4a，要录哪些由 tools/voice-lines.py 从内容包里列出来，代码里不写死任何世界。
@MainActor
final class RecordedSpeech: NSObject, LineSource {
    private let folder: URL?
    private var now: (player: AVAudioPlayer, onEnd: @MainActor () -> Void)?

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
    func file(for line: SpokenLine) -> URL? {
        let who = line.sound.name ?? line.speaker.role ?? "host"
        let name = Self.number(line.text, language: line.language, slow: line.isSlow) + ".m4a"
        return [who, Self.shared].lazy.compactMap { self.folder?.appendingPathComponent($0).appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool {
        guard let url = file(for: line), let player = try? AVAudioPlayer(contentsOf: url) else { return false }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        player.isMeteringEnabled = true
        player.delegate = self
        guard player.play() else { return false }
        now = (player, onEnd)
        let id = ObjectIdentifier(player)
        // 约好的：不在 play 里直接叫，等这一轮走完
        Task { [weak self] in
            guard let self, self.isNow(id) else { return }
            onStart()
        }
        return true
    }

    func stop() {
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
        done()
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
