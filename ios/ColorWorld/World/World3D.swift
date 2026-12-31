import Observation
import RealityKit
import UIKit

/// 一个世界的 3D 场景：加载岛和角色、换上孩子的画、镜头、点选、角色行为。
/// 和 SwiftUI 的连接在 WorldView.swift。
@MainActor
final class World3D {
    let pack: WorldPack
    /// 进来时定好，在里面一直不变：模型和草木的纹路要是同一套。
    let isFine = FineModels.isWanted()
    private let wantsFur = FurryAnimals.isWanted()
    /// 长毛的动物：它的涂色纸，和身上印的线。贴图要按这一套重新合成，见 picture。
    private var coats: [String: (sheet: Sheet, lines: CGImage)] = [:]
    let root = Entity()
    let camera = PerspectiveCamera()
    private let store: ArtStore
    /// 每个元素的实体：环境元素是岛里的 el_<id>，角色是各自的模型。
    private(set) var entities: [String: Entity] = [:]
    private(set) var actors: [String: Actor] = [:]
    private var door: Entity?
    /// 内容包里的门模型（door.usdz）；没有就用简单的发光拱门。
    private var doorModel: Entity?
    /// 魔法宝石：实体 → 宝石。
    private var gems: [ObjectIdentifier: WorldPack.Gem] = [:]
    private var gemEntities: [Entity] = []
    /// 每颗宝石原来的大小和朝向，和现在弹到哪了（GemMotion.swift）。
    private var gemRests: [Transform] = []
    private var gemMotions: [GemMotion] = []
    /// 最后一个是转的轴，只有 spin、whirl 用。
    private var motions: [(Entity, String, Transform, SIMD3<Float>)] = []
    /// 会转的东西转到几度了；正在画板上的是哪个。
    private var spins: [ObjectIdentifier: Float] = [:]
    private var boardID: String?
    private var time: Float = 0
    /// 已经画出第一帧（开场动画等到这时再淡出，中间不露空白）。
    private(set) var hasRendered = false
    /// 幕布已经揭开。
    var isShown = false
    /// 正忙着：还没揭开、在画画、镜头在飞、有东西正在活过来。这时候慢不算数（Lush 的降档）。
    var isBusy: Bool { !isShown || isResting || driver.isFlying || ceremony != nil }
    private var smoothFrames = 0
    /// 正在画画：镜头在「小摄影棚」拍预览，见 rest(_:)。
    private var isResting = false
    let preview = PreviewStage()
    /// 实景（Lush.swift）；没有或者关掉时是 nil，和以前一样。
    var lush: Lush?
    let lushWatch = LushWatch()
    let lushKept = Lush.Kept()
    /// 天空现在的样子，缩得很小；新画面用来分清她涂了哪里。
    private(set) var skyCells: [SIMD4<Float>]?
    /// 每只动物站好不动的样子，画板的小预览用。正在跳的那只直接复制过去，会定在半空、跑出圆圈。
    private var standing: [String: Entity] = [:]
    func model(of id: String) -> Entity? { standing[id] ?? entities[id] }
    /// 摄影棚在世界正下方很远的地方，从那里看不到世界。
    private static let studio = SIMD3<Float>(0, -2000, 0)
    /// 预览的圆在画面上的位置（点）。
    var previewSlot: CGRect? { didSet { if isResting { aimAtPreview() } } }
    /// 正在问「谁在跳」：除了在做动作的那只，谁都不动（PlayScene.swift）。门口的新朋友也看这个。
    var isHushed = false { didSet { if isHushed != oldValue { actors.values.forEach { $0.hush(isHushed) } } } }
    /// 已经活过来的元素。
    private(set) var awakeIDs: Set<String> = []
    /// 画过几笔、还没画完的：也要看得见她的颜色。
    private(set) var drafts: Set<String> = []
    /// 每样东西现在褪掉几成颜色；正在慢慢变的从几成到几成。
    private var quiets: [String: Float] = [:]
    private var dimming: [String: (from: Float, to: Float, t: Float, time: Float)] = [:]
    /// 主角脚下的光；背景的灰调见 hush(_:)。
    private let mood = Mood()
    /// 涂好一个带出下一个。
    private(set) lazy var relay = Relay(world: self)
    /// 守护者之门的效果：长出来、亮星星、打开。
    private(set) lazy var gate = DoorScene(world: self)
    /// 小动物许愿，乌云送东西。
    private(set) lazy var wishes = WishScene(world: self)
    /// 涂好的动物自己演的小故事。
    private(set) lazy var stories = Stories(world: self)
    /// 台上演着时，别的动物不挡镜头（Aisle.swift）。
    private(set) lazy var aisle = Aisle(world: self)
    /// 正在说话的身体。
    let talk = Talk()
    /// 谁在说话（元素 id）；AppModel 换人时告诉它。
    var talker: String? {
        didSet {
            guard talker != oldValue else { return }
            talk.turn(to: talker)
            if let oldValue { actors[oldValue]?.doneTalking() }
            if let talker { actors[talker]?.attend(lookingAt: driver.pose.eye) }
        }
    }
    /// 每天的惊喜（Days/）：每帧叫一次；站在地上、小动物要绕开的东西。
    var onFrame: ((Float) -> Void)?
    var extras: [Presence] = []
    /// 谁身上穿着衣服（Wear/）。
    var clothes: [String: Clothes] = [:]
    /// 菜地（Garden/）。
    var garden: GardenScene?
    /// 颜色喷泉的水（Spring/）。
    var spring: SpringScene?
    /// 立在世界里的镜子（Mirror/）。
    var mirror: MirrorScene?
    /// 气球摊和牵着的气球（Parade/）。
    var parade: ParadeScene?
    /// 小动物做事时手边的气球、苹果（Doing/）。
    var doing: DoingScene?
    /// 送给客人的花和王冠（Welcome/）。
    var welcome: WelcomeScene?
    /// 潜水艇的灯（Patrol/）；它开出去了多远（世界里的米）。
    var patrol: PatrolScene?
    /// 宴会桌上的盖子和水果（Feast/）。
    var feast: FeastScene?
    /// 飞来飞去的文具（Tidy/）。
    var tidy: TidyScene?
    /// 玩具房里拿来拿去的玩具（Toys/）。
    var toys: ToysScene?
    /// 小故事里飞来飞去的那样东西（Tale/）。
    var tale: TaleScene?
    /// 星空电影的台子（Movie/）。
    var movie: MovieScene?
    /// 她随便画的，能吃能坐（Draw/）。
    var draws: DrawScene?
    var cruise: (entity: Entity, offset: SIMD3<Float>)?
    /// 孩子自己操控的小人（Kid/），没有就是 nil。
    var kid: Kid?
    /// 她点空地叫过去的那只（PlayScene.call）。
    weak var called: Role?
    /// 正在请孩子涂的那个。
    private(set) var invited: String?
    /// 正在醒来的背景，之前就是白的（请她涂的那个）或者看得见她的颜色（画过、涂好过），颜色直接换上，不从灰色里回来。
    private var wasInvited = false
    /// 等她发现：没涂过的东西轮流轻轻「呼吸」一下。元素 → 开始的时间和原来的姿态。
    private var hints: [String: (start: Float, rest: Transform)] = [:]
    private var nextHint: Float = 3
    /// 刚点到、正在弹的东西：开始的时间和原来的大小。
    private var pops: [String: (start: Float, rest: SIMD3<Float>)] = [:]
    /// 刚点到的树和草，从什么时候开始使劲摇。
    private var shakes: [ObjectIdentifier: Float] = [:]
    private var nextGlitter: Float = 0
    /// 彩虹亮了几道。
    private var litStripes = 0
    /// 正在进行的唤醒仪式，点一下跳过时直接落到结束的样子。
    private var ceremony: (id: String, image: CGImage, rest: Transform)?
    /// 正在从画纸里往岛上跳的（LeapShow.swift）；刚落地的那只，落地多久了。
    private var leap: LeapShow?
    private var landed: (id: String, time: Float)?
    /// 起跳的那一下，AppModel 放声音。
    var onTakeOff: (() -> Void)?
    /// 正在晕开颜色的那一样，走到哪了。
    private var ripple: (id: String, shape: Ripple)?
    /// 上一张还没换完又来了新的：等换完再换，不会闪。
    private var held: [String: (image: CGImage, over: Float)] = [:]
    /// 最近贴上的一张：同一张不再传一遍。仪式结束就放掉。
    private var worn: (id: String, image: CGImage)?

    // 镜头：围着 target 转，distance 远，pitch 俯仰，yaw 水平角
    private var driver: CameraDriver
    var target: SIMD3<Float> { driver.pose.target }
    var distance: Float { driver.pose.distance }
    var pitch: Float { driver.pose.pitch }
    var yaw: Float { driver.pose.yaw }
    /// 3D 画面的大小（点），WorldView 告诉它。
    var viewSize = CGSize(width: 1180, height: 820) {
        didSet {
            driver.rules.width = Float(viewSize.width)
            driver.rules.height = Float(viewSize.height)
        }
    }
    /// 双指放大时手指按着的东西的高度，整个手势里不变。
    private var pinchHeight: Float?
    /// 手指真的开始拖或捏（不是点一下）时叫一次。
    var onGrab: (() -> Void)?
    /// 演示脚本在拖镜头：过了这个时间还没有下一步，就算松手。
    private var scriptEnds: Float?
    /// 唤醒仪式里孩子自己动过镜头：完了就不再替她飞回全景。
    private var steered = false
    private let watch = CameraWatch()
    /// 离全景正面很远：亮出「回家」按钮。SwiftUI 里读它，只在值变了时刷新。
    var away: Bool { watch.away }
    /// 孩子停了一会儿没动：小手该指着谁。
    var hint: String? { watch.hint }
    /// 每样东西的外框，量一次就记住：中心相对它自己位置的偏移，和三边长。
    private var boxes: [ObjectIdentifier: (offset: SIMD3<Float>, extents: SIMD3<Float>)] = [:]
    /// 每样东西的真实外形，点选用。位置跟着实体走。
    private var shapes: [String: [(model: Entity, shape: TapShape)]] = [:]
    /// 镜头能去的地方，加载后在后台算好。
    private var field: CameraField?

    /// Intel 云端 Mac 的模拟器没有真 GPU，RealityKit 一加载模型就崩。
    static var unsupportedSimulator: Bool {
        #if targetEnvironment(simulator) && arch(x86_64)
        return true
        #else
        return false
        #endif
    }

    private let facing = Facing()

    init(pack: WorldPack, store: ArtStore) {
        self.pack = pack
        self.store = store
        let home = CameraPose(target: pack.camera.target.vec3, distance: pack.camera.distance,
                              pitch: pack.camera.pitch * .pi / 180, yaw: pack.camera.yaw * .pi / 180)
        driver = CameraDriver(rules: CameraRules(home: home, halfView: 40 * .pi / 360))
        camera.camera.fieldOfViewInDegrees = 40
        root.addChild(camera)
        // 灯光：暖色主光带柔影 + 冷色补光，和美术渲染的 A 画风一致
        let key = DirectionalLight()
        key.light.color = UIColor(hex: "#fff2df")
        key.light.intensity = 3200
        key.shadow = DirectionalLightComponent.Shadow(maximumDistance: 30, depthBias: 2)
        key.look(at: .zero, from: [-6, 12, 8], relativeTo: nil)
        root.addChild(key)
        let fill = DirectionalLight()
        fill.light.color = UIColor(hex: "#d6e8ff")
        fill.light.intensity = 1400
        fill.look(at: .zero, from: [7, 6, -6], relativeTo: nil)
        root.addChild(fill)
        placeCamera()
    }

    // MARK: 加载

