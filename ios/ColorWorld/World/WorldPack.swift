import Foundation
#if canImport(UIKit)
import UIKit
#endif
import simd

/// 一个世界的内容包，由 tools/build-world.py 从 Blender 交付物生成，放在 Resources/worlds/<id>/。
/// App 里不写死任何世界：加世界只需要加内容包。格式见 docs/ASSET-CONTRACT.md。
struct WorldPack: Decodable {
    let id: String
    let version: Int
    let name: String
    let en: String
    /// 语言阶梯，1 起。
    let level: Int
    /// 整座岛：环境元素（实体名 el_<id>）+ 布景 + 灯光。
    let scene: String
    let camera: CameraRig
    /// 守护者挑战的门 [x, y, z]，RealityKit 坐标。
    let door: [Float]?
    let elements: [Element]
    /// 挑战用的魔法宝石（第 2 阶梯起）：颜色固定、不能涂，平时藏着。
    let gems: [Gem]
    /// 能走的地图。旧内容包没有，角色就在各自的 roam 圆圈里活动。
    let nav: NavMap?
    /// 主角：一进来就又白又亮、点一下就能涂的那几个，按推荐的先后排。别的东西画得淡，点一下先冒小画笔。
    let heroIDs: [String]
    /// 一打开先请孩子涂哪个；涂好这个以后带到哪个。没写的就近找，见 Relay。
    let first: String?
    let leads: [String: String]
    /// 教哪几级、怎么问、门怎么开。
    let lesson: Lesson
    /// 名牌上的小图标（SF Symbols）。
    let symbol: String?
    /// 服装店：客人站哪、在哪试穿、谁来买（Wear/）。没写就没有这些玩法。
    let shop: Shop?
    /// 菜地：种什么、长在哪、篮子放哪（Garden/）。没写就没有。
    let garden: Garden?
    /// 颜色喷泉（Spring/）。没写就没有。
    let spring: Spring?
    /// 照镜子（Mirror/）。没写就没有。
    let mirror: Mirror?
    /// 彩虹大游行（Parade/）。没写就没有。
    let parade: Parade?
    /// 它在做什么（Doing/）。没写就没有。
    let doing: Doing?
    /// 帐篷里是谁（Tent/）。没写就没有。
    let tent: Tent?
    /// 迎接客人（Welcome/）。没写就没有。
    let welcome: Welcome?
    /// 潜水艇巡游（Patrol/）。没写就没有。
    let patrol: Patrol?
    /// 水果宴（Feast/）。没写就没有。
    let feast: Feast?
    /// 要她帮忙的小故事（Tale/）。没写就没有。
    let tale: Tale?
    /// 一起收拾（Tidy/）。没写就没有。
    let tidy: Tidy?
    /// 玩具房的几样玩法（Toys/）。没写就没有。
    let toys: Toys?
    /// 我的星空电影（Movie/）。没写就没有。
    let movie: Movie?
    /// 还没定好排在第几个：孩子那边没有它，只有演示进得去。
    let isDraft: Bool
    var heroes: [Element] { heroIDs.compactMap(element) }
    func isHero(_ id: String) -> Bool { heroIDs.contains(id) }

    struct Gem: Decodable {
        /// scene.usdz 里的实体名。
        let entity: String
        let shape: String
        let color: String
        let size: String
        /// 平时藏着的位置和挑战时摆出来的位置，RealityKit 坐标。
        let position: [Float]?
        let show: [Float]?
        var id: String { "gem:" + entity }
        /// 念出来的样子，例如 "big blue star"。
        var phrase: String { "\(size) \(color) \(shape)" }
    }

    struct CameraRig: Decodable {
        let target: [Float]
        let distance: Float
        /// 俯仰角（度），负数是往下看。
        let pitch: Float
        /// 水平转角（度）。
        let yaw: Float
    }

    /// 涂色相机：画板上的线稿就是从这里看到的样子。
    struct PaintCamera: Decodable {
        let position: [Float]
        let lookAt: [Float]
        let up: [Float]
        let orthoHeight: Float
    }

