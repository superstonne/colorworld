import Foundation

/// 一种颜色。en 是教过以后念的英文；没有 en 的只念中文名。
struct PaintColor: Identifiable, Equatable {
    let name: String
    let hex: String
    var en: String? = nil
    var id: String { hex }

    /// 没教过英文名的颜色，看起来像哪些教过的。冰蓝的鸟孩子也会当成 blue，问「找蓝色的鸟」时要避开。
    private static let near: [String: Set<String>] = [
        "肤色": ["orange", "pink"], "浅红": ["red", "pink"], "蜜桃": ["orange", "pink"], "奶油黄": ["yellow"], "嫩绿": ["green", "yellow"],
        "薄荷": ["green", "blue"], "冰蓝": ["blue"], "雾蓝": ["blue", "purple"], "淡紫": ["purple"], "珊瑚": ["red", "orange", "pink"],
        "湖绿": ["green", "blue"], "奶茶": ["brown"], "孔雀绿": ["green", "blue"], "酒红": ["red", "purple", "pink"],
        "沙色": ["orange", "brown", "yellow"], "深灰": ["black"], "银灰": ["white"],
    ]
    /// 孩子可能会怎么叫它（英文）。
    var looksLike: Set<String> { en.map { [$0] } ?? Self.near[name] ?? [] }

    /// 打开就看到的那一盒。
    static var all: [PaintColor] { ColorBox.all[0].colors }

    static func find(_ hex: String) -> PaintColor? {
        ColorBox.all.lazy.flatMap(\.colors).first { $0.hex == hex }
    }

    /// 单个字的颜色念成“红色”，“南瓜”这类念成“南瓜色”，孩子才知道说的是颜色。
    var spokenName: String { name.hasSuffix("色") ? name : name + "色" }
}

/// 一盒 14 种颜色，和小画家一样。一次只显示一盒，按钮就不用变小。
struct ColorBox: Identifiable {
    let id: String
    let name: String
    let colors: [PaintColor]

    static let all: [ColorBox] = [
        .init(id: "vivid", name: "鲜艳", colors: [
            .init(name: "红", hex: "#ff3b30", en: "red"), .init(name: "橙", hex: "#ff9f0a", en: "orange"),
            .init(name: "黄", hex: "#ffd60a", en: "yellow"), .init(name: "草绿", hex: "#8fd14f", en: "green"),
            .init(name: "绿", hex: "#34c759", en: "green"), .init(name: "天蓝", hex: "#5ac8fa", en: "blue"),
            .init(name: "蓝", hex: "#0a84ff", en: "blue"), .init(name: "紫", hex: "#a259e6", en: "purple"),
            .init(name: "粉", hex: "#ff8fa3", en: "pink"), .init(name: "肤色", hex: "#ffd9b8"),
            .init(name: "棕", hex: "#a2845e", en: "brown"), .init(name: "灰", hex: "#8e8e93"),
            .init(name: "黑", hex: "#1c1c1e", en: "black"), .init(name: "白", hex: "#ffffff", en: "white"),
        ]),
        .init(id: "candy", name: "糖果", colors: [
            .init(name: "浅红", hex: "#ffb3ba"), .init(name: "蜜桃", hex: "#ffcba4"),
            .init(name: "奶油黄", hex: "#fff3a3"), .init(name: "嫩绿", hex: "#d4f0a5"),
            .init(name: "薄荷", hex: "#a8e6cf"), .init(name: "冰蓝", hex: "#b5e8f7"),
            .init(name: "雾蓝", hex: "#a9c9ff"), .init(name: "淡紫", hex: "#c9b6f2"),
            .init(name: "泡泡糖", hex: "#f5b8e8", en: "pink"), .init(name: "桃红", hex: "#ff6fae", en: "pink"),
            .init(name: "珊瑚", hex: "#ff7f6b"), .init(name: "湖绿", hex: "#40d0c2"),
            .init(name: "蓝紫", hex: "#7f7bff", en: "purple"), .init(name: "奶茶", hex: "#e4d4c0"),
        ]),
        .init(id: "nature", name: "自然", colors: [
            .init(name: "深红", hex: "#b3261e", en: "red"), .init(name: "南瓜", hex: "#d9601a", en: "orange"),
            .init(name: "芥末黄", hex: "#e0a800", en: "yellow"), .init(name: "橄榄", hex: "#7a8f2a", en: "green"),
            .init(name: "森林绿", hex: "#1e7a3c", en: "green"), .init(name: "孔雀绿", hex: "#0f6e78"),
            .init(name: "深蓝", hex: "#1d4e9e", en: "blue"), .init(name: "葡萄紫", hex: "#4b2e83", en: "purple"),
            .init(name: "酒红", hex: "#8e2a5b"), .init(name: "驼色", hex: "#c98f5a", en: "brown"),
            .init(name: "咖啡", hex: "#6b4226", en: "brown"), .init(name: "沙色", hex: "#f2c9a1"),
            .init(name: "深灰", hex: "#4a4a4f"), .init(name: "银灰", hex: "#c9ced6"),
        ]),
    ]
}
