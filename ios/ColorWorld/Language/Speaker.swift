import Foundation

// 谁在说话。不管主播还是小动物，声音、左下角的头像、嘴、泡泡、世界里的动作都跟着这里走，
// 所以永远是同一个人：一起开始，一起停，被打断也不会错位。
//
// 新玩法：AppModel.say("...", as: .role("rabbit"))，别的都不用管。
// 新世界：在 content/worlds/<世界>/cast.json 里写每个角色的脸、嘴和声音；没写的也能说，头像用整张画，声音从名字算出来。
// 换声音的来源（预录、别的引擎）：做一个 LineSource，放进 voice.sources 的最前面。

/// 说话人。role 里是元素 id，也可以是孩子画出来的新朋友（AppModel.join）。
enum Speaker: Hashable {
    /// 主播：左下角平时就在的那位
    case host
    case role(String)

    var role: String? {
        if case .role(let id) = self { return id }
        return nil
    }
}

/// 要说的一句。
struct SpokenLine: Identifiable, Equatable {
    enum Language: String { case english = "en-US", chinese = "zh-CN" }

    let id = UUID()
    /// 哪一次开口。英文和跟在后面的中文是同一次，头像和泡泡不换。
    let cue: UUID
    let text: String
    let language: Language
    let speaker: Speaker
    /// 这个人的声音。
    let sound: Cast.Sound
    /// 慢慢地说，听不懂整句时用。
    var isSlow = false
    /// 主播替它转述的那位；自己说的是 nil。离开这位时，转述也跟着停。
    var retells: Speaker?
    /// 开口前停几秒。
    var gap = 0.05

    /// 大概要说几秒。只用来估计，说完了以声音那边报的为准。
    var seconds: Double {
        let each = language == .chinese ? 0.24 : 0.075
        return max(0.6, Double(text.count) * each) * (isSlow ? 1.5 : 1)
    }
}

/// 声音从哪来。每句先问第一个，不会说（比如没有预录这句）就返回 false，再问下一个。
@MainActor
protocol LineSource: AnyObject {
    /// 开始放这一句。真的出声那一刻叫 onStart，放完叫 onEnd；被 stop 打断的不用叫。
    func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool
    /// 马上停。
    func stop()
    /// 现在嘴该张多大，0–1。
    var mouth: Float { get }
}

/// 轮到谁说。只管先后，不出声，可以单独测试。
struct TurnQueue {
    /// 等着说的。
    private(set) var waiting: [SpokenLine] = []
    /// 交给声音那边了，可能还没出声。
    private(set) var playing: SpokenLine?
    /// 屏幕上正在说话的那句：真的出声了才换人；下一句接着说时中间不空下来。
    private(set) var onAir: SpokenLine?

    /// 正在出声，嘴可以动。
    var isSounding: Bool { playing != nil && playing?.id == onAir?.id }

    /// 插进来：前面的都不要了。屏幕上的人先不动，等新的一句出声时直接换过去。
    mutating func cut(in line: SpokenLine) {
        waiting = [line]
        playing = nil
    }

    /// 排在后面。
    mutating func add(_ line: SpokenLine) { waiting.append(line) }

    /// 该交给声音那边的下一句；还在说着就没有。
    mutating func next() -> SpokenLine? {
        guard playing == nil, !waiting.isEmpty else { return nil }
        playing = waiting.removeFirst()
        return playing
    }

    /// 出声了。早就被打断的那句才报上来，不算，返回 false。
    @discardableResult
    mutating func started(_ id: UUID) -> Bool {
        guard let playing, playing.id == id else { return false }
        onAir = playing
        return true
    }

    /// 说完了。返回是不是真的（被打断的不算）。
    @discardableResult
    mutating func ended(_ id: UUID) -> Bool {
        guard playing?.id == id else { return false }
        playing = nil
        if waiting.isEmpty { onAir = nil }
        return true
    }

    mutating func stop() {
        waiting = []
        playing = nil
        onAir = nil
    }
}

/// 不知道声音有多响时，嘴怎么动：一个音节一张一合，词和词之间合上。
enum Lips {
    static let beat = 0.17

    /// 念这个词念了 t 秒，letters 个字母（或汉字）。
    static func open(at t: Double, letters: Int, chinese: Bool = false) -> Float {
        let beats = chinese ? max(1, letters) : max(1, Int((Double(letters) / 2.6).rounded()))
        let k = t / (chinese ? 0.22 : beat)
        guard k >= 0, k < Double(beats) else { return 0 }
        // 每一下张得不一样大，不像机器
        let wide: [Double] = [1, 0.7, 0.88, 0.6]
        return Float(sin((k - k.rounded(.down)) * .pi) * wide[Int(k) % wide.count])
    }