    struct Roam: Decodable {
        let center: [Float]
        let radius: Float
    }

    /// 身体的一个部位，涂色时会说到："It has two ears."
    struct BodyPart: Decodable, Equatable {
        /// 单数：ear。
        let word: String
        /// 「耳朵」。
        let name: String
        /// 有几个，没写就是一个。
        let count: Int?
        /// 连数目一起说：「两只耳朵」。
        let zh: String
        /// 涂色纸上的哪几块。眼睛、鼻子这些印在线稿上的没有自己的块，写成空的。
        let regions: [Int]
        /// 每一个在涂色纸上哪里 [x, y, 多大一圈]，纸是 800 × 600。照镜子时用（Mirror/），没写就不能照。
        var spots: [[Double]]? = nil

        struct Place: Equatable {
            let at: CGPoint
            let reach: CGFloat
        }
        var places: [Place] { (spots ?? []).filter { $0.count == 3 }.map { Place(at: CGPoint(x: $0[0], y: $0[1]), reach: CGFloat($0[2])) } }
    }

    struct Element: Decodable, Identifiable {
        enum Kind: String, Decodable { case actor, scenery }
        /// sky 天空罩；aloft 天上的（太阳、云）；far 远山；ground 地面；water 水面；land 岛上的东西。
        /// 由 build-world.py 按 content/types.json 写好，App 不看名字猜。
        enum Place: String, Decodable { case sky, aloft, far, ground, water, land }
        let id: String
        let kind: Kind
        let name: String
        /// 这个元素承载的英语词（考核用）。
        let word: String?
        /// 只念、不考的词，例如 sky、bridge。
        let say: String?
        /// 这个词的中文意思。只有和 name 不一样时才写，例如 name 是「苹果树」、词是 apple，这里是「苹果」。
        let zh: String?
        /// 和同类比是大是小、是长是短：big、small、long、short。同一种东西里两样都有时才会拿来问。
        let size: String?
        /// 它同时也是什么：苹果树的词是 apple，它也是 tree，问树时点它也算对。写了它时，size 说的是这个。
        let also: String?
        /// 这个元素里有几个：三个气球合成一个元素时写 3。同一个词有两组以上、数目不同时才会拿来问。
        let count: Int?
        /// 放在哪件东西的哪里：{"under": "table"}，左边是 in、on、under，右边是那件东西的 id。
        let `where`: [String: String]?
        /// 这只动物会什么、不会什么（talk.json 里口令的 id）。两边都没写的是说不清，不拿来问。见 CanPlan。
        let can: [String]?
        let cannot: [String]?
        /// 能穿的：穿在哪，见 Wear.Slot。
        let wear: Wear.Slot?
        /// 会被风吹跑的：可能落在哪几处。问 "Where is my hat?" 用。
        let lost: [LostSpot]?
        /// 身体的部位，见 PaintChat。
        let body: [BodyPart]?
        /// 涂色纸文件夹：labels.bin、lines.png、sheet.json。
        let sheet: String
        let paintCamera: PaintCamera
        // 环境
        /// scene.usdz 里的实体名。
        let entity: String?
        /// 原地怎么动：flow、sway、drift、glow、twinkle、none。
        let motion: String?
        // 角色
        let file: String?
        let home: [Float]?
        let roam: Roam?
        /// hop、walk、fly、swim、float。
        let behavior: String?
        /// 动作在时间轴上的帧段，24 fps：idle、move、happy，新内容包还有 sleep、idle2、idle3；会张嘴的有 talk、chew。
        let anims: [String: [Int]]?
        /// 走路动作的播放倍速，让脚步和移动速度对上、不滑步。
        let moveRate: Float?
        /// 走、游、飞的速度（米/秒）。旧内容包没有，按 behavior 取默认值。
        let speed: Float?
        /// 同一个模型用在不同大小的角色上（例如大鸟、小鸟）。
        let scale: Float?
        /// 角色平时面朝的方向（度，绕 Y 轴；模型本身面朝 +X）。涂色相机是按朝向 0 给的。
        let heading: Float?
        /// 青蛙这样待在几片荷叶上的：每片荷叶上能站的点 [x, y, z]，两个以上就在它们之间跳。
        let spots: [[Float]]?
        /// 它在哪一层，决定点选、镜头、散开的颜色怎么对待它。没写就是岛上的普通东西。
        let place: Place?
        /// 大块背景（草地、天空这种）。
        let backdrop: Bool?
        /// 没涂时的底色（sRGB，0–1）。没写就用奶白，见 Mood。
        let tone: [Float]?
        /// 铺在地上的一层（落叶）：不当成单个小东西，颜色散开时不弹、也不算挡住镜头。
        let isSpread: Bool?
        /// 孩子每用一种新颜色，它的色带就多亮一道（彩虹）。
        let earnsColors: Bool?
        /// 被请过来时先响一声它自己的声音（蝴蝶）。
        let visitSound: Bool?
        /// "model"：没涂色时保留模型自带的样子（例如天空的蓝色渐变），不换成白纸线稿。
        let blank: String?

