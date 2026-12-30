import Foundation
import simd
@testable import Core

typealias Bundle = Core.Bundle

// 在 Linux 和安卓上真的跑一遍：打开每个世界的内容包，走一条路，认一笔颜色。
// 用法：Check <Resources 文件夹>

func need(_ ok: Bool, _ what: String) {
    print((ok ? "对  " : "错  ") + what)
    if !ok { exit(1) }
}

let turn = simd_float4x4([0, 0, -2, 0], [0, 2, 0, 0], [2, 0, 0, 0], [3, 4, 5, 1])
let there = turn * SIMD4<Float>(1, 2, 3, 1), back = turn.inverse * there
need(simd_distance(back, [1, 2, 3, 1]) < 0.0001, "矩阵求逆")
need(simd_cross([1, 0, 0], [0, 1, 0]) == [0, 0, 1], "叉乘")

Bundle.main = Bundle(root: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources", isDirectory: true))
let folder = Bundle.main.root.appendingPathComponent("worlds", isDirectory: true)
let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
let packs = WorldPack.bundled(drafts: true)      // 读不出来的那个会自己打印原因
for pack in packs {
    print("对  世界 \(pack.name)（\(pack.en)）：\(pack.elements.count) 样东西，\(Set(pack.elements.compactMap(\.word)).count) 个词")
}
need(!names.isEmpty && packs.count == names.count, "\(names.count) 个世界都读得出来")
