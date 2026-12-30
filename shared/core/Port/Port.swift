import Foundation

// 苹果那边住在界面或 3D 文件里、规则又要用到的几样。搬家时把它们从界面文件里拆出来，这里就不用再写一遍。

enum Ease {
    /// 0–1 的进度，两头慢、中间快。
    static func smooth(_ t: Float) -> Float {
        let k = min(max(t, 0), 1)
        return k * k * (3 - 2 * k)
    }
}

enum Paper {
    static let size = CGSize(width: 800, height: 600)
    static let white = "#ffffff"
}

enum Demo {
    static let isOn = false
}

/// 真身在安卓那边的 3D 里；规则只拿它当个记号，再问一问脾气。
final class Actor {
    enum Trait: String { case tempo, patience, sleepy, curious }

    nonisolated static func trait(_ kind: Trait, of id: String) -> Float {
        var h: UInt32 = 2_166_136_261
        for byte in (kind.rawValue + id).utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        h = (h ^ (h >> 15)) &* 0x2c1b_3c6d
        h ^= h >> 13
        let k = Float(Double(h) / 4_294_967_296)
        switch kind {
        case .tempo: return 0.92 + 0.16 * k
        case .patience, .curious: return 0.75 + 0.55 * k
        case .sleepy: return 0.5 + k
        }
    }
}

/// 出声的那一头由安卓来放（录好的文件、系统朗读），先占个位置。
@MainActor
class QuietSpeech: LineSource {
    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool { false }
    func stop() {}
    var mouth: Float { 0 }
}
final class SilentSpeech: QuietSpeech {}
final class RecordedSpeech: QuietSpeech {}
final class SystemSpeech: QuietSpeech {}

enum Toon {
    static let inkLine: Float = 0.0014, softLine: Float = 0.0012
}

/// 苹果的 Combine 里的两样。安卓的界面要知道数据变了，接上界面时在 didSet 里报一声。
protocol ObservableObject: AnyObject {}

@propertyWrapper
struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}

/// 规则里写的 Bundle.main 在安卓上就是这个：内容包解开放在哪，App 一打开先告诉它。
struct Bundle {
    nonisolated(unsafe) static var main = Bundle(root: URL(fileURLWithPath: "Resources", isDirectory: true))
    let root: URL
    var resourceURL: URL? { root }
    var bundlePath: String { root.path }

    func url(forResource name: String, withExtension ext: String?) -> URL? {
        let url = root.appendingPathComponent(ext.map { "\(name).\($0)" } ?? name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