        var spoken: String? { word ?? say }
        var chinese: String { zh ?? name }
        func isA(_ noun: String) -> Bool { word == noun || also == noun }

        /// 草地、天空、河、沙地、小山坡这种大块背景：点一下只冒出小画笔，不移动镜头、不自动进画板，
        /// 免得孩子想拖镜头时总是误开画板。
        var isBackdrop: Bool { kind == .scenery && backdrop == true }

        /// 天上的和远山：在岛外面，不主动请孩子去涂。
        var isInTheSky: Bool { place == .sky || place == .aloft || place == .far }
    }

    let folder: URL

    enum CodingKeys: String, CodingKey { case id, version, name, en, level, scene, camera, door, elements, gems, nav, first, leads, symbol, lesson, shop, garden, spring, mirror, parade, doing, tent, welcome, patrol, feast, tale, tidy, toys, movie, isDraft = "draft", heroIDs = "heroes" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decode(String.self, forKey: .name)
        en = try c.decode(String.self, forKey: .en)
        level = try c.decode(Int.self, forKey: .level)
        scene = try c.decode(String.self, forKey: .scene)
        camera = try c.decode(CameraRig.self, forKey: .camera)
        door = try c.decodeIfPresent([Float].self, forKey: .door)
        elements = try c.decode([Element].self, forKey: .elements)
        gems = try c.decodeIfPresent([Gem].self, forKey: .gems) ?? []
        nav = try c.decodeIfPresent(NavMap.self, forKey: .nav)
        // 旧内容包没写时，会动的都算主角
        heroIDs = try c.decodeIfPresent([String].self, forKey: .heroIDs) ?? elements.filter { $0.kind == .actor }.map(\.id)
        first = try c.decodeIfPresent(String.self, forKey: .first)
        leads = try c.decodeIfPresent([String: String].self, forKey: .leads) ?? [:]
        lesson = try c.decodeIfPresent(Lesson.self, forKey: .lesson) ?? .words
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        shop = try c.decodeIfPresent(Shop.self, forKey: .shop)
        garden = try c.decodeIfPresent(Garden.self, forKey: .garden)
        spring = try c.decodeIfPresent(Spring.self, forKey: .spring)
        mirror = try c.decodeIfPresent(Mirror.self, forKey: .mirror)
        parade = try c.decodeIfPresent(Parade.self, forKey: .parade)
        doing = try c.decodeIfPresent(Doing.self, forKey: .doing)
        tent = try c.decodeIfPresent(Tent.self, forKey: .tent)
        welcome = try c.decodeIfPresent(Welcome.self, forKey: .welcome)
        patrol = try c.decodeIfPresent(Patrol.self, forKey: .patrol)
        feast = try c.decodeIfPresent(Feast.self, forKey: .feast)
        tale = try c.decodeIfPresent(Tale.self, forKey: .tale)
        tidy = try c.decodeIfPresent(Tidy.self, forKey: .tidy)
        toys = try c.decodeIfPresent(Toys.self, forKey: .toys)
        movie = try c.decodeIfPresent(Movie.self, forKey: .movie)
        isDraft = try c.decodeIfPresent(Bool.self, forKey: .isDraft) ?? false
        folder = decoder.userInfo[.packFolder] as? URL ?? URL(fileURLWithPath: "/")
    }

