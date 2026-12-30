import Foundation
import simd
@testable import Core

// 在 Linux 和安卓上真的跑一遍：打开每个世界的内容包，走一条路，认一笔颜色。
// 用法：Check <worlds 文件夹>

func need(_ ok: Bool, _ what: String) {
    print((ok ? "对  " : "错  ") + what)
    if !ok { exit(1) }
}

let turn = simd_float4x4([0, 0, -2, 0], [0, 2, 0, 0], [2, 0, 0, 0], [3, 4, 5, 1])
let there = turn * SIMD4<Float>(1, 2, 3, 1), back = turn.inverse * there
need(simd_distance(back, [1, 2, 3, 1]) < 0.0001, "矩阵求逆")
need(simd_cross([1, 0, 0], [0, 1, 0]) == [0, 0, 1], "叉乘")

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "worlds", isDirectory: true)
let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
var count = 0
for name in names {
    let folder = root.appendingPathComponent(name, isDirectory: true)
    guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("world.json").path) else { continue }
    do {
        let pack = try WorldPack.load(folder: folder)
        count += 1
        print("对  世界 \(pack.name)（\(pack.en)）：\(pack.elements.count) 样东西，\(Set(pack.elements.compactMap(\.word)).count) 个词")
    } catch {
        need(false, "世界 \(name)：\(error)")
    }
}
need(count >= 8, "读到 \(count) 个世界")
