import Foundation

/// 读存档。读不出来的那份改个名字留着，后面存的新的不会把它盖掉。
enum SavedFile {
    static func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(type, from: data) { return saved }
        setAside(url)
        return nil
    }

    /// progress.json 改成 progress-<时间>.json。
    static func setAside(_ url: URL) {
        let name = url.deletingPathExtension().lastPathComponent + "-\(Int(Date().timeIntervalSince1970))"
        let kept = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        print("读不出来，先留着：\(url.lastPathComponent)")
        try? FileManager.default.moveItem(at: url, to: kept)
    }
}

/// 一串里有一个读不出来，只丢那一个，别的照样读。
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
