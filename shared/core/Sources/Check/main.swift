import Foundation
import simd
@testable import Core

typealias Bundle = Core.Bundle

// 在 Linux 和安卓上真的跑一遍：打开每个世界的内容包，走一条路，认一笔颜色。
// 用法：Check <Resources 文件夹> [把要念的每一句写到这个文件]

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

// 点东西、涂好、挑颜色该念什么
@MainActor func speech() throws {
    let teacher = Teacher(content: Bundle.main.root, book: nil)
    need(teacher.all().count == packs.filter { !$0.isDraft }.count, "说话那边也读得出每个世界")
    let first = teacher.name("rabbit", in: "forest", color: nil, waking: false, again: false)
    need(first == .init(en: "Rabbit!", zh: "兔子"), "第一次点兔子：\(String(describing: first))")
    let awake = teacher.name("rabbit", in: "forest", color: "#ff8fa3", waking: true, again: false)
    need(awake?.en == "A pink rabbit!", "涂成粉色：\(String(describing: awake))")
    need(teacher.name(color: "#ff3b30", again: false) == .init(en: "red", zh: "红色"), "挑红色")
    need(teacher.book.words["rabbit"]?.heard == 2, "听过几次记下了")
    let lines = teacher.everyLine(), known = Set(lines)
    // 每样东西点很多遍、各种颜色都涂过，念到的都在单子里，打包才不会漏
    for pack in teacher.all() {
        for one in pack.elements {
            for (i, c) in ColorBox.all.flatMap(\.colors).enumerated() {
                for waking in [false, true] {
                    guard let said = teacher.name(one.id, in: pack.id, color: waking ? c.hex : nil, waking: waking, again: i % 3 == 0) else { continue }
                    if let en = said.en, !known.contains("en-US|normal|" + en) { need(false, "单子里没有：\(en)") }
                    if let zh = said.zh, !known.contains("zh-CN|normal|" + zh) { need(false, "单子里没有：\(zh)") }
                }
            }
        }
    }
    need(true, "可能念到的 \(lines.count) 句都在单子里")
    if CommandLine.arguments.count > 2 { try (lines.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8) }
}
try MainActor.assumeIsolated { try speech() }