    func load() async throws {
        if FileManager.default.fileExists(atPath: pack.url("door.usdz").path) {
            // 门保留原来的发光材质，不转卡通着色，门里的光才是亮的
            doorModel = try? await Entity(contentsOf: pack.url("door.usdz"))
        }
        // 提前读的那个可能中途不要了：早点停下，别去改两个世界共用的光影
        try Task.checkCancellation()
        LightVolume.use(pack.url("light.png"))
        let island = try await Entity(contentsOf: pack.model(pack.scene, isFine: isFine))
        Toon.apply(to: island)
        root.addChild(island)
        for gem in pack.gems {
            guard let e = island.findEntity(named: gem.entity) else { continue }
            e.generateCollisionShapes(recursive: true)
            e.components.set(InputTargetComponent())
            e.isEnabled = false
            gems[ObjectIdentifier(e)] = gem
            gemEntities.append(e)
            gemRests.append(e.transform)
            gemMotions.append(GemMotion())
        }
        var painted: [String: CGImage] = [:]
        for element in pack.elements {
            try Task.checkCancellation()
            let entity: Entity
            switch element.kind {
            case .scenery:
                guard let name = element.entity, let found = island.findEntity(named: name) else { continue }
                entity = found
                if let motion = element.motion, motion != "none" { motions.append((found, motion, found.transform, Turning.axis(motion, of: element, entity: found, in: root))) }
            case .actor:
                guard let file = element.file else { continue }
                var fur = wantsFur ? pack.furry(element) : nil
                if fur != nil {
                    if let sheet = pack.sheet(for: element), let lines = pack.furLines(element) { coats[element.id] = (sheet, lines) } else { fur = nil }
                }
                let model = try await Entity(contentsOf: fur ?? pack.model(file, isFine: isFine))
                Toon.apply(to: model, hasFur: fur != nil)
                let holder = Entity()
                holder.name = element.id
                // 中间这一层只管说话时的动作（Talk.swift）
                let bob = Entity()
                bob.addChild(model)
                holder.addChild(bob)
                talk.join(element.id, body: bob)
                holder.position = element.home?.vec3 ?? .zero
                holder.orientation = Actor.facing(element)
                if let s = element.scale, s != 1 { model.scale *= SIMD3(repeating: s) }
                standing[element.id] = holder.clone(recursive: true)
                root.addChild(holder)
                entity = holder
                actors[element.id] = Actor(element: element, entity: holder, model: model, nav: pack.nav)
            }
            entities[element.id] = entity
            shapes[element.id] = Self.tapShapes(of: entity)
            if element.isInTheSky, element.place != .far {
                // 月亮、星星夜里自己发光，别的跟着天色变暗
                if element.id.hasPrefix("moon") || element.id.hasPrefix("star") { Toon.glowOwn(entity) } else { Toon.keepClear(entity) }
            }
            // 没画过的是黑白的：白底加墨线
            let saved = store.art(world: pack.id, element: element.id)
            let drawn = saved == nil ? nil : store.freshTexture(world: pack.id, element: element.id, sheet: { pack.sheet(for: element) })
            if drawn != nil { drafts.insert(element.id) }
            if let image = drawn ?? (element.blank == "model" ? nil : blankTexture(element)) {
                paint(element.id, with: image)
            }
            actors[element.id]?.wake(saved?.isAwake == true)
            if saved?.isAwake == true {
                awakeIDs.insert(element.id)
                painted[element.id] = drawn
            }
            hush(element.id)
        }
        hushScenery(island)
        measureField()
        try Task.checkCancellation()
        relay.begin(painted: painted)
        lush = Lush.make(for: self)
    }

    /// 没涂过时的贴图：白纸 + 线稿。
    private func blankTexture(_ element: WorldPack.Element) -> CGImage? {
        guard let sheet = pack.sheet(for: element) else { return nil }
        return PaperEngine(artID: "blank", sheet: sheet).textureImage()
    }

    // MARK: 画面的主次

    /// 没涂的背景退到后面，主角和涂好的醒目。fade：正在活过来时，颜色还剩几成没回来。
    /// slowly：慢慢变白、变灰，不一下子换；time 是几秒。
    private func hush(_ id: String, fade: Float = 0, slowly: Bool = false, time: Float = 0.5) {
        guard entities[id] != nil else { return }
        let awake = awakeIDs.contains(id), hero = pack.isHero(id), quiet = Mood.quiet(pack.element(id))
        let goal: Float = hero || invited == id ? 0 : awake || drafts.contains(id) ? quiet.amount * fade : quiet.amount
        if slowly, isShown, let now = quiets[id], now != goal {
            dimming[id] = (now, goal, 0, time)
        } else {
            dimming[id] = nil
            dim(id, to: goal)
        }
        let glows = actors[id] != nil && hero || invited == id && pack.element(id)?.isBackdrop != true
        if glows, !awake { mood.lightUp(id, isAir: actors[id]?.medium == .air, in: root) } else { mood.putOut(id) }
    }

    private func dim(_ id: String, to amount: Float) {
        guard let entity = entities[id] else { return }
        Toon.hush(entity, tone: Mood.quiet(pack.element(id)).tone, amount: amount)
        quiets[id] = amount
        lush?.dress(id)
    }

    private func stepDimming(_ dt: Float) {
        for (id, one) in dimming {
            let t = min(one.t + dt / one.time, 1)
            dimming[id] = t < 1 ? (one.from, one.to, t, one.time) : nil
            dim(id, to: one.from + (one.to - one.from) * Ease.smooth(t))
        }
    }

    /// 线退到后面几成，见 Toon.soft。
    func softness(of id: String) -> Float { Toon.soft(quiets[id] ?? 0) }

    /// 请孩子来涂这一个：它变白发光，别的主角暗一点。nil 是谁也不请。
    func invite(_ id: String?) {
        let old = invited
        invited = id
        for (key, actor) in actors { actor.isInvited = key == id }
        for one in [old, id].compactMap({ $0 }) { hush(one, slowly: true) }
    }

    func showHint(_ id: String?) { if watch.hint != id { watch.hint = id } }

    // MARK: 接力要量的

    /// 东西的正中间，会动的跟着它走。
    func middle(of id: String) -> SIMD3<Float> { actors[id]?.center ?? box(id).center }
    /// 它待会儿会在哪：正在天上飞的会回落脚点。
    func resting(of id: String) -> SIMD3<Float> {
        guard let actor = actors[id], actor.medium == .air else { return middle(of: id) }
        return actor.home + SIMD3<Float>(0, actor.middle, 0)
    }
    /// 照着一样东西复制一个小的，她画的都在上面：最长的一边 size 米，底边正中在原点。
    func copy(of id: String, size: Float) -> Entity? {
        guard let source = entities[id] else { return nil }
        let box = self.box(of: source), copy = source.clone(recursive: true), middle = Entity(), k = size / max(box.extents.max(), 0.01)
        copy.transform = Transform(matrix: still(source))
        copy.isEnabled = true
        middle.addChild(copy)
        middle.scale = SIMD3(repeating: k)
        middle.position = (SIMD3<Float>(0, box.extents.y / 2, 0) - box.center) * k
        return middle
    }

    func box(_ id: String) -> (center: SIMD3<Float>, extents: SIMD3<Float>) { entities[id].map { box(of: $0) } ?? (.zero, .zero) }
    func length(of id: String) -> Float { actors[id]?.size ?? box(id).extents.max() }
    /// 花草、石头这种小布景。
    func isSmall(_ element: WorldPack.Element) -> Bool {
        element.kind == .scenery && !element.isBackdrop && !element.isInTheSky && element.isSpread != true
            && entities[element.id] != nil && box(element.id).extents.max() < Self.smallThing
    }
    func isOnScreen(_ p: SIMD3<Float>) -> Bool {
        guard let s = screenPoint(p, in: viewSize) else { return false }
        return s.x > -30 && s.y > -30 && s.x < viewSize.width + 30 && s.y < viewSize.height + 30
    }

    /// 从 base 往两边找，挑一个没有动物、树、房子挡在前面的角度。spots：要看见的几处。
    private func clearYaw(_ spots: [SIMD3<Float>], target: SIMD3<Float>, pitch: Float, distance: Float, from base: Float) -> Float {
        freeYaw(spots, target: target, pitch: pitch, distance: distance, from: base) ?? base
    }

    /// 哪个角度都有东西挡着时是 nil。fits：这个角度还要满足什么。
    /// clearing：地上的动物会自己让开（Aisle.swift），不为它们转角度。
    private func freeYaw(_ spots: [SIMD3<Float>], target: SIMD3<Float>, pitch: Float, distance: Float, from base: Float, clearing: Bool = false,
                         where fits: (CameraPose) -> Bool = { _ in true }) -> Float? {
        let ground = Surroundings(field: field)
        func isFree(_ turn: Float) -> Bool {
            let pose = CameraPose(target: target, distance: distance, pitch: pitch, yaw: base + turn), eye = pose.eye
            return fits(pose) && spots.allSatisfy { spot in
                guard ground.sees(from: eye, spot, slack: 0.5) else { return false }
                let way = eye - spot, long = max(simd_length_squared(way), 0.0001)
                return actors.values.allSatisfy { actor in
                    if clearing, actor.medium == .land { return true }
                    let c = actor.center
                    if simd_distance(c, spot) < actor.size * 0.5 { return true }
                    let k = min(max(simd_dot(c - spot, way) / long, 0), 1)
                    return simd_distance(spot + way * k, c) > actor.size * 0.5 + 0.1
                }
            }
        }
        let turns: [Float] = [0, 0.35, -0.35, 0.7, -0.7, 1.05, -1.05, 1.4, -1.4, 1.9, -1.9, 2.5, -2.5]
        return turns.first(where: isFree).map { base + $0 }
    }

    /// 把两处一起收进画面，方向尽量不变。同一处就是凑近看它。room：里面有大个子时再退几米。
    func frame(_ a: SIMD3<Float>, _ b: SIMD3<Float>, duration: Float, room: Float) {
        // 高处的气球、风筝凑不近，看完整的世界
        if [a, b].contains(where: { driver.rules.isWide(look: $0, span: 0) }) {
            overview(around: nil, duration: duration)
            return
        }
        let d = min(max(simd_distance(a, b) * 1.75 + 3.2 + room, 3.2), driver.rules.home.distance)
        let target = (a + b) / 2, pitch = driver.rules.rig.pitch(at: d) - 0.12
        fly(to: CameraPose(target: target, distance: d, pitch: pitch, yaw: clearYaw([a, b], target: target, pitch: pitch, distance: d, from: yaw)), duration: duration, slack: 0.8)
    }

    /// 画了几笔就退出：先换上她画的样子，还没活过来。
    func showDraft(_ id: String, with image: CGImage) {
        drafts.insert(id)
        paint(id, with: image)
        worn = nil
        hush(id, slowly: true)
    }

    /// 岛底下的云、泥土这些不能涂的布景也压暗一点，不比主角亮。
    private func hushScenery(_ entity: Entity) {
        if entity.name.hasPrefix("shadow_") || entities.values.contains(where: { $0 === entity }) || gems[ObjectIdentifier(entity)] != nil { return }
        Toon.dress(entity, tone: Mood.rest, amount: 1)
        for child in entity.children { hushScenery(child) }
    }

    // MARK: 换贴图

    /// 把孩子的画换成这个元素所有模型的颜色贴图。新画面里旧的在 over 秒里慢慢化成新的。
    func paint(_ id: String, with image: CGImage, over: Float = 0.45) {
        if held[id].map({ $0.image === image }) ?? (worn?.id == id && worn?.image === image) { return }
        if isShown, ripple?.id == id || lush?.isMelting(id) == true {
            held[id] = (image, over)
            return
        }
        guard entities[id] != nil, let texture = try? TextureResource.generate(from: picture(id, image), options: .init(semantic: .color)) else { return }
        let old = lush?.paper(id)
        put(texture, on: id, from: image)
        lush?.repaint(id, from: old, over: over)
    }

    /// 真正贴到身上的那张。存下的画带着整张线稿；长毛的动物身上只留鼻子和嘴的线，用存着的填色和笔迹重新合成，画一笔不少。
    private func picture(_ id: String, _ image: CGImage) -> CGImage {
        guard let coat = coats[id] else { return image }
        return store.open(world: pack.id, element: id, sheet: coat.sheet).textureImage(coat: coat.lines) ?? image
    }

    /// 画板的小预览也只印这几条线。不长毛的是 nil。
    func furLines(of id: String) -> CGImage? { coats[id]?.lines }

    /// 贴上去，别的都不管。
    private func put(_ texture: TextureResource, on id: String, from image: CGImage) {
        guard let entity = entities[id] else { return }
        Self.visitModels(entity) { model in
            guard !Toon.isShadow(model), var component = model.components[ModelComponent.self] else { return }
            component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
            model.components.set(component)
        }
        if pack.element(id)?.blank == "model" { skyCells = SoftPaint.cells(of: image) }
        if isShown { worn = (id, image) }
    }

    /// 每帧：晕开的走一步；等着换的，前一张换完了就换。
    private func stepPaint(_ dt: Float) {
        if var now = ripple {
            let wasOver = now.shape.isOver
            now.shape.step(min(dt, 0.1))
            ripple = now.shape.isDone ? nil : now
            showRipple()
            if now.shape.isOver, !wasOver {
                if let entity = entities[now.id] { Lush.blend(entity, old: 0) }
                lush?.gather(now.id)
            }
        } else if let next = held.first(where: { lush?.isMelting($0.key) != true }) {
            held[next.key] = nil
            paint(next.key, with: next.value.image, over: next.value.over)
        }
    }

