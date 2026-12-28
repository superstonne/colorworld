import Foundation

/// 有几幕的小故事：气球飞走了、皮球找不到了、火箭要飞了。每一幕谁走到哪、说什么、等她点哪个，都写在内容包的 tale 里（plot）。
/// 和界面无关，可以单独测试。怎么演在 PlotShow.swift。
struct Plot: Decodable, Equatable {
    /// 她要点的是台上那样东西，不是世界里的元素。
    static let prop = "thing"
    /// 她刚才点对的那只。
    static let chosen = "tapped"

    /// 台上那样东西：一只气球、一个苹果。一次只有一样。
    struct Thing: Decodable, Equatable {
        /// 照着她涂的哪个元素做一个；写了就把原来的先藏起来。
        let of: String?
        /// 或者一样吃的（wishes.json 里的词）和每一块的颜色。她画过就用她画的。
        let food: String?
        let colors: [String]?
        /// 画出来最长的一边多长；不写时元素照原来大小。
        let size: Float?
        /// 从哪个元素飞出来。
        let from: String?
        /// 到哪 [x, 高, z]，或者到谁手上。
        let at: [Float]?
        let on: String?
        /// 收走。
        let gone: Bool?
    }

    enum Act: String, Decodable { case hop, whirl, dance, gloom, eat, sleep }

    /// 一幕：东西动、动物走、说一句；写了 tap 就等她点到再往下。
    struct Shot: Decodable, Equatable {
        /// 谁说的，没写就是旁白。
        let who: String?
        let en: String?
        let zh: String?
        /// 记听过的是哪个词、哪个句式。
        let key: String?
        /// 这几只都在才演这一幕。
        let with: [String]?
        let go: [String: [Float]]?
        let act: [String: Act]?
        let thing: Thing?
        let tap: [String]?
        /// 看哪几处 [x, 高, z]；没写就不转镜头。
        let look: [[Float]]?
    }

    /// 谁来演、站哪 [x, z]；空的就在它自己家里。没涂好的不来，它的几幕跳过。
    let cast: [String: [Float]]
    /// 少了谁、哪样没涂好就不开始。
    let needs: [String]
    let shots: [Shot]

    var mistake: String? {
        if shots.isEmpty { return "plot 的 shots 是空的" }
        if cast.values.contains(where: { !$0.isEmpty && $0.count != 2 }) { return "plot 的 cast 要写 [x, z]，在家里的写 []" }
        for (k, shot) in shots.enumerated() {
            if (shot.en == nil) != (shot.zh == nil) || (shot.en == nil) != (shot.key == nil) { return "plot 第 \(k + 1) 幕的 en、zh、key 要一起写" }
            if shot.tap?.isEmpty == true { return "plot 第 \(k + 1) 幕的 tap 是空的" }
            if shot.look?.contains(where: { $0.count != 3 }) == true { return "plot 第 \(k + 1) 幕的 look 要写 [x, 高, z]" }
            if shot.go?.contains(where: { cast[$0.key] == nil || $0.value.count != 2 }) == true { return "plot 第 \(k + 1) 幕的 go 要写 cast 里的谁走到 [x, z]" }
            var names: [String] = shot.with ?? []
            if let who = shot.who { names.append(who) }
            if let on = shot.thing?.on { names.append(on) }
            if let act = shot.act { names += act.keys.sorted() }
            for id in names where id != Self.chosen && cast[id] == nil {
                return "plot 第 \(k + 1) 幕的 \(id) 不在 cast 里"
            }
            if let thing = shot.thing, thing.gone != true, (thing.at?.count == 3) == (thing.on != nil) { return "plot 第 \(k + 1) 幕的 thing 要写 at [x, 高, z] 或者 on" }
        }
        return nil
    }

    /// 来了的这几只能演哪几幕。
    func playable(by present: Set<String>) -> [Shot] {
        shots.filter { shot in
            var acting: [String] = shot.with ?? []
            if let who = shot.who { acting.append(who) }
            if let on = shot.thing?.on { acting.append(on) }
            return acting.allSatisfy { $0 == Self.chosen || present.contains($0) }
        }
    }

    /// 把她涂的颜色说进去："My {color} balloon!"。没涂出颜色就不说。
    static func colored(_ line: String, _ name: String?) -> String {
        guard let name, !name.isEmpty else { return line.replacingOccurrences(of: "{color} ", with: "").replacingOccurrences(of: "{color}", with: "") }
        return line.replacingOccurrences(of: "{color}", with: name)
    }
}
