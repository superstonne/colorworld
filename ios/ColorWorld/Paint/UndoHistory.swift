import UIKit

/// 一张画的撤销记录，不限步数。
/// 每一笔只存它碰过的那一小块原来的样子，压缩后写进临时文件；内存里只留最近几步。
@MainActor
final class UndoHistory {
    struct Step {
        /// 改了颜色的块和原来的颜色。
        var fills: [(key: String, previous: String?)] = []
        var brush: (patch: BrushPatch, hadBrush: Bool)?
        /// 这一步之前碰过的块。
        var painted: Set<String> = []
    }

    static let keptInMemory = 20
    private(set) var steps: [Step] = []

    func push(_ step: Step) {
        step.brush?.patch.store()
        steps.append(step)
        if steps.count > Self.keptInMemory {
            steps[steps.count - 1 - Self.keptInMemory].brush?.patch.release()
        }
    }

    func pop() -> Step? { steps.popLast() }

    /// 离开这张画或内存紧张时调用；需要时会从文件读回来。
    func releaseMemory() {
        for step in steps { step.brush?.patch.release() }
    }

    /// 上次运行留下的记录没用了，启动时清掉。
    static func clearFiles() { try? FileManager.default.removeItem(at: BrushPatch.folder) }
}

/// 笔迹层上一小块矩形原来的像素。
@MainActor
final class BrushPatch {
    nonisolated static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("undo", isDirectory: true)
    private static let queue = DispatchQueue(label: "undo-files")

    /// 位图坐标，原点在左下角。
    private let rect: CGRect
    private let file: URL
    private var data: Data?
    private var isWritten = false
    private var isReleased = false

    /// image 是这一笔之前的整张笔迹；nil 表示原来是空的。
    init(image: CGImage?, rect: CGRect) {
        self.rect = rect
        file = Self.folder.appendingPathComponent(UUID().uuidString)
        guard let image, let context = Self.makeContext(rect) else { return }
        context.draw(image, in: CGRect(x: -rect.minX, y: -rect.minY,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let bytes = context.data else { return }
        let raw = NSData(bytes: bytes, length: context.bytesPerRow * context.height)
        data = (try? raw.compressed(using: .lz4)) as Data?
    }

    deinit {
        let file = file
        Self.remove(file)
    }

    nonisolated private static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file) }

    private static func makeContext(_ rect: CGRect) -> CGContext? {
        let context = Paper.makeContext(width: Int(rect.width), height: Int(rect.height))
        context?.interpolationQuality = .none
        return context
    }

    func store() {
        guard let data else { return }
        let file = file
        Self.queue.async { [weak self] in
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            guard (try? data.write(to: file)) != nil else { return } // 写不进去就一直留在内存里
            DispatchQueue.main.async {
                guard let self else {
                    Self.remove(file)
                    return
                }
                self.isWritten = true
                if self.isReleased { self.data = nil }
            }
        }
    }

    func release() {
        isReleased = true
        if isWritten { data = nil }
    }

    private func readFile() -> Data? { try? Data(contentsOf: file) }

    /// 把这一块恢复成原来的样子。
    func restore(to context: CGContext) {
        context.clear(rect)
        let saved = data == nil && isWritten ? readFile() : data
        guard let packed = saved,
              let raw = try? (packed as NSData).decompressed(using: .lz4),
              let patch = Self.makeContext(rect), let bytes = patch.data,
              raw.length == patch.bytesPerRow * patch.height
        else { return }
        raw.getBytes(bytes, length: raw.length)
        guard let image = patch.makeImage() else { return }
        context.saveGState()
        context.interpolationQuality = .none
        context.draw(image, in: rect)
        context.restoreGState()
    }
}