    /// 走到哪了告诉着色器：新画面放在共用的消息里，旧画面放在材质自己的三个数里。
    func showRipple() {
        lush?.ripple = ripple?.shape
        guard let ripple, lush?.paints(ripple.id) != true, let entity = entities[ripple.id] else { return }
        let told = ripple.shape.told
        Lush.change(entity) { m in
            guard !Toon.isInk(m) else { return }
            m.roughness.scale = told.x
            m.metallic.scale = told.y
            m.clearcoat.scale = told.z / Float(Ripple.steps)
        }
    }

    private static func visitModels(_ entity: Entity, _ body: (Entity) -> Void) {
        if entity.components.has(ModelComponent.self) { body(entity) }
        for child in entity.children { visitModels(child, body) }
    }

    // MARK: 活过来（SPEC 5.3）

    /// 孩子画好了：约 2.5 秒的唤醒仪式。角色带着她的笔迹浮起、眨眼动耳朵、跳下来落地开始走；
    /// 环境元素的颜色从她第一笔的地方向外晕开。old 是之前的贴图（没有就是黑白线稿），point 是第一笔在纸上的位置。
    /// 中途可以被 settleAwakening() 直接跳到结束。
    /// page：屏幕上的那张纸，给了它，角色就从纸里跳出来落到岛上；没给就在原地浮起来。
    func awaken(_ id: String, image: CGImage, old: CGImage?, from point: CGPoint?, page: LeapShow.Page? = nil) async {
        guard let element = pack.element(id), let entity = entities[id] else { return }
        settleAwakening()
        endHint(id)
        let isFirst = !awakeIDs.contains(id)
        wasInvited = invited == id || drafts.contains(id) || !isFirst
        actors[id]?.standStill()
        if let pop = pops.removeValue(forKey: id) { entity.scale = pop.rest }
        awakeIDs.insert(id)
        ceremony = (id, image, entity.transform)
        relay.wakeUp(id, image: image, isFirst: isFirst, waits: page != nil && actors[id] != nil && !UIAccessibility.isReduceMotionEnabled)
        hush(id, fade: actors[id] == nil && !wasInvited ? 1 : 0, slowly: true)
        guard !UIAccessibility.isReduceMotionEnabled else {
            settleAwakening()
            return
        }
        func wait(_ s: Double) async -> Bool {
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            return !Task.isCancelled && ceremony?.id == id
        }
        if let actor = actors[id], let page {
            paint(id, with: image)
            actor.inCeremony = true
            let yaw = leapView(actor)
            if let standing = standing[id], let show = LeapShow(element: element, standing: standing, real: entity, actor: actor, page: page, waits: isResting, in: root) {
                show.onTakeOff = { [weak self] in self?.onTakeOff?() }
                show.onFollow = { [weak self] in self?.leapView(actor, from: yaw, isNear: true) }
                leap = show
                stepLeap(0)
                rest(false)      // 都摆好了镜头才转回来，画板底下已经是同一张纸
                let latest = Date().addingTimeInterval(8)      // 世界半路停了也不会一直等
                while !show.hasLanded, Date() < latest { guard await wait(0.01) else { return } }
                show.end()
                leap = nil
            }
            // 落地：身子一弹，颜色从脚下散开，它高兴一下
            landed = (id, 0)
            sparkle(at: entity, size: max(actor.size * 0.6, 0.3))
            relay.celebrate()
            guard await wait(0.3) else { return }
            actor.cheer()
            guard await wait(1) else { return }
            settleAwakening()
            return
        }
        sparkle(at: entity, size: max(element.paintCamera.orthoHeight, 0.4))
        if let actor = actors[id] {
            let rest = entity.transform
            paint(id, with: image)
            actor.inCeremony = true
            // 带着笔迹浮起来，轻轻放大
            var up = rest
            up.translation.y += 0.3
            up.scale = rest.scale * 1.15
            entity.move(to: up, relativeTo: entity.parent, duration: 0.6, timingFunction: .easeOut)
            guard await wait(0.6) else { return }
            actor.cheer()  // 眨眼、动耳朵
            guard await wait(0.7) else { return }
            // 跳下来，落地
            entity.move(to: rest, relativeTo: entity.parent, duration: 0.4, timingFunction: .easeIn)
            guard await wait(0.45) else { return }
            sparkle(at: entity, size: 0.3)
            // 开心的动作播完再开始过日子
            guard await wait(0.25) else { return }
        } else {
            await reveal(id, from: { old ?? self.blankTexture(element) }, to: image, center: point)
            guard ceremony?.id == id, !Task.isCancelled else { return }
            bloom(entity)
        }
        settleAwakening()
    }

    /// 纸和它都画出来了，画板可以淡掉了。
    var isLeapReady: Bool { leap?.isReady ?? !isAwakening }
    var isLeaping: Bool { leap != nil }
    /// 画板开始淡：它可以动了。
    func startLeap() { leap?.isWaiting = false }

    private func stepLeap(_ dt: Float) {
        leap?.update(dt: dt, eye: driver.pose.eye, target: driver.pose.target, halfView: halfView, size: viewSize)
        guard var now = landed, let entity = entities[now.id], let rest = ceremony?.rest else { return }
        now.time += dt
        entity.scale = rest.scale * PaperLeap.landing(now.time)
        landed = now
    }

    /// 看它从纸里跳出去的镜头：远一点，看得见它要落在岛上哪里；落地前凑近。
    /// from：已经挑好的方向。返回这次用的方向。
    @discardableResult
    private func leapView(_ actor: Actor, from chosen: Float? = nil, isNear: Bool = false) -> Float {
        let size = max(actor.size, 0.25), center = actor.center
        let far = min(max(size * 5.5, 3.5), 11), near = max(size * 2.8, 1.3)
        if isNear {
            fly(to: CameraPose(target: center + SIMD3<Float>(0, size * 0.15, 0), distance: near, pitch: driver.pose.pitch * 0.7, yaw: chosen ?? yaw),
                duration: 1, slack: size * 0.6)
            return chosen ?? yaw
        }
        let face = actor.upright.act([1, 0, 0]), side = simd_quatf(angle: 0.55, axis: [0, 1, 0]).act(face)
        let usual = atan2(side.x, side.z)
        var pitch: Float = -0.35, turn = usual
        for lower: Float in [-0.35, -0.6, -0.9] {
            guard let free = freeYaw([center], target: center, pitch: lower, distance: far, from: usual) else { continue }
            (pitch, turn) = (lower, free)
            break
        }
        fly(to: CameraPose(target: center, distance: far, pitch: pitch, yaw: turn), duration: 0, slack: size * 0.6)
        actor.turnNow(to: driver.pose.eye)      // 落地时脸朝着孩子
        ceremony?.rest = actor.entity.transform
        return turn
    }

    /// 唤醒仪式直接落到结束的样子：贴图换好、位置复原、角色开始自己的行为。
    func settleAwakening() {
        guard let current = ceremony else { return }
        ceremony = nil
        leap?.end()
        leap = nil
        landed = nil
        keepsClear = false      // 马上要跑去带路了，不能再拦着
        paint(current.id, with: current.image)      // 已经贴着这张就不再传
        if worn?.id == current.id { worn = nil }
        hush(current.id, slowly: true)
        if let entity = entities[current.id] {
            entity.stopAllAnimations(recursive: false)
            entity.transform = current.rest
        }
        if let actor = actors[current.id] {
            actor.inCeremony = false
            actor.wake(true)
        }
        relay.hands = steered
        if !relay.finish(current.id), actors[current.id] != nil, !steered { overview(around: current.id) }
        steered = false
    }

    var isAwakening: Bool { ceremony != nil }
    /// 画板刚收起、仪式马上开始：镜头正转过去。
    var keepsClear = false
    /// 有东西正在活过来：别的动物原地等着，不走到镜头前面挡住它。
    var isMakingRoom: Bool { isAwakening || keepsClear }

    /// 不放仪式，直接活过来（演示录像一次唤醒全部时用）。
    func wakeNow(_ id: String, image: CGImage) {
        endHint(id)
        awakeIDs.insert(id)
        hush(id)
        paint(id, with: image)
        actors[id]?.wake(true)
    }

    /// 颜色从第一笔的地方一圈圈晕开。新的一张在后台传好，和旧的一起贴着，之后每帧只改走到第几步（stepPaint）。
    /// 旧的就用现在贴着的那张；身上没有贴图的（没涂过的天空）才用 blank 另做一张。
    private func reveal(_ id: String, from blank: () -> CGImage?, to new: CGImage, center point: CGPoint?) async {
        func isOn() -> Bool { ceremony?.id == id && !Task.isCancelled }
        // 上一次换的还没换完：等它
        while isOn(), ripple != nil || held[id] != nil || lush?.isMelting(id) == true { try? await Task.sleep(nanoseconds: 16_000_000) }
        guard isOn(), let entity = entities[id] else { return }
        let texture = try? await TextureResource(image: new, options: .init(semantic: .color))
        guard isOn() else { return }
        var was = Lush.paper(of: entity)
        if was == nil, let plain = blank(), let made = try? await TextureResource(image: plain, options: .init(semantic: .color)) {
            was = CustomMaterial.BaseColor(tint: .white, texture: CustomMaterial.Texture(made))
        }
        guard isOn() else { return }
        guard let texture, let was else { return paint(id, with: new) }
        let shape = Ripple(from: point)
        ripple = (id, shape)
        put(texture, on: id, from: new)
        Lush.keepOld(entity, paper: was, isSpreading: true)
        showRipple()
        lush?.spread(id, from: was, as: shape)
        for step in 1..<Ripple.steps {
            guard isOn() else { return }
            hush(id, fade: wasInvited ? 0 : 1 - Float(step) / Float(Ripple.steps), slowly: true, time: 0.09)
            try? await Task.sleep(nanoseconds: UInt64(Ripple.stepTime * 1_000_000_000))
        }
    }

    /// 一团小光点，唤醒和落地时用。
    private func sparkle(at entity: Entity, size: Float) { sparkle(at: entity.visualBounds(relativeTo: nil).center, size: size, colors: []) }

