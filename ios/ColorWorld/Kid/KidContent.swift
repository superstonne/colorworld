import Foundation

/// 小人的内容（Resources/kid/kid.json，由 tools/kid/build.py 生成）：有哪些发型和衣服、每段动作在第几帧、每个世界里站在哪。
struct KidContent: Decodable {
    /// 一种发型或者一套衣服。regions 是它在涂色纸上的块，编号在每张纸上都一样，所以换来换去颜色还在。
    struct Piece: Decodable, Equatable, Identifiable {
        let id: String
        let say: String
        let zh: String
        let regions: [Int]
    }

    struct Stride: Decodable { let walk, run: Float }

    /// 在一个世界里：从哪走出来、走到哪 [x, z]，还能去哪些地方。
    struct Place: Decodable {
        let door: [Float]
        let spot: [Float]
        let goals: [Command]
    }

    struct Lines: Decodable { let blank, ready: TalkContent.Line }

    let hairs: [Piece]
    let outfits: [Piece]
    /// 皮肤是哪一块，有哪些肤色可以挑。
    let skin: Int
    let tones: [String]
    /// 多高、身体中心多高（米）。
    let height: Float
    let middle: Float
    let fps: Double
    /// 每段动作的头尾两帧。
    let moves: [String: [Int]]
    /// 走一轮、跑一轮前进多少米。
    let stride: Stride
    let worlds: [String: Place]
    let lines: Lines

    static let folder = Bundle.main.url(forResource: "kid", withExtension: nil)
    static let bundled: KidContent? = {
        guard let folder else { return nil }
        do { return try JSONDecoder().decode(KidContent.self, from: Data(contentsOf: folder.appendingPathComponent("kid.json"))) } catch {
            print("小人的内容读不出来：\(error)")
            return nil
        }
    }()

    /// 每段动作几秒。
    var seconds: [String: Float] { moves.compactMapValues { $0.count == 2 ? Float(Double($0[1] - $0[0]) / fps) : nil } }

    func piece(_ id: String) -> Piece? { (hairs + outfits).first { $0.id == id } }

    /// 开口说：小人会做的口令，这个世界能去的地方排在后面。
    func commands(from all: [Command], in world: String) -> [Command] {
        all.filter { $0.fits(Self.behavior) } + (worlds[world]?.goals ?? [])
    }

    static let behavior = "kid"
}

/// 小人现在的样子。颜色按块记，没戴着的发型、没穿着的衣服也记着。
struct KidLook: Codable, Equatable {
    var hair: String
    var outfit: String
    /// 哪一块什么颜色。
    var fills: [String: String] = [:]
    /// 点过「画好了」。
    var isReady = false

    var name: String { hair + "-" + outfit }

    /// 这张纸上有的块照纸上的来，别的不动。
    mutating func take(_ new: [String: String], on regions: Set<Int>) {
        fills = fills.filter { Int($0.key).map { !regions.contains($0) } ?? false }.merging(new) { $1 }
    }
}