    static func load(folder: URL) throws -> WorldPack {
        let decoder = JSONDecoder()
        decoder.userInfo[.packFolder] = folder
        let pack = try decoder.decode(WorldPack.self, from: Data(contentsOf: folder.appendingPathComponent("world.json")))
        try pack.validate()
        return pack
    }

    struct Invalid: Error, CustomStringConvertible { let description: String }

    /// 有一处不对就整份不用。
    func validate() throws {
        func fail(_ s: String) throws -> Never { throw Invalid(description: "\(id): \(s)") }
        let fm = FileManager.default
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(path).path) }
        guard exists(scene) else { try fail("缺少 \(scene)") }
        guard !elements.isEmpty else { try fail("没有元素") }
        guard Set(elements.map(\.id)).count == elements.count else { try fail("元素 id 重复") }
        guard camera.target.count == 3 else { try fail("camera.target") }
        for id in [first].compactMap({ $0 }) + leads.keys + leads.values where element(id) == nil { try fail("接力里没有这个元素：\(id)") }
        guard !lesson.prompts.isEmpty, lesson.prompts.allSatisfy({ $0.contains("{}") }), lesson.door.questions > 0 else { try fail("lesson 的问法或题数") }
        if lesson.door.asks == .gems, gems.isEmpty { try fail("门要考宝石，可是没有宝石") }
        for id in heroIDs where element(id) == nil { try fail("主角里没有这个元素：\(id)") }
        if let shop {
            guard shop.counter.count == 2, shop.fit.count == 2, !shop.guests.isEmpty, shop.guests.allSatisfy({ element($0)?.kind == .actor }) else { try fail("shop 要写 counter、fit 两个地方和会动的 guests") }
        }
        if let mistake = garden?.mistake { try fail("garden：\(mistake)") }
        if let mistake = mirror?.mistake { try fail("mirror：\(mistake)") }
        if let mistake = parade?.mistake { try fail("parade：\(mistake)") }
        if let movie {
            if let mistake = movie.mistake { try fail("movie：\(mistake)") }
            for id in [movie.by, movie.forget] where element(id)?.kind != .scenery { try fail("movie 里写的 \(id) 要是不会动的元素") }
            if element(movie.who)?.kind != .actor { try fail("movie 的 who 写的 \(movie.who) 要是会动的") }
        }
        if let toys {
            if let mistake = toys.mistake { try fail("toys：\(mistake)") }
            for id in toys.things + (toys.cup?.things ?? []) where element(id)?.kind != .scenery || element(id)?.word == nil { try fail("toys 里写的 \(id) 要是不会动的、有词的元素") }
            for id in [toys.show?.by, toys.cup?.by, toys.gift?.by, toys.puzzle?.by].compactMap({ $0 }) where element(id)?.kind != .scenery { try fail("toys 的 by 写的 \(id) 要是不会动的元素") }
            if let who = toys.gift?.who, element(who)?.kind != .actor { try fail("toys 的 gift 写的 \(who) 要是会动的") }
        }
        if let tidy {
            if let mistake = tidy.mistake { try fail("tidy：\(mistake)") }
            for id in [tidy.by] + tidy.things + tidy.spots.map({ $0.by }) + tidy.homes.map({ $0.by }) where element(id)?.kind != .scenery || element(id)?.spoken == nil {
                try fail("tidy 里写的 \(id) 要是不会动的、念得出来的元素")
            }
            if let teacher = tidy.teacher, element(teacher)?.kind != .actor { try fail("tidy 的 teacher 写的 \(teacher) 要是会动的") }
        }
        if let tale {
            if let mistake = tale.mistake { try fail("tale：\(mistake)") }
            guard element(tale.by)?.kind == .scenery else { try fail("tale 的 by 写的 \(tale.by) 要是不会动的元素") }
            for id in [tale.who] + (tale.seek.map { [$0.goal] } ?? []) where element(id)?.kind != .actor { try fail("tale 里写的 \(id) 要是会动的") }
            if let by = tale.skills?.by, element(by)?.kind != .scenery { try fail("tale 的 skills 写的 \(by) 要是不会动的元素") }
            for one in tale.plots {
                if element(one.by)?.kind != .scenery { try fail("tale 的 by 写的 \(one.by) 要是不会动的元素") }
                for id in one.plot.cast.keys.sorted() where element(id)?.kind != .actor { try fail("tale 的 cast 写的 \(id) 要是会动的") }
                for shot in one.plot.shots {
                    var names: [String] = shot.tap ?? []
                    if let of = shot.thing?.of { names.append(of) }
                    if let from = shot.thing?.from { names.append(from) }
                    for id in names where id != Plot.prop && element(id) == nil { try fail("tale 里写的 \(id) 没有这个元素") }
                }
            }
            if let likes = tale.cheer?.likes, feast?.fruits.contains(where: { $0.word == likes && $0.by == nil }) != true { try fail("tale 的 likes 写的 \(likes) 要在 feast 的 fruits 里，不能靠元素") }
        }
        if let feast {
            if let mistake = feast.mistake { try fail("feast：\(mistake)") }
            for id in [feast.by] + feast.plates + feast.fruits.compactMap({ $0.by }) where element(id)?.kind != .scenery { try fail("feast 里写的 \(id) 要是不会动的元素") }
            for one in feast.fruits where one.by == nil && Food.find(one.word) == nil { try fail("feast 的 \(one.word) 不在 wishes.json 里") }
        }
        if let patrol {
            if let mistake = patrol.mistake { try fail("patrol：\(mistake)") }
            // 只有自己会漂的才跟着开：位置每帧重算（World3D 的 motions）
            guard let boat = element(patrol.by), boat.kind == .scenery, boat.motion == "drift" else { try fail("patrol 的 by 写的 \(patrol.by) 要是会漂（drift）的元素") }
        }
        if let welcome {
            if let mistake = welcome.mistake { try fail("welcome：\(mistake)") }
            for id in [welcome.by] + welcome.gifts.map(\.by) where element(id)?.kind != .scenery { try fail("welcome 里写的 \(id) 要是不会动的元素") }
            if let host = welcome.host, element(host)?.kind != .actor { try fail("welcome 的 host 写的 \(host) 要是会动的") }
        }
        if let tent {
            if let mistake = tent.mistake { try fail("tent：\(mistake)") }
            if element(tent.by)?.kind != .scenery { try fail("tent 的 by 写的 \(tent.by) 要是不会动的元素") }
        }
        if let doing {
            if let mistake = doing.mistake { try fail("doing：\(mistake)") }
            for spot in doing.spots where element(spot.by)?.kind != .scenery { try fail("doing 的 by 写的 \(spot.by) 要是不会动的元素") }
        }
        if let spring {
            if let mistake = spring.mistake { try fail("spring：\(mistake)") }
            if element(spring.by) == nil { try fail("spring 的 by 写的 \(spring.by) 没有这个元素") }
        }
        for e in elements {
            if e.wear != nil || e.lost != nil, e.kind != .scenery || e.word == nil { try fail("\(e.id) 写了 wear 或 lost，要是不会动的，还要有 word") }
            for spot in e.lost ?? [] {
                guard spot.at.count == 3, Count.places.contains(spot.how), spot.by != e.id, element(spot.by)?.spoken != nil else { try fail("\(e.id) 的 lost 要写 how、by、at") }
            }
            if let n = e.count, e.kind == .actor || !(1...10).contains(n) { try fail("\(e.id) 的 count 要是 1 到 10，会动的不能写") }
            if let spot = e.where {
                guard e.kind == .scenery, spot.count == 1, let (how, by) = spot.first, Count.places.contains(how), by != e.id, let thing = element(by), thing.kind == .scenery, thing.spoken != nil
                else { try fail("\(e.id) 的 where 要写成 {\"under\": \"table\"}，两样都要是不会动的") }
            }
            if let tone = e.tone, tone.count != 3 { try fail("\(e.id) 的 tone 要三个数") }
            for file in ["labels.bin", "lines.png"] where !exists("\(e.sheet)/\(file)") { try fail("\(e.id) 缺少 \(file)") }
            guard e.paintCamera.position.count == 3, e.paintCamera.lookAt.count == 3 else { try fail("\(e.id) 涂色相机") }
            switch e.kind {
            case .scenery:
                guard e.entity != nil else { try fail("\(e.id) 缺少 entity") }
            case .actor:
                guard let file = e.file, exists(file) else { try fail("\(e.id) 缺少模型文件") }
                guard e.home?.count == 3, let anims = e.anims, anims["idle"]?.count == 2 else { try fail("\(e.id) 角色缺字段") }
            }
        }
    }

    /// App 自带的所有世界，按阶梯排好。
    /// drafts：连还没定好的一起要，录像和测试用。
    static func bundled(drafts: Bool = false) -> [WorldPack] {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("worlds", isDirectory: true),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.compactMap { name in
            do { return try load(folder: root.appendingPathComponent(name, isDirectory: true)) } catch {
                print("世界 \(name) 不可用：\(error)")
                return nil
            }
        }.filter { drafts || !$0.isDraft }.sorted { $0.level < $1.level }
    }

    func element(_ id: String) -> Element? { elements.first { $0.id == id } }
    /// 包着整个世界的天空。
    var sky: Element? { elements.first { $0.place == .sky } }