    /// 只有一整句时：按空格分成词，说到哪个词动哪个词。
    static func open(at t: Double, in line: SpokenLine) -> Float {
        guard t >= 0, t < line.seconds else { return 0 }
        if line.language == .chinese { return open(at: t, letters: line.text.count, chinese: true) }
        let pace = line.isSlow ? 1.5 : 1
        var from = 0.0
        for word in line.text.split(separator: " ") {
            let long = Double(word.count + 1) * 0.075 * pace
            if t < from + long { return open(at: (t - from) / pace, letters: word.count) }
            from += long
        }
        return 0
    }
}

/// 一个世界里谁长什么样、什么声音（cast.json）。
struct Cast: Decodable, Equatable {
    /// 声音。name 留给预录或别的引擎认人，系统朗读只用高低快慢。
    struct Sound: Decodable, Equatable {
        var pitch: Float
        var rate: Float
        var name: String?
    }

    struct Role: Decodable, Equatable {
        /// 头像取画的哪一块：[中心 x, 中心 y, 边长]。x 是宽的几成，y 和边长是高的几成。
        var face: [Double]?
        /// 嘴：[中心 x, 中心 y, 宽, 张到最大时的高]，宽是画宽的几成，高是画高的几成。
        /// 原画的嘴本来就张着的，再加第五个数：盖上去时最小几成，才盖得住原来的嘴。
        var mouth: [Double]?
        var voice: Sound?

        /// 数字不对的当没写：头像用整张画，嘴不动。
        var checked: Role {
            var r = self
            if let f = face, f.count != 3 || !f.allSatisfy({ $0 > 0 && $0 <= 1.4 }) { r.face = nil }
            if let m = mouth, !(4...5).contains(m.count) || !m.allSatisfy({ $0 > 0 && $0 < 1 }) { r.mouth = nil }
            if let v = voice, !(0.5...2).contains(v.pitch) || !(0...1).contains(v.rate) { r.voice = nil }
            return r
        }
    }

    private(set) var host: Role?
    private(set) var roles: [String: Role]

    private enum CodingKeys: CodingKey { case host, roles }

    init(host: Role? = nil, roles: [String: Role] = [:]) {
        self.host = host?.checked
        self.roles = roles.mapValues(\.checked)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(host: try c.decodeIfPresent(Role.self, forKey: .host), roles: try c.decodeIfPresent([String: Role].self, forKey: .roles) ?? [:])
    }

    /// 主播的声音，cast.json 里没写时用。
    static let hostSound = Sound(pitch: 1.12, rate: 0.38)

    /// 所有世界共用的主播，在 Resources/host.json。
    static let bundled: Cast = load(Bundle.main.url(forResource: "host", withExtension: "json")) ?? Cast()

    /// 文件没有或者写坏了，就都用默认的，不影响玩。
    static func load(_ url: URL?) -> Cast? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        do { return try JSONDecoder().decode(Cast.self, from: data) } catch {
            print("说话人的内容读不出来：\(error)")
            return nil
        }
    }

    /// 加上这个世界的角色；世界也可以有自己的主播。
    func adding(_ world: Cast?) -> Cast {
        guard let world else { return self }
        return Cast(host: world.host ?? host, roles: roles.merging(world.roles) { $1 })
    }

    mutating func add(_ id: String, _ role: Role) { roles[id] = role.checked }

    func look(of who: Speaker) -> Role? {
        switch who {
        case .host: return host
        case .role(let id): return roles[id]
        }
    }

    /// 每天来的新朋友：编号每次都不同，所以声音跟着它是哪一种（daily.json 里的 id）走，录音也按这个名字找。
    func visitor(_ form: String) -> Role {
        var sound = self.sound(of: .role(form))
        sound.name = sound.name ?? form
        return Role(voice: sound)
    }

    /// 谁都有声音：没写的小动物从名字算出一个，比主播高，每次都一样。
    func sound(of who: Speaker) -> Sound {
        if let sound = look(of: who)?.voice { return sound }
        guard let id = who.role else { return Self.hostSound }
        let k = (Actor.trait(.curious, of: id) - 0.75) / 0.55      // 0–1，每只固定
        return Sound(pitch: 1.3 + k * 0.4, rate: 0.36 + (1 - k) * 0.03)
    }
}
