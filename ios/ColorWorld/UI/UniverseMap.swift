import CoreGraphics
import Foundation

/// 「我的宇宙」里有哪些岛。写在 Resources/universe.json，加一座岛只改那里，不改代码。
/// 还没做好的世界也在里面：图是灰的、挂着锁。第几座岛是哪个世界，靠 level 和内容包对上。
struct UniverseMap: Decodable {
    struct Planet: Decodable {
        let level: Int
        /// 小岛图，在 Resources/ui。
        let art: String
        /// 内容包还没做好时牌子上写的英文名；做好了用内容包里的。
        let name: String
        /// 屏幕比例 [x, y]。
        private let at: [CGFloat]
        var spot: CGPoint { at.count == 2 ? CGPoint(x: at[0], y: at[1]) : CGPoint(x: 0.5, y: 0.5) }
    }

    /// 她自己的小岛：不排在课程里，一直开着。
    struct Mine: Decodable {
        let art: String
        let name: String
        private let at: [CGFloat]
        var spot: CGPoint { at.count == 2 ? CGPoint(x: at[0], y: at[1]) : CGPoint(x: 0.9, y: 0.44) }
    }

    let planets: [Planet]
    var mine: Mine?

    private static let map: UniverseMap = {
        guard let url = Bundle.main.url(forResource: "universe", withExtension: "json"),
              let map = try? JSONDecoder().decode(UniverseMap.self, from: Data(contentsOf: url)), !map.planets.isEmpty else {
            // 安装包坏了才会走到这里；打包前 check-world.py 和单元测试都查过
            preconditionFailure("universe.json 读不出来")
        }
        return map
    }()

    static let bundled: [Planet] = map.planets
    static let mine: Mine? = map.mine
}