#if canImport(UIKit)
    func sheet(for element: Element) -> Sheet? {
        Sheet.load(id: element.id, folder: folder.appendingPathComponent(element.sheet, isDirectory: true))
    }
#endif

    func url(_ path: String) -> URL { folder.appendingPathComponent(path) }

    /// 模型和跟着模型走的文件。要精致的、fine 文件夹里又有这一份，就用它；没有就用原来的。
    /// 涂色纸只有一套，在 elements 里，两种模型都贴同一张画。
    func model(_ path: String, isFine: Bool) -> URL {
        let fine = url("fine/" + path)
        return isFine && FileManager.default.fileExists(atPath: fine.path) ? fine : url(path)
    }
}

extension WorldPack {
    /// 这只动物长毛的那一份（ios/tools/fur.py 做的）；没有就是不长毛的。
    func furry(_ element: Element) -> URL? {
        guard let file = element.file, FileManager.default.fileExists(atPath: url("fur/" + file).path) else { return nil }
        return url("fur/" + file)
    }

#if canImport(UIKit)
    /// 长毛的身上只印鼻子和嘴的线。涂色纸不变，她画的一笔也不少。
    func furLines(_ element: Element) -> CGImage? { UIImage(contentsOfFile: url("fur/\(element.id).png").path)?.cgImage }
#endif
}