    /// colors：孩子用的颜色，空的就用原来的金光。
    func sparkle(at center: SIMD3<Float>, size: Float, colors: [SIMD3<Float>]) {
        var particles = ParticleEmitterComponent.Presets.magic
        particles.emitterShape = .sphere
        particles.emitterShapeSize = SIMD3(repeating: min(size, 2) * 0.5)
        particles.burstCount = 90
        particles.isEmitting = false
        if let a = colors.first, let b = colors.last {
            func color(_ c: SIMD3<Float>) -> UIColor { UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1) }
            particles.mainEmitter.color = .constant(.random(a: color(a), b: color(b)))
        }
        let spark = Entity()
        spark.components.set(particles)
        root.addChild(spark)
        spark.setPosition(center, relativeTo: nil)
        if var p = spark.components[ParticleEmitterComponent.self] {
            p.burst()
            spark.components.set(p)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            spark.removeFromParent()
        }
    }

    private func bloom(_ entity: Entity) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        var big = entity.transform
        big.scale *= 1.12
        let rest = entity.transform
        entity.move(to: big, relativeTo: entity.parent, duration: 0.18, timingFunction: .easeOut)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            entity.move(to: rest, relativeTo: entity.parent, duration: 0.3, timingFunction: .easeInOut)
        }
    }

    // MARK: 点选

    /// 点到的实体属于哪个元素。往上找到元素自己的实体为止。
    func element(for hit: Entity) -> WorldPack.Element? {
        var e: Entity? = hit
        while let current = e {
            if let id = entities.first(where: { $0.value === current })?.key { return pack.element(id) }
            if current === door { return nil }
            e = current.parent
        }
        return nil
    }

    /// 点到的是不是魔法宝石。
    func gem(for hit: Entity) -> WorldPack.Gem? {
        var e: Entity? = hit
        while let current = e {
            if let gem = gems[ObjectIdentifier(current)] { return gem }
            e = current.parent
        }
        return nil
    }

    /// 挑战开始时宝石一颗接一颗冒出来，结束时缩回去。
    func showGems(_ visible: Bool) {
        for (i, e) in gemEntities.enumerated() {
            guard visible else {
                gemMotions[i].hide()
                continue
            }
            if !e.isEnabled {
                e.isEnabled = true
                e.transform = gemRests[i]
                if let spot = gems[ObjectIdentifier(e)]?.show, spot.count == 3 { e.setPosition(spot.vec3, relativeTo: nil) }
                // 点选用的外框只量一次：趁它还是原来的大小先量好
                _ = box(of: e)
            }
            gemMotions[i].show(after: Float(i) * 0.07)
        }
        stepGems(0)
    }

    func cheerGem(_ id: String) {
        if let i = gemIndex(id) { gemMotions[i].cheer() }
    }

    /// 点到了这颗：不管对不对，先动一下。
    func pressGem(_ id: String) {
        if let i = gemIndex(id) { gemMotions[i].press() }
    }

    private func gemIndex(_ id: String) -> Int? { gemEntities.firstIndex { gems[ObjectIdentifier($0)]?.id == id } }

    private func stepGems(_ dt: Float) {
        for (i, e) in gemEntities.enumerated() where e.isEnabled {
            if UIAccessibility.isReduceMotionEnabled { gemMotions[i].settle() } else { gemMotions[i].step(dt) }
            let now = gemMotions[i]
            e.scale = gemRests[i].scale * max(now.size, 0.01)
            // 绕世界的竖直方向转；岛自己有转向，所以换到它的坐标里算
            let up = simd_normalize(e.parent?.convert(direction: [0, 1, 0], from: nil) ?? [0, 1, 0])
            e.orientation = simd_quatf(angle: now.angle, axis: up) * gemRests[i].rotation
            if now.isGone { e.isEnabled = false }
        }
    }

    /// 答对了：从它身上散开一团金光。宝石和动物都行。
    func praise(_ id: String) {
        if let i = gemIndex(id) {
            sparkle(at: box(of: gemEntities[i]).center, size: 0.6, colors: [])
        } else if entities[id] != nil {
            sparkle(at: middle(of: id), size: max(length(of: id), 0.5), colors: [])
        }
    }

    /// 点了涂好的花草、树、房子：散开几点她用过的颜色。动物会自己开心，不用这个。
    func glitter(_ id: String) {
        guard actors[id] == nil, awakeIDs.contains(id), entities[id] != nil, time > nextGlitter else { return }
        nextGlitter = time + 0.4      // 连着点时不一层层叠上去
        sparkle(at: middle(of: id), size: min(length(of: id), 1), colors: relay.inks(of: id))
    }

    /// 等她久了，指给她看是哪一个：小动物蹦一下，别的闪一下。
    func beckon(_ id: String) {
        if let actor = actors[id] { actor.hopForJoy() } else { glitter(id) }
    }

    /// 让一片光一直朝着镜头，见 Facing。拿走了的下一帧自己清掉。
    func keepFacing(_ entity: Entity) { facing.add(entity) }

    /// 缩小消失，不是突然没了。
    func shrinkAway(_ entity: Entity) {
        guard entity.parent != nil, !UIAccessibility.isReduceMotionEnabled else { return entity.removeFromParent() }
        var small = entity.transform
        small.scale *= 0.02
        entity.move(to: small, relativeTo: entity.parent, duration: 0.22, timingFunction: .easeIn)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 240_000_000)
            entity.removeFromParent()
        }
    }

    /// 彩虹：孩子在这个世界里每用一种新颜色，彩虹就多亮一道（最多七道）。她自己画过彩虹就用她的画。
    func refreshRainbow(colors: [String]) {
        guard let element = pack.elements.first(where: { $0.earnsColors == true }), store.art(world: pack.id, element: element.id)?.isAwake != true,
              let sheet = pack.sheet(for: element) else { return }
        // 色带从外到内：块越高越靠外
        let w = TracedArt.width
        var top = [Int: Int](), bottom = [Int: Int]()
        for (i, label) in sheet.art.labels.enumerated() where sheet.inside.contains(Int(label)) {
            let r = Int(label), y = i / w
            top[r] = min(top[r] ?? y, y)
            bottom[r] = max(bottom[r] ?? y, y)
        }
        let height: (Int) -> Int = { bottom[$0, default: 0] - top[$0, default: 0] }
        let stripes = sheet.bands.isEmpty ? sheet.inside.sorted { height($0) > height($1) } : sheet.bands
        var fills: [String: String] = [:]
        for (stripe, color) in zip(stripes, colors.prefix(7)) { fills[String(stripe)] = color }
        let engine = PaperEngine(artID: element.id, sheet: sheet, fills: fills)
        if let image = engine.textureImage() { paint(element.id, with: image) }
        // 多亮了一道：弹一下，撒几点那道颜色。刚打开世界时不算
        let lit = min(colors.count, stripes.count)
        if isShown, lit > litStripes, let new = colors.prefix(lit).last {
            pop(element.id)
            sparkle(at: middle(of: element.id), size: 2, colors: [UIColor(hex: new).rgb])
        }
        litStripes = lit
    }

    func isDoor(_ hit: Entity) -> Bool {
        var e: Entity? = hit
        while let current = e {
            if current === door { return true }
            e = current.parent
        }
        return false
    }

    /// 点到了：先转过来看着孩子，再开心一下。
    func greet(_ id: String) { actors[id]?.cheer(lookingAt: camera.position(relativeTo: nil)) }

    // MARK: 小动物好点中

    /// 点在动物附近多少点以内算点中（正好点在别的东西身上时要更近）；手指偏了时，离边多少点以内的东西也算
    /// （天空上宽松，草地上只算小东西）。和 playground/src/rules.js 的 pick 一致。
    private static let near: CGFloat = 44, nearSolid: CGFloat = 24, smallThing: Float = 1.2
    private static let nearInSky: CGFloat = 40, nearOnGround: CGFloat = 22
    /// 点在天空上时，画面里比 boxMost 还大的东西不按方框算；改看手指周围几圈（点）碰不碰得到它真实的外形。
    private static let boxMost: CGFloat = 90, ringsOnGround: [CGFloat] = [12], ringsInSky: [CGFloat] = [12, 26, 40]

    /// 手指点在 point，点到了什么。偏了一点就算最近的那个；天空不会被点到，要用单独的按钮涂。
    func pick(at point: CGPoint) -> Entity? {
        relay.touch()
        let hit = pickThing(at: point)
        if let kid, kid.isTouched(at: point, over: hit, in: self) { return kid.holder }
        return hit
    }

    private func pickThing(at point: CGPoint) -> Entity? {
        let hit = plainPick(at: point), id = hit.flatMap { element(for: $0) }?.id
        // 点的就是正在许愿的那只：不让给旁边请来的
        if let id, id == wishes.who { return hit }
        guard let next = invited, id != next, pack.element(next)?.isBackdrop != true else { return hit }
        // 正好点中门、宝石、别的没涂的，就听她的
        if let hit, id == nil || !awakeIDs.contains(id ?? "") { return hit }
        // 请来的下一个被涂好的挡住了一点：离它近就算点它
        guard let c = circle(around: next), hypot(c.center.x - point.x, c.center.y - point.y) < min(c.radius, 90) else { return hit }
        return entities[next]
    }

    private func plainPick(at point: CGPoint) -> Entity? {
        let hit = struck(at: point)
        if let hit, isDoor(hit) || gem(for: hit) != nil { return hit }
        let element = hit.flatMap { self.element(for: $0) }
        if element?.kind == .actor { return hit }
        let solid = element.map { !$0.isBackdrop } ?? false
        // 宝石只在挑战里出现，偏一点也算它；门偏一点也算，但不抢正好点中的东西
        var special = gemEntities.filter { $0.isEnabled }
        if !solid, let door { special.append(door) }
        let eye = camera.position(relativeTo: nil), scenery = Surroundings(field: field)
        special = special.filter { scenery.sees(from: eye, box(of: $0).center, slack: 0.5) }
        if let found = nearest(to: point, within: Self.nearOnGround, among: special) { return found }
        // 正好点在别的东西身上：动物要近得多才算，大个子（独角兽）身边的空处也不算
        if let animal = actor(near: point, within: solid ? Self.nearSolid : Self.near, strict: solid) { return animal.entity }
        // 桥栏杆是镂空的，后面的动物看得见，就该点得中
        if solid, element?.id == stories.rail, let animal = actor(near: point, within: Self.nearSolid, strict: true, seeThrough: true) { return animal.entity }
        if solid { return hit }
        let onGround = element != nil
        var things: [Entity] = []
        for e in pack.elements where e.kind == .scenery && !e.isBackdrop {
            guard let entity = entities[e.id] else { continue }
            // 点在草地上时大房子大树不抢
            if onGround, box(of: entity).extents.max() >= Self.smallThing { continue }
            things.append(entity)
        }
        return nearest(to: point, within: onGround ? Self.nearOnGround : Self.nearInSky, among: things, biggest: onGround ? .infinity : Self.boxMost)
            ?? brushed(at: point, rings: onGround ? Self.ringsOnGround : Self.ringsInSky) ?? hit
    }

    /// 手指有粗细：正好点在栅栏缝、树干旁边时，看一圈一圈外面碰不碰得到真实的外形。
    private func brushed(at point: CGPoint, rings: [CGFloat]) -> Entity? {
        for r in rings {
            for k in 0..<8 {
                let a = CGFloat(k) * .pi / 4
                guard let e = struck(at: CGPoint(x: point.x + cos(a) * r, y: point.y + sin(a) * r)),
                      let element = self.element(for: e), element.kind == .scenery, !element.isBackdrop else { continue }
                return e
            }
        }
        return nil
    }

    /// 一样东西里每个模型的三角形，影子不算。
    private static func tapShapes(of entity: Entity) -> [(model: Entity, shape: TapShape)] {
        var list: [(model: Entity, shape: TapShape)] = []
        visitModels(entity) { model in
            guard !Toon.isShadow(model), let mesh = model.components[ModelComponent.self]?.mesh else { return }
            let contents = mesh.contents, materials = model.components[ModelComponent.self]?.materials ?? []
            // 毛不用算：点到身子就是点到它，几万根毛算起来太慢
            let fur = Set(materials.indices.filter { (materials[$0] as? CustomMaterial).flatMap(Toon.coat(of:)) == .fur })
            var shape = TapShape()
            for instance in contents.instances {
                guard let one = contents.models[instance.model] else { continue }
                for part in one.parts where !fur.contains(part.materialIndex) {
                    let points = part.positions.elements.map { p -> SIMD3<Float> in
                        let q = instance.transform * SIMD4<Float>(p.x, p.y, p.z, 1)
                        return SIMD3<Float>(q.x, q.y, q.z)
                    }
                    shape.add(points: points, triangles: part.triangleIndices?.elements)
                }
            }
            if !shape.isEmpty { list.append((model, shape)) }
        }
        return list
    }

    /// 从 origin 沿 way 看过去，多远碰到这样东西（way 的几倍）。0.05 以内贴着镜头的不算。
    private func reach(_ id: String, from origin: SIMD3<Float>, along way: SIMD3<Float>) -> Float? {
        var best: Float?
        for (model, shape) in shapes[id] ?? [] {
            let inverse = model.transformMatrix(relativeTo: nil).inverse
            let o = inverse * SIMD4<Float>(origin.x, origin.y, origin.z, 1), w = inverse * SIMD4<Float>(way.x, way.y, way.z, 0)
            guard let t = shape.hit(from: SIMD3<Float>(o.x, o.y, o.z), along: SIMD3<Float>(w.x, w.y, w.z), beyond: 0.05) else { continue }
            best = min(best ?? t, t)
        }
        return best
    }

    /// 屏幕上这一点正好指着的东西，按真实外形算，天空和影子不算。门和宝石中间是空的也要点得中，还用方盒子。
    func struck(at point: CGPoint) -> Entity? { sight(at: point)?.entity }

    /// 屏幕上这一点朝哪个方向看过去（长度 1）。
    func way(through point: CGPoint) -> SIMD3<Float> { simd_normalize(ray(through: point)) }

    /// 正好指着的东西，和它离镜头多远（米）。
    func sight(at point: CGPoint) -> (far: Float, entity: Entity)? {
        let eye = camera.position(relativeTo: nil), way = self.way(through: point)
        var best: (far: Float, entity: Entity)?
        let dome = pack.sky?.id
        for (id, entity) in entities where id != dome {
            if let far = reach(id, from: eye, along: way), far < best?.far ?? .infinity { best = (far, entity) }
        }
        let special = root.scene?.raycast(origin: eye, direction: way, length: 200, query: .all, mask: .all, relativeTo: nil) ?? []
        for hit in special where hit.distance > 0.05 && hit.distance < best?.far ?? .infinity {
            if isDoor(hit.entity) || gem(for: hit.entity) != nil { best = (hit.distance, hit.entity) }
        }
        return best
    }

    /// 一样东西现在的外框（世界坐标）。大小只量一次，位置跟着它走。
    func box(of entity: Entity) -> (center: SIMD3<Float>, extents: SIMD3<Float>) {
        let at = entity.position(relativeTo: nil), key = ObjectIdentifier(entity)
        if let known = boxes[key] { return (at + known.offset, known.extents) }
        let bounds = entity.visualBounds(relativeTo: nil)
        boxes[key] = (bounds.center - at, bounds.extents)
        return (bounds.center, bounds.extents)
    }

    /// 屏幕上离手指最近的东西，按它在画面里的方框算；一样近时挑中心近的。
    private func nearest(to point: CGPoint, within reach: CGFloat, among list: [Entity], biggest: CGFloat = .infinity) -> Entity? {
        var best: (score: CGFloat, entity: Entity)?
        for entity in list {
            let b = box(of: entity), half = b.extents / 2
            var corners: [CGPoint] = []
            for i in 0..<8 {
                let side = SIMD3<Float>(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1)
                guard let p = screenPoint(b.center + half * side, in: viewSize) else { break }
                corners.append(p)
            }
            guard corners.count == 8 else { continue }
            var low = corners[0], high = corners[0]
            for p in corners {
                low = CGPoint(x: min(low.x, p.x), y: min(low.y, p.y))
                high = CGPoint(x: max(high.x, p.x), y: max(high.y, p.y))
            }
            let dx: CGFloat = max(low.x - point.x, 0, point.x - high.x)
            let dy: CGFloat = max(low.y - point.y, 0, point.y - high.y)
            let d: CGFloat = hypot(dx, dy)
            guard d <= reach, max(high.x - low.x, high.y - low.y) <= biggest else { continue }
            let offset: CGFloat = hypot((low.x + high.x) / 2 - point.x, (low.y + high.y) / 2 - point.y)
            let score = d + offset * 0.3
            if let old = best, old.score <= score { continue }
            best = (score, entity)
        }
        return best?.entity
    }

    /// 屏幕上离 point 最近的动物：手指离它的中心不超过 reach 点，或者就在它身上。被大东西挡住的不算。
    /// strict：只看离中心多远，不按个头放宽。
    /// seeThrough：挡在前面的是镂空的，不管。
    private func actor(near point: CGPoint, within reach: CGFloat, strict: Bool = false, seeThrough: Bool = false) -> Actor? {
        var best: (d: CGFloat, actor: Actor)?
        for actor in actors.values {
            let center = actor.center
            guard let p = screenPoint(center, in: viewSize) else { continue }
            let far = simd_distance(center, camera.position(relativeTo: nil))
            let radius = CGFloat(actor.size / 2 / (far * tan(halfView))) * viewSize.height / 2
            let d = hypot(p.x - point.x, p.y - point.y)
            guard d <= (strict ? reach : max(reach, radius * 0.8)), d < (best?.d ?? .infinity), seeThrough || !isHidden(actor) else { continue }
            best = (d, actor)
        }
        return best?.actor
    }

    /// 动物是不是躲在树、房子这样的大东西后面。
    private func isHidden(_ actor: Actor) -> Bool {
        let from = camera.position(relativeTo: nil), to = actor.center - from
        let length = simd_length(to)
        guard length > 0.1 else { return false }
        // 先看镜头地图，快；地图的格子比较粗，说挡住了再按真实外形算一次
        if Surroundings(field: field).sees(from: from, actor.center, slack: max(actor.size * 0.6, 0.5)) { return false }
        return entities.contains { id, entity in
            guard pack.element(id)?.kind == .scenery else { return false }
            let size = box(of: entity).extents
            // 地面、河、天空这些大片的东西不会挡住站在上面的动物
            guard size.y > 1.2, max(size.x, size.z) < 5, let far = reach(id, from: from, along: to) else { return false }
            return far < 1
        }
    }

    /// 门和宝石的实体（演示录像点它们用）。
    var doorEntity: Entity? { door }
    func gemEntity(_ id: String) -> Entity? { gemEntities.first { gems[ObjectIdentifier($0)]?.id == id } }

    /// 一个实体的中心在屏幕上的位置（size 是 3D 画面的大小）；在镜头后面返回 nil。
    func screenPoint(of entity: Entity, in size: CGSize) -> CGPoint? {
        screenPoint(entity.visualBounds(relativeTo: nil).center, in: size)
    }

    func screenPoint(_ p: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        let v = camera.transformMatrix(relativeTo: nil).inverse * SIMD4(p, 1)
        guard v.z < -0.01, size.height > 0 else { return nil }
        let t = tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        let x = v.x / (-v.z * t * Float(size.width / size.height)), y = v.y / (-v.z * t)
        return CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: CGFloat((1 - y) / 2) * size.height)
    }

    // MARK: 镜头

    func placeCamera() {
        camera.look(at: target, from: driver.pose.eye, relativeTo: nil)
    }

    private func fly(to wanted: CameraPose, duration: Float, slack: Float) {
        driver.fly(to: wanted, duration: UIAccessibility.isReduceMotionEnabled ? 0 : duration, slack: slack, around: surroundings)
        placeCamera()
    }

    private func updateCamera(dt: Float) {
        if let ends = scriptEnds, time > ends {
            scriptEnds = nil
            driver.release(still: true)
        }
        if driver.step(dt: min(dt, 0.1), still: ceremony != nil, around: surroundings) { placeCamera() }
        let away = driver.isAway
        if watch.away != away { watch.away = away }
    }

    /// 镜头周围的东西，动物按现在的位置算。
    private var surroundings: Surroundings {
        var bodies = actors.values.map { a -> Surroundings.Body in
            let p = a.entity.position, r = a.wide / 2
            return Surroundings.Body(x: p.x, z: p.z, low: p.y + min(r, a.height / 2), high: p.y + max(a.height - r, a.height / 2), radius: r)
        }
        if let kid { bodies.append(Surroundings.Body(x: kid.spot.x, z: kid.spot.y, low: kid.holder.position.y + 0.2, high: kid.holder.position.y + kid.height, radius: 0.25)) }
        if let p = door?.position { bodies.append(Surroundings.Body(x: p.x, z: p.z, low: p.y + 0.4, high: p.y + 1, radius: 0.5)) }
        return Surroundings(field: field, bodies: bodies)
    }

    /// 量出镜头能去的地方：岛上所有不动的东西。三角形在这里收集，计算放到后台，算好之前镜头不做碰撞。
    private func measureField() {
        var pieces: [CameraField.Piece] = []
        for element in pack.elements where element.kind == .scenery && element.motion != "drift" {
            guard let entity = entities[element.id] else { continue }
            // 天上的和远山不算；草地、沙地下面都算实心。和 playground/src/world.js 的 measure 一致
            if element.isInTheSky { continue }
            var piece = CameraField.Piece(corners: [], isGround: element.place == .ground)
            Self.visitModels(entity) { model in
                guard !Toon.isShadow(model), let mesh = model.components[ModelComponent.self]?.mesh else { return }
                let contents = mesh.contents, toWorld = model.transformMatrix(relativeTo: nil)
                for instance in contents.instances {
                    guard let shape = contents.models[instance.model] else { continue }
                    let matrix = toWorld * instance.transform
                    for part in shape.parts {
                        let points = part.positions.elements.map { p -> SIMD3<Float> in
                            let q = matrix * SIMD4<Float>(p.x, p.y, p.z, 1)
                            return SIMD3<Float>(q.x, q.y, q.z)
                        }
                        if let corners = part.triangleIndices?.elements {
                            piece.corners.append(contentsOf: corners.compactMap { Int($0) < points.count ? points[Int($0)] : nil })
                        } else {
                            piece.corners.append(contentsOf: points)
                        }
                    }
                }
            }
            pieces.append(piece)
        }
        let work = pieces
        Task { [weak self] in
            let field = await Task.detached(priority: .userInitiated) { CameraField(work) }.value
            self?.field = field
        }
    }

    // 手势：规矩在 Hand.swift，什么算拖、什么算捏在 Fingers，触摸在 WorldView.swift

    /// 手指开始拖或捏：正在飞就停下来，从现在的画面接着动。正在涂色时不动。
    func grab() {
        let isNew = !driver.hand.isHeld || scriptEnds != nil
        scriptEnds = nil
        guard driver.grab(around: surroundings) else { return }
        if ceremony != nil { steered = true }
        relay.steer()
        if isNew { onGrab?() }
    }

    /// 单指拖了 dx、dy 点，用了 dt 秒。
    func drag(dx: Float, dy: Float, dt: Float) { driver.drag(dx: dx, dy: dy, dt: dt) }

    /// 双指放大 factor 倍，手指中点从 from 挪到 to。
    func pinch(by factor: Float, from: CGPoint, to: CGPoint) {
        guard driver.hand.isHeld else { return }
        let finger = SIMD2<Float>(Float(from.x), Float(from.y))
        // 对着城堡放大就是看城堡，不穿过它去看后面的地面
        let level = pinchHeight ?? actor(near: from, within: 60)?.center.y ?? driver.rules.touched(under: finger, from: driver.pose, on: field) ?? 0.05
        pinchHeight = level
        driver.pinch(by: factor, from: finger, to: SIMD2<Float>(Float(to.x), Float(to.y)), level: level)
    }

    /// 松手。still：停了一会儿才松，不再滑。
    func release(still: Bool = false) {
        pinchHeight = nil
        driver.release(still: still)
    }

    /// 回到完整的世界，正面朝前。
    func wholeWorld() {
        relay.steer()
        fly(to: driver.rules.home, duration: 0.8, slack: 100)
    }

    /// 一样东西不晃、不弹时在世界里的位置。
    func still(_ entity: Entity) -> simd_float4x4 {
        let rest = motions.first { $0.0 === entity }?.2 ?? entity.transform
        return (entity.parent?.transformMatrix(relativeTo: nil) ?? matrix_identity_float4x4) * rest.matrix
    }

    /// 飞到一个写好的镜头（走进草里看）。
    func wander(to pose: CameraPose) {
        relay.steer()
        fly(to: pose, duration: 1.4, slack: 100)
    }

    /// 演示脚本拖镜头前先拿住；停下来一小会儿没有下一步就算松手（见 updateCamera）。
    private func holdForScript() {
        if scriptEnds == nil || !driver.hand.isHeld { driver.grab(around: surroundings) }
        scriptEnds = time + 0.16
    }

    /// 演示脚本用：单指拖动一步。
    func pan(dx: Float, dy: Float) {
        holdForScript()
        driver.drag(dx: dx, dy: dy, dt: 1.0 / 30)
    }

    /// 演示脚本用：双指缩放一步。不给手指的位置就对着画面中间缩放。
    func zoom(by factor: Float, at finger: CGPoint? = nil) {
        holdForScript()
        let at = finger.map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        driver.pinch(by: factor, from: at, to: at, level: 0.05)
    }

    /// 演示脚本用：转一步。
    func turn(by radians: Float) {
        holdForScript()
        driver.turn(by: -radians)
    }

    private var halfView: Float { camera.camera.fieldOfViewInDegrees * .pi / 360 }

    /// 屏幕上的一点往世界里看的方向。
    private func ray(through point: CGPoint) -> SIMD3<Float> {
        driver.rules.ray(through: SIMD2<Float>(Float(point.x), Float(point.y)), from: driver.pose)
    }

    /// 唤醒仪式的镜头：从角色正面偏一点（四分之三侧面）、稍高一点看它，背后看得到天空。
    func ceremonyView(_ id: String, duration: Float = 0.9) {
        guard let actor = actors[id] else { return }
        let bounds = actor.entity.visualBounds(relativeTo: nil)
        let size = max(bounds.extents.y, max(bounds.extents.x, bounds.extents.z), 0.25)
        let face = actor.entity.orientation.act([1, 0, 0])
        let front = simd_normalize(SIMD3<Float>(face.x, 0, face.z) + SIMD3(0, 0, 0.0001))
        let side = simd_quatf(angle: 0.55, axis: [0, 1, 0]).act(front)
        let usual = atan2(side.x, side.z), far = max(size * 2.6, 1.2)
        // 平着看都有别的动物挡在前面，就抬高一点从上面看
        var pitch: Float = -0.2, yaw = usual
        for lower: Float in [-0.2, -0.5, -0.8] {
            guard let free = freeYaw([bounds.center], target: bounds.center, pitch: lower, distance: far, from: usual) else { continue }
            pitch = lower
            yaw = free
            break
        }
        fly(to: CameraPose(target: bounds.center + SIMD3<Float>(0, size * 0.15, 0),
                           distance: size * 2.6,
                           pitch: pitch, yaw: yaw), duration: duration, slack: size * 0.6)
        // 换了角度就让它也转过来：活过来的那一刻，脸朝着孩子
        if yaw != usual { actor.turnNow(to: driver.destination.eye) }
    }

    /// 仪式完了：镜头平滑地退回世界的视角。退到这么远时世界总在画面正中，整座岛连同那个角色（id）都看得见。
    func overview(around id: String?, duration: Float = 1.0) {
        // 看整座岛时中间有树挡着是正常的，只要镜头自己不在东西里
        fly(to: driver.rules.home, duration: duration, slack: 100)
    }

    // MARK: 许愿（WishScene.swift）

    var isHeld: Bool { driver.hand.isHeld }
    var eye: SIMD3<Float> { driver.pose.eye }
    /// 画面的右边朝哪。
    var right: SIMD3<Float> { [cos(driver.destination.yaw), 0, -sin(driver.destination.yaw)] }

    /// 去看许愿的那只，挑没有东西挡着它的角度：头和身体两边都要看得见。
    /// spot：它正往那里去，镜头先对准那里等它。
    func lookAtWisher(_ id: String, at spot: SIMD3<Float>? = nil) {
        guard let actor = actors[id], !isHeld else { return }
        let c = actor.center + (spot.map { $0 - actor.entity.position } ?? SIMD3<Float>(0, actor.rising, 0)), side = right * actor.wide * 0.4
        // 小鱼在河里，岸边的草会挡住它：离近些，从高一点的地方看
        let isLow = actor.rise > 0
        let d = isLow ? max(CameraRules.distances.lowerBound, 0.8 + actor.size * 2) : 1.1 + actor.size * 2.4
        let pitches: [Float] = isLow ? [-0.75, -0.95, -0.55] : [-0.32, -0.5, -0.7]
        let seen = [c, c + SIMD3<Float>(0, actor.height * 0.35, 0), c + side, c - side]
        let target = c + SIMD3<Float>(0, isLow ? 0 : actor.height * 0.3, 0)
        // 最好画面里只有它是主角：大个子伙伴不进画面，花草也不挡着；做不到再放宽
        let small = smallBoxes
        func isAlone(_ pose: CameraPose) -> Bool { (spot != nil || isStar(actor, in: pose)) && !Self.isHidden(seen, from: pose.eye, by: small) }
        let free = clearView(seen, target: target, distance: d, pitches: pitches, where: { isAlone($0) && isOpen($0) })
            ?? clearView(seen, target: target, distance: d * 0.8, pitches: pitches, where: { isAlone($0) && isOpen($0) })
            ?? clearView(seen, target: target, distance: d, pitches: pitches, where: isAlone)
            ?? clearView(seen, target: target, distance: d * 0.8, pitches: pitches, where: isAlone)
            ?? clearView(seen, target: target, distance: d, pitches: pitches, where: { !Self.isHidden(seen, from: $0.eye, by: small) })
            ?? clearView(seen, target: target, distance: d, pitches: pitches)
        fly(to: free ?? CameraPose(target: target, distance: d, pitch: pitches[0], yaw: yaw), duration: 1.1, slack: actor.size * 0.6)
    }

    /// 镜头跟前有没有树叶、墙占着画面：看得见小动物，可半个屏幕是一大片叶子也不好看。
    /// 往画面九处各看一段，离镜头不到四成五的地方都要空着。
    private func isOpen(_ pose: CameraPose) -> Bool {
        let around = Surroundings(field: field), w = driver.rules.width, h = driver.rules.height
        return [0.1, 0.5, 0.9].allSatisfy { (x: Float) in
            [0.15, 0.5, 0.85].allSatisfy { (y: Float) in
                around.isOpen(from: pose.eye, along: driver.rules.ray(through: SIMD2<Float>(x * w, y * h), from: pose), for: pose.distance * 0.45)
            }
        }
    }

    /// 镜头停着的时候，有没有别的动物走到了它前面。
    func isCovered(_ id: String) -> Bool {
        guard let actor = actors[id], !driver.isFlying else { return false }
        let from = eye, to = actor.center
        return actors.values.contains { $0 !== actor && Self.covers($0.center, size: $0.size, from: from, to: to) }
    }

    /// 从 eye 看 spot，中间有没有被 center 那一只（个子 size）挡住。
    static func covers(_ center: SIMD3<Float>, size: Float, from eye: SIMD3<Float>, to spot: SIMD3<Float>) -> Bool {
        let way = spot - eye, k = simd_dot(center - eye, way) / max(simd_length_squared(way), 0.0001)
        return k > 0.03 && k < 0.95 && simd_distance(eye + way * k, center) < size * 0.4
    }

    /// 它要跑一段、飞一圈：把会到的几处都收进画面，离得尽量近，方向尽量不变。原地做的（places 是空的）就看着它自己。
    /// clearing：正演着，别的动物会让开；它站在第一处时，不挡着后面几处。
    func watch(_ id: String, over places: [SIMD3<Float>], clearing: Bool = false) {
        guard let actor = actors[id], !isHeld else { return }
        guard let first = places.first else { return lookAtWisher(id) }
        let up = actor.center - actor.entity.position, seen = places.map { $0 + up }
        var low = seen[0], high = seen[0]
        for p in seen {
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        let wide = places.map { simd_distance($0, first) }.max() ?? 0
        let target = (low + high) / 2, d = 1.1 + actor.size * 2.4 + wide * 0.9, small = smallBoxes, pitches: [Float] = [-0.32, -0.5, -0.7]
        func isBeside(_ pose: CameraPose) -> Bool {
            !clearing || places.dropFirst().filter { simd_distance($0, first) < 1.5 }.allSatisfy { !Self.covers(seen[0], size: actor.size, from: pose.eye, to: $0) }
        }
        func isClean(_ pose: CameraPose) -> Bool { isBeside(pose) && !Self.isHidden(seen, from: pose.eye, by: small) }
        let free = clearView(seen, target: target, distance: d, pitches: pitches, clearing: clearing, where: { isClean($0) && isOpen($0) })
            ?? clearView(seen, target: target, distance: d, pitches: pitches, clearing: clearing, where: isClean)
            ?? clearView(seen, target: target, distance: d, pitches: pitches, clearing: clearing, where: isBeside)
            ?? clearView(seen, target: target, distance: d, pitches: pitches, clearing: clearing)
        fly(to: free ?? CameraPose(target: target, distance: d, pitch: -0.5, yaw: yaw), duration: 0.8, slack: 0.8)
    }

    /// 看着地上的几处，都收进画面。正演着，别的动物会让开。
    /// row：排成一排的两头，从侧面看才一个个数得清，不转到排头去。
    func look(over places: [SIMD3<Float>], row: (from: SIMD3<Float>, to: SIMD3<Float>)? = nil) {
        guard !isHeld, let first = places.first else { return }
        var low = first, high = first
        for p in places {
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        let target = (low + high) / 2 + SIMD3<Float>(0, 0.25, 0), d = 1.4 + simd_distance(low, high) * 1.15, pitches: [Float] = [-0.45, -0.6, -0.8]
        func isAcross(_ pose: CameraPose) -> Bool {
            row.map { Self.gapAcross($0.from, $0.to, yaw: pose.yaw) > simd_distance($0.from, $0.to) * Self.acrossShare } ?? true
        }
        var pose = clearView(places, target: target, distance: d, pitches: pitches, clearing: true, where: isAcross)
        // 侧面都有东西挡着：宁可挡一点，也不从排头看
        if pose == nil, let row {
            let level = atan2(-(row.to.z - row.from.z), row.to.x - row.from.x), turns = [level, level + .pi]
            let near = turns.min { abs(Geo.difference(yaw, $0)) < abs(Geo.difference(yaw, $1)) } ?? yaw
            pose = CameraPose(target: target, distance: d, pitch: -0.6, yaw: near)
        }
        let wanted = pose ?? CameraPose(target: target, distance: d, pitch: -0.5, yaw: yaw)
        fly(to: wanted, duration: 0.9, slack: 0.8)
    }

    /// 从侧面看一排：两头在画面里拉开的，至少是真实长度的几成。
    static let acrossShare: Float = 0.8

    /// 一只小动物或一个元素，按 Framing 查看不看得清。spot：它正往那里走，按走到以后算。
    func thing(_ id: String, at spot: SIMD2<Float>? = nil, least: Float, isLoose: Bool = false) -> Framing.Thing? {
        if let actor = actors[id] {
            let now = actor.entity.position, at = spot.map { SIMD3<Float>($0.x, actor.home.y, $0.y) } ?? now
            return Framing.Thing(id: id, center: at + (actor.center - now), wide: actor.wide, tall: actor.height, least: least, isLoose: isLoose)
        }
        guard entities[id] != nil else { return nil }
        let b = box(id)
        return Framing.Thing(id: id, center: b.center, wide: max(b.extents.x, b.extents.z), tall: b.extents.y, least: least, slack: b.extents.max() / 2 + 0.1, isLoose: isLoose)
    }

    /// 现在谁会挡着镜头。going：正往哪走。地上闲着的会自己让开（Aisle.swift），不算。
    /// isFront：只从正面拍，就是刚进来时看这个世界的那一边。
    func framing(going: [String: SIMD2<Float>] = [:], besides: [Framing.Thing] = [], isFront: Bool = false) -> Framing {
        var bodies: [Framing.Thing] = besides
        for (id, actor) in actors where actor.medium != .land || actor.script != nil || going[id] != nil {
            if let one = thing(id, at: going[id], least: 0) { bodies.append(one) }
        }
        if let me = kid?.presence {
            bodies.append(Framing.Thing(id: me.id, center: SIMD3<Float>(me.at.x, (me.low + me.high) / 2, me.at.y), wide: me.reach * 2, tall: me.high - me.low, least: 0))
        }
        return Framing(rules: driver.rules, around: surroundings, bodies: bodies, front: isFront ? driver.rules.home.yaw : nil)
    }

    /// 这几样都看得清：现在就好的不动，不好就飞到看得清的地方。返回镜头最后停在哪。
    @discardableResult
    func frame(_ things: [Framing.Thing], with hero: Framing.Thing? = nil, in framing: Framing) -> CameraPose {
        let now = destination
        guard !isHeld, !things.isEmpty else { return now }
        let pose = framing.pose(for: things, with: hero, from: now)
        guard pose != now else { return now }
        fly(to: pose, duration: 1, slack: 100)
        return destination
    }

    /// 看完了，镜头回到原来的地方。
    func goBack(to pose: CameraPose) { fly(to: pose, duration: 1.2, slack: 100) }

    /// 东西掉在 spots 里的哪一处：挑一处能找到角度，把小动物（现在和吃的时候）、落点和上面的乌云都看清楚的，镜头飞过去。
    /// 都不行就用第一处。返回落点和镜头最后的水平角。
    func watchDelivery(to actor: Actor, spots: [SIMD3<Float>]) -> (spot: SIMD3<Float>, yaw: Float) {
        let first = spots.first ?? actor.entity.position
        guard !isHeld else { return (first, yaw) }
        let a = actor.center
        let near = WishScene.scale(for: actor), far = Self.deliveryDistance * near
        func target(_ spot: SIMD3<Float>) -> SIMD3<Float> { SIMD3((a.x + spot.x) / 2, spot.y + 0.35 + 0.6 * near, (a.z + spot.z) / 2) }
        /// 镜头真的停得在那里，不会被墙和树挤近（挤近了乌云的脸就出画面了）；beside：东西落在它旁边，不挡在它前面。
        func fits(_ pose: CameraPose, _ spot: SIMD3<Float>, beside: Bool) -> Bool {
            guard canStand(pose, slack: 0.8) else { return false }
            return !beside || Self.gapAcross(spot, a, yaw: pose.yaw) > actor.wide / 2 + 0.3
        }
        // 先平着看，都有东西挡着再抬高一点；再高乌云就挡住下面的了。最好看得到它的脸，别的动物不和它叠在一起，花坛也不挡着；实在没有能放在旁边的，前后错开也行
        let small = smallBoxes
        for (beside, clear, apart) in [(true, true, true), (true, true, false), (true, false, false), (false, false, false)] {
            for pitch: Float in [-0.2, -0.35] {
                for spot in spots {
                    let seen = [a, actor.centerEating(at: spot), spot + SIMD3<Float>(0, 0.3, 0), spot + SIMD3<Float>(0, WishScene.high * near, 0)]
                    guard let free = freeYaw(seen, target: target(spot), pitch: pitch, distance: far, from: yaw, where: { fits($0, spot, beside: beside) && (!apart || isApart(actor, in: $0) && Self.showsFace(from: a, to: spot, in: $0)) && (!clear || !Self.isHidden(Array(seen.prefix(3)), from: $0.eye, by: small)) }) else { continue }
                    fly(to: CameraPose(target: target(spot), distance: far, pitch: pitch, yaw: free), duration: 1.1, slack: 0.8)
                    return (spot, driver.destination.yaw)
                }
            }
        }
        fly(to: CameraPose(target: target(first), distance: far, pitch: -0.2, yaw: yaw), duration: 1.1, slack: 0.8)
        return (first, driver.destination.yaw)
    }

    /// 镜头真的停得在 pose，飞过去时不会被换成别的角度和远近。
    private func canStand(_ pose: CameraPose, slack: Float) -> Bool {
        let real = driver.rules.tamed(pose, on: field), around = surroundings
        return simd_distance(real.eye, pose.eye) < 0.1 && around.room(real.eye) >= 0 && around.sees(from: real.eye, real.target, slack: slack)
    }

    /// 它跑过去吃：镜头跟着凑近，小猫小狗吃东西才看得清。大个子本来就看得清，不动远近。要在它跑之前叫。
    func watchEating(_ actor: Actor, at spot: SIMD3<Float>) {
        guard !isHeld else { return }
        let seat = actor.centerEating(at: spot), d = min(Self.deliveryDistance, 1.6 + actor.size * 2.2)
        let target = SIMD3<Float>((seat.x + spot.x) / 2, spot.y + max(actor.height * 0.5, 0.35), (seat.z + spot.z) / 2)
        let seen = [seat, seat + SIMD3<Float>(0, actor.height * 0.35, 0), spot + SIMD3<Float>(0, 0.25, 0)], small = smallBoxes
        let slack = max(actor.size * 0.6, 0.5)
        func isBeside(_ pose: CameraPose) -> Bool { canStand(pose, slack: slack) && Self.gapAcross(spot, seat, yaw: pose.yaw) > simd_distance(SIMD2(spot.x, spot.z), SIMD2(seat.x, seat.z)) * 0.6 }
        func isFacing(_ pose: CameraPose) -> Bool {
            isBeside(pose) && Self.showsFace(from: seat, to: spot, in: pose)
        }
        let free = clearView(seen, target: target, distance: d, pitches: [-0.24, -0.4], where: { isFacing($0) && self.isStar(actor, in: $0) && !Self.isHidden(seen, from: $0.eye, by: small) })
            ?? clearView(seen, target: target, distance: d, pitches: [-0.24, -0.4], where: { isFacing($0) && !Self.isHidden(seen, from: $0.eye, by: small) })
            ?? clearView(seen, target: target, distance: d, pitches: [-0.24, -0.4, -0.6], where: { isBeside($0) && !Self.isHidden(seen, from: $0.eye, by: small) })
            ?? clearView(seen, target: target, distance: d, pitches: [-0.24, -0.4, -0.6], where: isBeside)
        guard let free else { return }      // 哪儿都不合适就不动，原来的角度是看得见的
        fly(to: free, duration: 1.4, slack: slack)
    }

    /// 从 pose 看，它是不是主角：画面里没有比它显得大很多的动物。
    func isStar(_ actor: Actor, in pose: CameraPose) -> Bool {
        let eye = pose.eye, ahead = simd_normalize(pose.target - eye), side = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw))
        let own = actor.size / max(simd_dot(actor.center - eye, ahead), 0.1), edge = tan(halfView) * Float(viewSize.width / max(viewSize.height, 1))
        return actors.values.allSatisfy { other in
            guard other !== actor else { return true }
            let to = other.center - eye, far = simd_dot(to, ahead)
            guard far > 0.1, other.size / far > own * 1.5 else { return true }
            return (abs(simd_dot(to, side)) - other.size * 0.3) / far > edge
        }
    }

    /// 它从 a 看向 b 时，镜头看得到它的脸：侧对着或者正对着，不是背对着。
    static func showsFace(from a: SIMD3<Float>, to b: SIMD3<Float>, in pose: CameraPose) -> Bool {
        let way = simd_normalize(SIMD2(b.x - a.x + 1e-4, b.z - a.z)), ahead = pose.target - pose.eye
        return simd_dot(way, simd_normalize(SIMD2(ahead.x, ahead.z))) < 0.15
    }

    /// 从 pose 看，别的动物是不是都没和它叠在一起。
    func isApart(_ actor: Actor, in pose: CameraPose) -> Bool {
        let eye = pose.eye, ahead = simd_normalize(pose.target - eye), side = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw))
        func across(_ one: Actor) -> (at: Float, half: Float)? {
            let to = one.center - eye, far = simd_dot(to, ahead)
            return far > 0.1 ? (simd_dot(to, side) / far, one.wide * 0.5 / far) : nil
        }
        guard let own = across(actor) else { return true }
        return actors.values.allSatisfy { other in
            guard other !== actor, other.medium == .land, let its = across(other) else { return true }
            return abs(its.at - own.at) > its.half + own.half + 0.02
        }
    }

    /// 花草、石头这些小布景的外框。它们矮，镜头地图里又放过了离得近的，凑近看小动物时要另外查。
    /// 小人站在前面也算挡着。
    private var smallBoxes: [BoundingBox] {
        var all: [BoundingBox] = pack.elements.filter(isSmall).map { e in
            let b = box(e.id)
            return BoundingBox(min: b.center - b.extents / 2, max: b.center + b.extents / 2)
        }
        if let me = kid?.presence {
            let low = SIMD3<Float>(me.at.x - me.reach, me.low, me.at.y - me.reach), high = SIMD3<Float>(me.at.x + me.reach, me.high, me.at.y + me.reach)
            all.append(BoundingBox(min: low, max: high))
        }
        return all
    }

    /// 从 eye 看 spots，有没有哪一处被这些外框挡住。
    private static func isHidden(_ spots: [SIMD3<Float>], from eye: SIMD3<Float>, by boxes: [BoundingBox]) -> Bool {
        spots.contains { spot in boxes.contains { crosses(eye, spot, $0) } }
    }

    /// 从 a 到 b 的线段穿不穿过外框。
    static func crosses(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ box: BoundingBox) -> Bool {
        var near: Float = 0, far: Float = 1
        for k in 0..<3 {
            let way = b[k] - a[k]
            if abs(way) < 1e-6 {
                if a[k] < box.min[k] || a[k] > box.max[k] { return false }
                continue
            }
            let p = (box.min[k] - a[k]) / way, q = (box.max[k] - a[k]) / way
            near = max(near, min(p, q))
            far = min(far, max(p, q))
        }
        return near <= far
    }

    /// 看乌云送东西时离多远：近了乌云的脸会出画面。
    /// 大个子的；小个子按 WishScene.scale 近一点。
    static let deliveryDistance: Float = 5.4
    /// 会来许愿的里面个子最大的，录像用。
    var biggestWalker: String? { wishes.walkers.max { (actors[$0]?.size ?? 0) < (actors[$1]?.size ?? 0) } }
    /// 镜头要去的地方，测试用。
    var destination: CameraPose { driver.destination }
    /// 量好了镜头能去哪。
    var isMeasured: Bool { field != nil }

    /// 从 yaw 这个方向看，两处左右错开多少米。
    static func gapAcross(_ p: SIMD3<Float>, _ q: SIMD3<Float>, yaw: Float) -> Float {
        abs((p.x - q.x) * cos(yaw) - (p.z - q.z) * sin(yaw))
    }

    /// 从现在的方向往两边找，挑一个看得清 spots 每一处的角度。平着都不行就换下一个高度。
    private func clearView(_ spots: [SIMD3<Float>], target: SIMD3<Float>, distance: Float, pitches: [Float], clearing: Bool = false,
                           where fits: (CameraPose) -> Bool = { _ in true }) -> CameraPose? {
        for pitch in pitches {
            if let free = freeYaw(spots, target: target, pitch: pitch, distance: distance, from: yaw, clearing: clearing, where: fits) {
                return CameraPose(target: target, distance: distance, pitch: pitch, yaw: free)
            }
        }
        return nil
    }

    /// 直接设镜头（演示录像绕岛转时用）。
    func setCamera(yaw: Float, pitch: Float, distance: Float, target: SIMD3<Float>? = nil) {
        let wanted = CameraPose(target: target ?? self.target, distance: distance, pitch: pitch, yaw: yaw)
        driver.set(wanted)
        // target 不能跟着让位一起改，不然一圈转下来会越偏越远
        camera.look(at: wanted.target, from: surroundings.escape(wanted).eye, relativeTo: nil)
    }

    /// 镜头飞到一个元素前面。close：进画板，记住现在的镜头，再对准涂色视角。
    func focus(on element: WorldPack.Element, close: Bool) {
        boardID = close ? element.id : nil
        var look = element.paintCamera.lookAt.vec3
        var from = element.paintCamera.position.vec3
        // 角色的涂色相机按「站在家里、朝向 0」给出；它可能走开了、转了身，相机跟着它现在的位置和朝向转
        if let actor = actors[element.id], let home = element.home?.vec3 {
            let q = actor.upright, at = actor.entity.position
            look = at + q.act(look - home)
            from = at + q.act(from - home)
        }
        // 会动的角色点到后自己转过来看孩子，镜头就不绕着它转了
        let keep: Float? = close || actors[element.id] == nil ? nil : yaw
        let size = actors[element.id].map { $0.size * 0.6 } ?? entities[element.id].map { simd_length($0.visualBounds(relativeTo: nil).extents) * 0.5 } ?? 0.6
        var view = driver.rules.facing(look: look, from: from, span: element.paintCamera.orthoHeight, close: close, keepYaw: keep, on: field)
        guard close else {
            view.yaw = clearYaw([look], target: view.target, pitch: view.pitch, distance: view.distance, from: view.yaw)
            fly(to: view, duration: 0.55, slack: size)
            return
        }
        driver.startPainting(view, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.55, slack: size, around: surroundings)
        placeCamera()
    }

    /// 不画了：镜头平滑回到进画板前的样子。
    func leaveBoard() {
        boardID = nil
        driver.stopPainting(duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.6, around: surroundings)
        placeCamera()
    }

    // MARK: 门

    /// 小手指着门时用的名字，不和任何元素重名。
    static let doorID = "door:guardian"
    var hasDoor: Bool { door != nil }

    /// 守护者之门，什么时候出现见 Ladder.isDoorDue。growing：当着孩子的面长出来。
    func showDoor(_ visible: Bool, growing: Bool = false) {
        guard visible != (door != nil), let spot = pack.door, spot.count == 3 else { return }
        if !visible {
            gate.attach(nil, growing: false)
            if let door { shrinkAway(door) }
            door = nil
            return
        }
        let arch = Entity()
        if let doorModel {
            let model = doorModel.clone(recursive: true)
            // 新画面里门框、星星、藤蔓和别的东西一个画法；门里的光保留原来的
            if lush != nil { Lush.dressDoor(model) }
            arch.addChild(model)
        } else {
            let glow = UnlitMaterial(color: UIColor(hex: "#fff3a3"))
            let frame = ModelEntity(mesh: .generateBox(width: 0.9, height: 1.4, depth: 0.12, cornerRadius: 0.4), materials: [glow])
            frame.position.y = 0.7
            arch.addChild(frame)
        }
        arch.position = spot.vec3
        arch.generateCollisionShapes(recursive: true)
        arch.components.set(InputTargetComponent())
        root.addChild(arch)
        lush?.adopt(arch)
        door = arch
        _ = box(of: arch)      // 趁还是原来的大小先量好
        gate.attach(arch, growing: growing)
    }

    var doorPosition: SIMD3<Float>? { door?.position }

    /// 镜头飞到门的正前方，挑没有东西挡着的角度。
    func watchDoor(distance: Float = 6.8, duration: Float = 1.3) {
        guard let door, !isHeld else { return }
        let target = door.position + SIMD3<Float>(0, 1.25, 0), pitch: Float = -0.2
        let seen = [target, target + SIMD3<Float>(0.6, 0, 0.3), target - SIMD3<Float>(0.6, 0, -0.3)]
        fly(to: CameraPose(target: target, distance: distance, pitch: pitch,
                           yaw: clearYaw(seen, target: target, pitch: pitch, distance: distance, from: 0)), duration: duration, slack: 1.6)
    }

    /// 朝门里冲过去，最后一段由铺满画面的光接上。
    func enterDoor(duration: Float) {
        guard let door else { return }
        fly(to: CameraPose(target: door.position + SIMD3<Float>(0, 1.1, 0), distance: 1.7, pitch: -0.15, yaw: yaw), duration: duration, slack: 1.6)
    }

    /// 第一次来到一个世界：从高处远远地绕下来，看清整座岛再停到平常的视角。
    func arrive() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let home = driver.rules.home
        driver.set(CameraPose(target: home.target, distance: min(home.distance * 1.5, CameraRules.distances.upperBound),
                              pitch: home.pitch - 0.35, yaw: home.yaw + 0.8))
        fly(to: home, duration: 3.2, slack: 100)
    }

    // MARK: 每帧

    /// 画画时世界歇着，镜头转去拍摄影棚里的预览；退出时马上转回来，从原来的样子接着动。
    func rest(_ on: Bool) {
        guard on != isResting else { return }
        isResting = on
        lush?.unsettle()
        camera.camera.fieldOfViewInDegrees = on ? 8 : 40
        if on {
            if preview.holder.parent == nil { root.addChild(preview.holder) }
            aimAtPreview()
        } else {
            preview.clear()
            placeCamera()
        }
    }

    /// 镜头正对前方，把预览摆到画面上那个圆的位置，大小也刚好。
    private func aimAtPreview() {
        camera.look(at: Self.studio + [0, 0, -1], from: Self.studio, relativeTo: nil)
        guard let slot = previewSlot, viewSize.height > 0 else {
            preview.holder.isEnabled = false
            return
        }
        preview.holder.isEnabled = true
        let away: Float = 20, metres = 2 * away * tan(4 * .pi / 180) / Float(viewSize.height)
        let x = Float(slot.midX - viewSize.width / 2) * metres, y = Float(viewSize.height / 2 - slot.midY) * metres
        preview.holder.position = Self.studio + [x, y, -away]
        preview.holder.scale = SIMD3(repeating: Float(slot.height) * metres * 0.96)
    }

    func update(dt: Float) {
        guard !isResting else {
            preview.spin(dt)
            return
        }
        time += dt
        // 着色器和贴图是陆续准备好的：连着十几帧都不卡了，画面才算完整，不露出半成品；最多等 6 秒
        smoothFrames = dt < 0.1 ? smoothFrames + 1 : 0
        if smoothFrames >= 15 || time > 6 { hasRendered = true }
        updateCamera(dt: dt)
        stepLeap(dt)
        updateHints()
        for (entity, motion, rest, axis) in motions {
            var t = rest
            t.scale *= hintScale(entity) * popScale(entity)
            switch motion {
            case "sway":
                t.rotation = rest.rotation * simd_quatf(angle: sin(time * 1.6) * 0.035 + shake(entity), axis: [0, 0, 1])
            case "drift":
                t.translation = rest.translation + SIMD3(sin(time * 0.25) * 0.6, 0, 0)
            case "bloom":
                t.scale = rest.scale * (1 + sin(time * 1.3 + rest.translation.z) * 0.035)
            case "glow":
                t.scale = rest.scale * (1 + sin(time * 2.2) * 0.03)
            case "twinkle":
                t.scale = rest.scale * (1 + max(0, sin(time * 3 + rest.translation.x)) * 0.08)
            case "flow":
                t.translation = rest.translation + SIMD3(0, Waves.river(time), 0)
            case "spin", "whirl":
                t.rotation = simd_quatf(angle: turn(entity, dt: dt), axis: axis) * rest.rotation
            default:
                break
            }
            if let cruise, cruise.entity === entity { t.translation += entity.parent?.convert(direction: cruise.offset, from: nil) ?? cruise.offset }
            entity.transform = t
        }
        stepPops()
        stepGems(dt)
        stepDimming(dt)
        stepPaint(dt)
        for (id, hint) in hints {
            guard let entity = entities[id], !motions.contains(where: { $0.0 === entity }) else { continue }
            var t = hint.rest
            t.scale *= hintScale(entity)
            entity.transform = t
        }
        if isMakingRoom {
            for actor in actors.values { actor.giveWay() }
        }
        aisle.update(dt: dt)
        let beds = (garden?.presences ?? []) + [mirror?.presence, parade?.presence].compactMap { $0 } + (draws?.presences ?? [])
        for actor in actors.values where !Demo.isShot {      // 云端截图时站在家里不动，每次拍的才好比
            let mates = actors.values.filter { $0 !== actor }
            let bodies: [Presence] = mates.map(\.presence) + mates.compactMap(\.landing)
            let others = bodies + extras + beds + (kid.map { [$0.presence] } ?? [])
            actor.eye = driver.pose.eye
            actor.update(dt: dt, among: others)
        }
        if let talker, let actor = actors[talker] {
            actor.keepTalking()
            actor.speak(talk.mouth(), dt: dt)
        }
        talk.update(dt: dt)
        relay.update(dt: dt)
        gate.update(dt: dt)
        wishes.update(dt: dt)
        stories.update(dt: dt)
        onFrame?(dt)
        kid?.update(dt: dt, in: self)
        clothes.values.forEach { $0.update() }
        garden?.update(dt: dt)
        spring?.update(dt: dt)
        mirror?.update(dt: dt)
        parade?.update(dt: dt)
        doing?.update(dt: dt)
        welcome?.update(dt: dt)
        patrol?.update(dt: dt)
        feast?.update(dt: dt)
        tidy?.update(dt: dt)
        toys?.update(dt: dt)
        tale?.update(dt: dt)
        movie?.update(dt: dt)
        draws?.update(dt: dt)
        lush?.update(dt: dt)
        mood.step(time: time, dt: dt, invited: invited, spot: glowSpot, eye: driver.pose.eye, halfView: halfView, viewHeight: Float(viewSize.height))
        if let glow = door?.findEntity(named: "glow") {
            glow.scale = SIMD3(repeating: (1 + sin(time * 2.4) * 0.04) * gate.swell)
        }
        facing.update(eye: camera.position(relativeTo: nil))
    }

    /// 风车、摩天轮（spin）正对着她转，旋转木马（whirl）绕着柱子转，都是涂活以后才慢慢转。进画板时转回原来的样子，画才对得上。
    private func turn(_ entity: Entity, dt: Float) -> Float {
        let key = ObjectIdentifier(entity)
        var angle = spins[key] ?? 0
        let isAwake = awakeIDs.contains { entities[$0] === entity }
        let isOnBoard = boardID.map { entities[$0] === entity } ?? false
        if isAwake, !isOnBoard, !UIAccessibility.isReduceMotionEnabled {
            angle += dt * 0.45
        } else {
            let home = (angle / (2 * .pi)).rounded() * 2 * .pi
            angle += (home - angle) * min(1, dt * 9)
        }
        spins[key] = angle
        return angle
    }

    private func glowSpot(_ id: String) -> Mood.Spot? {
        if let actor = actors[id] { return Mood.Spot(center: actor.center, size: actor.size, foot: actor.entity.position, isAir: actor.medium == .air) }
        guard entities[id] != nil else { return nil }
        let b = box(id)
        return Mood.Spot(center: b.center, size: simd_length(b.extents), foot: SIMD3(b.center.x, b.center.y - b.extents.y / 2, b.center.z), isAir: false)
    }

    // MARK: 点到了

    /// 点到的东西轻轻弹一下，马上看得出点中了谁。减弱动态效果时不弹，只有光圈。
    func pop(_ id: String) {
        guard let entity = entities[id], pack.element(id)?.isBackdrop != true, ceremony?.id != id, pops[id] == nil,
              !UIAccessibility.isReduceMotionEnabled else { return }
        endHint(id)
        actors[id]?.standStill()
        pops[id] = (time, entity.scale)
        shakes[ObjectIdentifier(entity)] = time
    }

    /// 树、草、旗子点到以后多摇几下，0.9 秒停下来。只有本来就会摇的（sway）用。
    private func shake(_ entity: Entity) -> Float {
        guard let start = shakes[ObjectIdentifier(entity)] else { return 0 }
        let t = time - start
        guard t < 0.9 else {
            shakes[ObjectIdentifier(entity)] = nil
            return 0
        }
        return tapShake(t)
    }

    private func popScale(_ entity: Entity) -> Float {
        guard !pops.isEmpty, let pop = pops.first(where: { entities[$0.key] === entity })?.value else { return 1 }
        return tapBounce(time - pop.start)
    }

    private func stepPops() {
        for (id, pop) in pops {
            let over = time - pop.start > 0.6
            if over { pops[id] = nil }
            // 自己会动的元素每帧都重算姿态，上面已经乘过了；仪式中的角色大小由仪式管
            guard let entity = entities[id], ceremony?.id != id, !motions.contains(where: { $0.0 === entity }) else { continue }
            entity.scale = over ? pop.rest : pop.rest * tapBounce(time - pop.start)
        }
    }

    /// 金色光圈画在哪：东西的中心和半径（屏幕上的点），至少 34 点大。在镜头后面时是 nil。
    func circle(around id: String) -> (center: CGPoint, radius: CGFloat)? {
        guard let entity = id == Self.doorID ? door : id == Kid.id ? kid?.holder : entities[id] else { return nil }
        let center: SIMD3<Float>, size: Float
        if id == Kid.id, let kid {
            center = kid.center
            size = kid.height
        } else if id == Self.doorID {
            // 门正在长大、周围还有星星和光，按量好的大小算
            let b = box(of: entity)
            center = b.center
            size = b.extents.y
        } else if let actor = actors[id] {
            center = actor.center
            size = actor.size
        } else {
            let bounds = entity.visualBounds(relativeTo: nil)
            center = bounds.center
            size = simd_length(bounds.extents) * 0.7
        }
        guard let p = screenPoint(center, in: viewSize) else { return nil }
        let far = max(simd_distance(center, camera.position(relativeTo: nil)), 0.1)
        let radius = CGFloat(size / 2 / (far * tan(halfView))) * viewSize.height / 2 * 1.15
        return (p, min(max(radius, 34), viewSize.height * 0.42))
    }

    // MARK: 等她发现

    /// 没涂过的小东西轮流轻轻鼓一下（1.4 秒，放大不到 5%），提示「这个可以点」。天空、草地这种大块不动。
    private func updateHints() {
        for (id, hint) in hints where time - hint.start > 1.4 { endHint(id) }
        guard time >= nextHint, ceremony == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        nextHint = time + .random(in: 2.5...4.5)
        let asleep = pack.elements.filter {
            $0.kind == .scenery && pack.isHero($0.id) && !awakeIDs.contains($0.id) && hints[$0.id] == nil && pops[$0.id] == nil && $0.paintCamera.orthoHeight <= 3.5
        }
        guard let pick = asleep.randomElement(), let entity = entities[pick.id] else { return }
        hints[pick.id] = (time, entity.transform)
    }

    private func hintScale(_ entity: Entity) -> Float {
        guard let hint = hints.first(where: { entities[$0.key] === entity })?.value else { return 1 }
        return 1 + sin(min(1, (time - hint.start) / 1.4) * .pi) * 0.045
    }

    private func endHint(_ id: String) {
        guard let hint = hints.removeValue(forKey: id) else { return }
        // 有自己动作的元素每帧都会重算姿态，不用复原
        if let entity = entities[id], !motions.contains(where: { $0.0 === entity }) { entity.transform = hint.rest }
    }

    /// 挑战里找到的动物跟着回到门边，第 index 个站第 index 个位置；它那儿飞出一颗星星，亮在门框上。
    func bringHome(_ id: String, index: Int, of count: Int) {
        guard let door = doorPosition else { return }
        let gem = gemEntity(id)
        guard gem != nil || entities[id] != nil else { return }
        gate.collect(index, from: gem.map { box(of: $0).center } ?? middle(of: id))
        actors[id]?.walk(to: door + DoorScene.waiting(index, of: count))
    }

    /// 醒着的动物一个接一个高兴一下。
    func cheerAll() {
        for (k, id) in pack.elements.map(\.id).filter({ actors[$0] != nil && awakeIDs.contains($0) }).enumerated() {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(k) * 160_000_000)
                self?.greet(id)
            }
        }
    }
}

/// 界面要知道的镜头状态。单独放一个，镜头每帧在动时界面不跟着刷新。
@MainActor
@Observable
final class CameraWatch {
    var away = false
    var hint: String?
}
