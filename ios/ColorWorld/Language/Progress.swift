import Foundation

/// 世界解锁进度。解锁过的世界永不回收（SPEC 原则 6）。
struct Progress: Codable, Equatable {
    var unlocked: [String] = []
    /// 通过了守护者挑战的世界。
    var guarded: [String] = []
    /// 每个世界挑战过几次。
    var attempts: [String: Int] = [:]
    var current: String?
    /// 第一次打开的星空进场放过了。
    var sawIntro = false
    /// 走完过门、已经打开过一个新世界的世界。旧存档里没有。
    var doors: [String]?

    /// 这个世界的门走完过了。
    func isDone(_ world: String) -> Bool { guarded.contains(world) || doors?.contains(world) == true }
}

@MainActor
final class ProgressStore: ObservableObject {
    @Published private(set) var progress: Progress
    private let file: URL?

    init(file: URL?, first: String?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Progress.self, from: data) {
            progress = saved
        } else {
            progress = Progress()
        }
        if let first, !progress.unlocked.contains(first) { progress.unlocked.insert(first, at: 0) }
        save()
    }

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("progress.json")
    }

    func isUnlocked(_ world: String) -> Bool { progress.unlocked.contains(world) }

    func unlock(_ world: String) {
        guard !progress.unlocked.contains(world) else { return }
        progress.unlocked.append(world)
        save()
    }

    func passed(_ world: String) {
        if !progress.guarded.contains(world) { progress.guarded.append(world) }
        save()
    }

    /// 走完了这个世界的门。
    func finished(_ world: String) {
        guard progress.doors?.contains(world) != true else { return }
        progress.doors = (progress.doors ?? []) + [world]
        save()
    }

    func attempted(_ world: String) {
        progress.attempts[world, default: 0] += 1
        save()
    }

    func entered(_ world: String) {
        progress.current = world
        save()
    }

    func sawIntro() {
        progress.sawIntro = true
        save()
    }

    /// 家长区：重置全部进度（第一个世界保留）。
    func reset(first: String?) {
        progress = Progress()
        if let first { progress.unlocked = [first] }
        save()
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(progress) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