/// 动物长毛还是原来光滑的样子。家长能改；下次进世界时换。
enum FurryAnimals {
    static let key = "furryAnimals"
    /// 家长没动过时：毛让一只动物的面数多两三倍，内存不到 3.5 GB 的旧 iPad 默认用光滑的。
    static func isWanted(_ defaults: UserDefaults = .standard, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        defaults.object(forKey: key) == nil ? FineModels.fits(memory: memory) : defaults.bool(forKey: key)      // 启动参数 -furryAnimals NO 也认
    }
}

/// 精致的模型用不用。家长能改；下次进世界时换。
enum FineModels {
    static let key = "fineModels"
    /// 家长没动过时：面数多了四成多，内存不到 3.5 GB 的旧 iPad 默认用原来的模型。
    static func fits(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool { memory > 3_758_096_384 }
    static func isWanted(_ defaults: UserDefaults = .standard, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        defaults.object(forKey: key) == nil ? fits(memory: memory) : defaults.bool(forKey: key)      // 启动参数 -fineModels NO 也认
    }
}

extension CodingUserInfoKey {
    static let packFolder = CodingUserInfoKey(rawValue: "packFolder")!
}

extension Array where Element == Float {
    var vec3: SIMD3<Float> { count >= 3 ? SIMD3(self[0], self[1], self[2]) : .zero }
}
