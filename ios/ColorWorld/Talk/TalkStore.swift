import Foundation

/// 存 TalkRecord。file 是 nil 时只在内存里（演示、测试）。
@MainActor
final class TalkStore {
    private(set) var record = TalkRecord()
    private let file: URL?

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("talk.json")
    }

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(TalkRecord.self, from: data) { record = saved }
    }

    func change(_ body: (inout TalkRecord) -> Void) {
        body(&record)
        guard let file, let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func reset() { change { $0 = TalkRecord() } }
}
