import Combine
import Metal
import RealityKit
import SwiftUI

/// 整个 App 的状态：当前世界、正在画的元素、语言任务和挑战、设置、声音。
@MainActor
final class AppModel: ObservableObject {
    let store: ArtStore
    let book: LanguageBook
    let progress: ProgressStore
    let voice = Voice()
    let sound = Sound()
    let packs: [WorldPack]
    let wishes: WishStore
    /// 孩子开口说、教小熊（Talk/）。
    private(set) lazy var talk = TalkDirector(model: self, store: TalkStore(file: talkFile))
    private let talkFile: URL?
    /// 会聊天的兔子（Talk/Buddy/）。家长打开、配过对才有。
    private(set) lazy var buddy = Buddy(model: self, store: BuddyStore(file: buddyFile), link: BuddyLink(keychain: !Demo.isOn))
    private let buddyFile: URL?
    /// 正在对小动物说话、教小熊，或者和兔子聊天。
    @Published var talking = false
    /// 每天的惊喜、小动物记得她、白天黑夜。
    private(set) lazy var days = Days(model: self)
    /// 孩子自己操控的小人（Kid/）。
    private(set) lazy var kids = Kids(model: self)
    /// 小动物穿她画的衣服（Wear/）。
    private(set) lazy var wardrobe = Wardrobe(model: self)
    private(set) lazy var gardener = Gardener(model: self)
    private(set) lazy var spring = SpringPlay(model: self)
    private(set) lazy var mirror = MirrorPlay(model: self)
    private(set) lazy var parade = ParadePlay(model: self)
    /// 它在做什么（Doing/）。
    private(set) lazy var doing = DoingPlay(model: self)
    /// 帐篷里是谁（Tent/）。
    private(set) lazy var tent = TentPlay(model: self)
    /// 迎接客人（Welcome/）。
    private(set) lazy var welcome = WelcomePlay(model: self)
    /// 潜水艇巡游（Patrol/）。
    private(set) lazy var patrol = PatrolPlay(model: self)
    /// 水果宴（Feast/）。
    private(set) lazy var feast = FeastPlay(model: self)
    /// 要她帮忙的小故事（Tale/）。
    private(set) lazy var tale = TalePlay(model: self)
    /// 一起收拾（Tidy/）。
    private(set) lazy var tidy = TidyPlay(model: self)
    /// 玩具房的几样玩法（Toys/）。
    private(set) lazy var toys = ToysPlay(model: self)
    /// 我的星空电影（Movie/）。
    private(set) lazy var movie = MoviePlay(model: self)
    /// 画什么就能玩什么（Draw/）。
    private(set) lazy var draws = DrawPlay(model: self)

    @Published private(set) var world: World3D?
    @Published private(set) var loadError: String?
    /// 当前世界已经画出第一帧（之前盖着加载画面）。
    @Published private(set) var worldVisible = false
    /// 揭开后过一小会儿才收手指：她在加载画面上连着点，不会误点到世界里的东西。
    @Published private(set) var worldTouchable = false
    /// 这次打开 App 以后已经画出过一个世界，着色器都准备好了。
    private static var warm = false
    /// 正在画的元素。
    @Published private(set) var board: Board? {
        didSet {
            // 画画时后面的世界看不见，让它歇着，手指底下的线才跟得上；一退出马上接着动
            worldRest?.cancel()
            guard board != nil else {
                boardLingers = boardSettled || boardLingers
                boardSettled = false
                world?.rest(false)
                island?.cover(false)
                // 镜头转回来以后要过几帧才画出世界，这时底色先垫着，不露出最下面的夜空蓝
                worldRest = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if !Task.isCancelled { self?.boardLingers = false }
                }
                return
            }
            boardLingers = false
            worldRest = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard let self, !Task.isCancelled, self.board != nil else { return }
                self.world?.rest(true)
                self.island?.cover(true)
                withAnimation(Ease.fade) { self.boardSettled = true }
            }
        }
    }
    private var worldRest: Task<Void, Never>?
    /// 画纸在屏幕上的哪里（全局坐标，和 3D 画面同一套）。
    var paperFrame: CGRect?
    /// 画好的小动物要从纸里跳出去：画板原地淡掉，不缩回去。
    @Published private(set) var boardLeaps = false
    /// 世界的镜头已经转去拍预览：画板自己的底色可以撤掉，露出下面的预览。
    @Published private(set) var boardSettled = false
    /// 画板刚收起，底色还垫在世界后面。
    @Published private(set) var boardLingers = false
    /// 正在进行的语言任务或守护者挑战。
    @Published private(set) var quest: Quest? {
        didSet {
            guard quest !== oldValue else { return }
            let wasShopping = playScene?.isShopping == true
            playScene?.dismiss()      // 不管怎么结束的，站着等的都放走
            playScene = nil
            // 买完了退回来看整座岛；她自己转过镜头、去画画了就不动
            if wasShopping { stepBack() }
            pickedFood = nil
            asker = nil
        }
    }
    /// 小任务里正演着的：谁在做动作，谁等着喂（World/PlayScene.swift）。
    private var playScene: PlayScene?
    /// 这一题是谁问的；没有就是主播。
    private var asker: String?
    /// 喂食的盘子里各样吃的什么样；点中了、等着点小动物的那样。
    @Published private(set) var foods: [String: UIImage] = [:]
    @Published private(set) var pickedFood: String?
    /// 做小任务时她上次动手的时候：正答着、正拖着吃的就不收走。
    private var lastFeed = Date.distantPast
    // 家长区的设置，存在 UserDefaults
    @Published var stayInside = UserDefaults.standard.object(forKey: "stayInside") as? Bool ?? true {
        didSet { UserDefaults.standard.set(stayInside, forKey: "stayInside") }
    }
    @Published var soundOn = UserDefaults.standard.object(forKey: "soundOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundOn, forKey: "soundOn"); tune() }
    }
    @Published var voiceOn = UserDefaults.standard.object(forKey: "voiceOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceOn, forKey: "voiceOn"); tune() }
    }
    /// 什么时候在英文后面补中文，默认需要时才说。
    @Published var chineseHelp = ChineseHelp(rawValue: UserDefaults.standard.string(forKey: "chineseHelpMode") ?? "") ?? .needed {
        didSet { UserDefaults.standard.set(chineseHelp.rawValue, forKey: "chineseHelpMode") }
    }
    /// 涂色时旁边的人偶尔说一句她正在涂的，见 PaintChat。
    @Published var paintTalk = UserDefaults.standard.object(forKey: "paintTalk") as? Bool ?? true {
        didSet { UserDefaults.standard.set(paintTalk, forKey: "paintTalk") }
    }
    /// 涂好的动物自己演小故事。演示和截图时默认不演，加启动参数 -storiesOn YES 才演。
    @Published var storiesOn = UserDefaults.standard.object(forKey: "storiesOn") == nil ? !Demo.isOn : UserDefaults.standard.bool(forKey: "storiesOn") {
        didSet { UserDefaults.standard.set(storiesOn, forKey: "storiesOn"); world?.stories.isOn = storiesOn }
    }
    /// 课堂上学到第几单元，家长填的，没填是 nil。只有打开了聊天才会跟着聊天发出去。
    @Published var unit: Int? = UserDefaults.standard.object(forKey: "unit") as? Int {
        didSet { UserDefaults.standard.set(unit, forKey: "unit") }
    }
    /// 休息提醒：0 是关，否则是分钟。
    @Published var restMinutes = UserDefaults.standard.integer(forKey: "restMinutes") {
        didSet { UserDefaults.standard.set(restMinutes, forKey: "restMinutes"); playedSeconds = 0 }
    }
    /// 到时间了，画面被盖住，等家长长按小锁。
    @Published private(set) var resting = false { didSet { tune() } }
    /// 正在听孩子说话：别的声音都停下，不然麦克风会听到我们自己。
    var isListening = false { didSet { tune() } }

    /// 声音开不开只在这里定：家长的开关、正在听她说话、休息，三件事一起算，谁先结束都不会把声音错开。
    /// 休息时只剩「让眼睛休息一下吧」那一句，别的话在 say 里拦下。
    private func tune() {
        let hasSound = soundOn && !isListening && !resting, hasVoice = voiceOn && !isListening
        if sound.enabled != hasSound { sound.enabled = hasSound }
        if voice.enabled != hasVoice { voice.enabled = hasVoice }
        if book.isMuted == voiceOn { book.isMuted = !voiceOn }
    }
    /// 家长中心的外观：auto / light / dark。
    @Published var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "auto" {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance") }
    }
    /// 这个世界里活过来的东西占多少（0–1）。
    @Published private(set) var created: Double = 0
    /// 这个世界里已经活过来的元素。
    @Published private(set) var awakeIDs: Set<String> = []
    /// 唤醒仪式正在放（约 3 秒），点屏幕任何地方跳过。
    @Published private(set) var awakening = false {
        didSet { world?.keepsClear = awakening }
    }
    /// 画板化成光点的那一下。
    @Published private(set) var sparkles: UUID?
    @Published var showParent = false {
        // 家长看完关上时才照着单元开世界：选的时候滑过头还来得及改
        didSet { if oldValue, !showParent { openLearned() } }
    }
    /// 主界面「我的宇宙」。真正打开 App 时一上来就是它，点小岛才进世界。
    @Published var showUniverse = false
    /// 正飞过去的世界，加载画面上飘着它的小岛。
    @Published private(set) var loading: WorldPack?
    /// 我的创作（孩子涂过的东西，按世界分组）。
    @Published var showCreations = false
    /// 几张整页各从哪里长出来、关上时缩回哪里（画面的几成）：画板从要涂的东西，「我的创作」从它的按钮，宇宙朝着那座岛。
    @Published private(set) var boardSpot = UnitPoint.center
    @Published private(set) var creationsSpot = UnitPoint.top
    @Published private(set) var universeSpot = UnitPoint.center
    /// 有人开口了：左下角的头像、气泡、世界里它的身体，都看这一个，所以一起换、一起停。
    struct Cue: Identifiable, Equatable {
        let id: UUID
        let speaker: Speaker
        /// 只给读屏用，不显示。
        let text: String
        /// 做什么：画笔、放大镜……（SF Symbols）
        var symbols: [String] = []
        /// 说的是谁。
        var picture: UIImage?
        /// 说话人的脸，出声时才取。
        var portrait: Portrait?
        static func == (a: Cue, b: Cue) -> Bool { a.id == b.id }
    }

    /// 现在谁在说；没人说话是 nil，左下角是主播。声音真的出来那一刻才换，说完停一小会儿再收。
    @Published private(set) var cue: Cue? {
        didSet {
            guard cue != oldValue else { return }
            world?.talker = cue?.speaker.role
        }
    }
    /// 正在出声。说完那一刻嘴、小喇叭马上停，头像和气泡再留一小会儿。
    @Published private(set) var isTalking = false
    /// 排着队、还没出声的，气泡里要放什么先记着。
    private var cues: [Cue] = []
    /// 说完以后，头像和气泡一起再留几秒。
    private static let linger = 1.0
    /// 孩子画出来的新朋友：不在内容包里，也能开口。
    private var guests: [String: Portrait] = [:]
    /// 刚念过名字的东西；很快又点它，就是在问「这是什么」。
    private var lastNamed: (id: String, at: Date)?
    private var cueTimer: Task<Void, Never>?
    private var playedSeconds = 0
    private var restTimer: Task<Void, Never>?

    struct Board: Identifiable {
        /// 正在涂世界里的哪个；给许愿画吃的时没有。
        let element: WorldPack.Element?
        let engine: PaperEngine
        /// 正在实现的愿望。
        var wish: Wish?
        /// 正在画的惊喜。
        var gift: DayGift?
        /// 正在画的、要种到地里的。
        var crop: Crop?
        /// 正在白纸上随便画的。
        var drawn: Drawn?
        /// 正在画的小岛花纹。
        var island: IslandPaint?
        /// 正在给小人涂色、挑发型和衣服。
        var isKid = false
        var id: String { element?.id ?? wish?.id ?? gift?.id ?? crop?.id ?? drawn?.id ?? island.map { "island-" + $0.skin } ?? (isKid ? "kid" : "") }
    }

    /// 小动物正在许的愿。
    @Published private(set) var wish: Wish?
    /// 头上的泡泡亮着，等孩子来点。
    @Published private(set) var wishShown = false
    /// 泡泡里的小图：想吃的东西的线稿。
    @Published private(set) var wishPicture: UIImage?

    /// 刚点到的东西，外面亮一圈金光。
    @Published private(set) var lit: Lit?
    /// 点了主角以外的东西（草地、树……）后冒出来的小画笔，点它才进画板。
    @Published private(set) var pen: Pen?
    /// 手指刚点到的一块背景，荡开一圈光。
    @Published private(set) var ripple: Ripple?
    /// 正飞向计数的那颗星星；计数现在在画面的哪里（StarCount 告诉它）。
    @Published private(set) var star: Star?
    var starSpot: CGPoint?
    private var penTimer: Task<Void, Never>?
    private var litTimer: Task<Void, Never>?

    struct Lit: Identifiable {
        let id = UUID()
        let element: String
        let at = Date()
        /// 光圈亮多久（秒）。
        static let seconds = 1.5
    }

    struct Ripple: Identifiable {
        let id = UUID()
        /// 手指点的位置（画面上的点）。
        let point: CGPoint
        let at = Date()
        static let seconds = 0.6
    }

    struct Star: Identifiable {
        let id = UUID()
        let from: CGPoint
        let to: CGPoint
        let at = Date()
    }

    struct Pen: Identifiable {
        let id = UUID()
        let element: WorldPack.Element
        /// 手指点的位置（画面上的点）。
        let point: CGPoint
        static let seconds = 4.0
        /// 涂好的东西旁边多留一会，她要先看它动一动才想起来换颜色。
        static let longer = 8.0
    }

    /// 画笔拿在手里：都涂好以后点右下角的画笔，再点什么就直接打开什么的画板，接着原来的画涂。
    @Published private(set) var isBrushHeld = false
    private var brushTimer: Task<Void, Never>?

    private func holdBrush() {
        sound.tone(784, 0.14, volume: 0.12)
        say("Tap something to paint it again!", symbols: ["paintbrush.pointed.fill", "hand.tap.fill"], chinese: "想给谁换颜色，就点一点它")
        withAnimation(Ease.pop) { isBrushHeld = true }
        brushTimer?.cancel()
        brushTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.dropBrush()
        }
    }

    private func dropBrush() {
        brushTimer?.cancel()
        guard isBrushHeld else { return }
        withAnimation(Ease.quick) { isBrushHeld = false }
    }

    /// 刚被点过一次的元素；再点一次进入画板。
    private var focused: (id: String, at: Date)?
    private var autoOpen: Task<Void, Never>?
    /// 念完名字，马上要自己进画板。
    var isOpening: Bool { autoOpen != nil }

    private func cancelOpening() {
        autoOpen?.cancel()
        autoOpen = nil
    }
    private var taskTimer: Task<Void, Never>?
    private var pace = TaskPace()
    private var taskVariant = 0
    /// 刚画好的吃的，用得最多的颜色。
    private var wishColor: String?
    /// 孩子真正用的：作品、词汇和进度都存在 Documents 里。
    convenience init() {
        self.init(store: ArtStore(), book: LanguageBook(file: LanguageBook.defaultFile),
                  packs: WorldPack.bundled(), progressFile: ProgressStore.defaultFile, talkFile: TalkStore.defaultFile, buddyFile: BuddyStore.defaultFile)
    }

    init(store: ArtStore, book: LanguageBook, packs: [WorldPack], progressFile: URL?, talkFile: URL? = nil, buddyFile: URL? = nil) {
        self.store = store
        self.talkFile = talkFile
        self.buddyFile = buddyFile
        self.book = book
        self.packs = packs
        wishes = WishStore(works: store)
        progress = ProgressStore(file: progressFile, first: packs.first?.id)
        tune()
        openLearned()
        showUniverse = !Demo.isOn
        voice.onTurn = { [weak self] line in self?.turned(to: line) }
        startRestTimer()
        // 内存不够时先放掉提前读的世界；真的进去时再重新读，新画面低一档
        lowMemory = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in Task { @MainActor in await self?.dropPrepared() } }
    }
    private var lowMemory: AnyCancellable?

    /// 加载画面上点一下：每点一下高一个音，五声音阶，乱点也好听。
    func playedWhileWaiting(_ step: Int) {
        let steps: [Double] = [0, 2, 4, 7, 9, 12, 9, 7, 4, 2]
        sound.tone(523 * pow(2, steps[step % steps.count] / 12), 0.3, volume: 0.14)
    }

    /// 说一句英文，头像换成说话的人，气泡里出图。小动物开口都走这里：say("I'm sleepy!", as: .role("rabbit"))。
    /// 给了 chinese 就按规则决定要不要补中文；没给 word 的是整句提示，不算某个词，开着中文帮助就跟着说。
    /// 小动物的话再给一句 told，是主播转述的中文（「兔子想吃苹果！」）；没给就由它自己说 chinese。见 Voice.hostSpeaksChinese。
    /// interrupts: false 是等前面的人说完再说，两个角色一问一答时用。
    func say(_ text: String, symbols: [String] = [], picture: UIImage? = nil, word: String? = nil, chinese: String? = nil, told: String? = nil,
             again: Bool = false, waits: Bool = true, as who: Speaker = .host, interrupts: Bool = true) {
        guard voiceOn, !resting else { return }
        let now = Cue(id: UUID(), speaker: who, text: text, symbols: symbols, picture: picture)
        cues = cues.suffix(7) + [now]
        var chinese = chinese, helper: (who: Speaker, cue: UUID)?
        if Voice.hostSpeaksChinese, who.role != nil, let told {
            let next = Cue(id: UUID(), speaker: .host, text: told, symbols: symbols, picture: picture)
            cues.append(next)
            chinese = told
            helper = (.host, next.id)
        }
        func speak(_ chinese: String? = nil, after seconds: Double? = nil) {
            voice.say(text, chinese: chinese, after: seconds, as: who, cue: now.id, helper: helper, interrupts: interrupts)
        }
        guard let chinese else { return speak() }
        let timing: ChineseTiming
        if let word { timing = WordRecord.chinese(for: book.words[word], help: chineseHelp, again: again) }
        else { timing = chineseHelp == .off ? .silent : .now }
        switch timing {
        case .silent: speak()
        case .now:
            speak(chinese)
            if let word { book.introduced(word) }
        case .later:
            // 不等反应的场合（活过来、选颜色）就只说英文
            if waits { speak(chinese, after: 4) } else { speak() }
        }
    }

    /// 念出一个东西的名字；涂过的带上颜色。
    private func name(_ element: WorldPack.Element, color: String? = nil, again: Bool = false, waits: Bool = true) {
        guard let word = element.spoken else { return }
        if let pack, let line = Ladder.spotted(element, color: color, waking: !waits, in: pack, book: book) {
            say(line.en, picture: picture(of: element.id), word: line.fresh ?? word, chinese: line.zh, again: again, waits: waits)
            for one in line.heard { book.heard(one, in: waits ? "tap" : "wake") }
            return
        }
        let said = Ladder.naming(element, color: color, waking: !waits, book: book)
        say(Voice.describe(word: word, color: said.color, size: said.size), picture: picture(of: element.id), word: word,
            chinese: Voice.describeChinese(name: element.chinese, color: said.color, size: said.size), again: again, waits: waits)
        let context = waits ? "tap" : "wake"
        if let size = said.size { book.heard(Ladder.size(size), in: context) }
        if let en = Voice.english(said.color) { book.heard(Ladder.color(en), in: context) }
        // 只听不问的（桥、房子、天空）也记下来，家长看得到
        if element.word == nil { book.heard(word, in: context) }
    }

    /// 念选中的颜色。橙色和橘子都叫 orange，所以颜色单独记。
    func say(color c: PaintColor, again: Bool) {
        guard let en = c.en else { return voice.sayChinese(c.spokenName) }
        say(en, word: Ladder.color(en), chinese: c.spokenName, again: again, waits: false)
        book.heard(Ladder.color(en), in: "paint")
    }

    /// 真的轮到谁出声了；nil 是都说完了。
    private func turned(to line: SpokenLine?) {
        cueTimer?.cancel()
        if isTalking != (line != nil) { isTalking = line != nil }
        guard let line else {
            cueTimer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.linger * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.cue = nil
            }
            return
        }
        // 同一次开口（英文后面接中文）：头像和气泡都不动
        guard cue?.id != line.cue else { return }
        var now = cues.first { $0.id == line.cue } ?? Cue(id: line.cue, speaker: line.speaker, text: line.text)
        now.portrait = portrait(of: line.speaker)
        cue = now
    }

    /// 主播正说着（或者正要说）这一句，就停下，气泡也收起来。
    func hushHost(saying text: String) {
        guard let last = cues.last(where: { $0.speaker == .host }), last.text == text, cues.last?.id == last.id else { return }
        voice.stop()
        cueTimer?.cancel()
        cue = nil
    }

    /// 要离开这里了（进画板、回宇宙、换世界）：小动物的话说到一半也停下，不留在别的画面上。主播的话照说。
    func hushRole() {
        voice.stopRoles()
        guard cue?.speaker.role != nil else { return }
        cueTimer?.cancel()
        cue = nil
    }

    // MARK: 头像

    /// 说话人的头像。小动物用孩子自己涂的那张画，取脸的那一块。
    func portrait(of who: Speaker) -> Portrait {
        guard let id = who.role else { return Portrait(image: Art.image("guide"), mouth: voice.cast.look(of: .host)?.mouth.map { Portrait.Mouth($0) }) }
        if let guest = guests[id] { return guest }
        return Portrait.of(picture(of: id), look: voice.cast.look(of: who))
    }

    /// 让内容包里没有的（孩子画出来的新朋友）也能开口，之后 say(..., as: .role(id)) 就行。
    /// look 里的脸、嘴、声音都可以不给：头像用整张画，声音从名字算出来。body 是世界里跟着说话一动一动的那个实体。
    func join(_ id: String, picture: UIImage, look: Cast.Role = Cast.Role(), body: Entity? = nil) {
        voice.cast.add(id, look)
        guests[id] = Portrait.of(picture, look: voice.cast.look(of: .role(id)))
        world?.talk.join(id, body: body)
    }

    /// 右上角的星星计数。
    var paintedCount: (done: Int, total: Int) {
        guard let pack else { return (0, 0) }
        return Self.stars(heroes: pack.heroIDs, all: pack.elements.map(\.id), awake: awakeIDs)
    }

    /// 先只数主角（数目小，孩子看得到头），主角都涂完了再数全部。
    nonisolated static func stars(heroes: [String], all: [String], awake: Set<String>) -> (done: Int, total: Int) {
        let done = heroes.filter(awake.contains).count
        if done < heroes.count { return (done, heroes.count) }
        return (all.filter(awake.contains).count, all.count)
    }

    /// 接下来推荐涂哪个：先按顺序挑主角，再挑有英语词的，最后随便一个。
    nonisolated static func next(in pack: WorldPack, awake: Set<String>) -> WorldPack.Element? {
        if let hero = pack.heroes.first(where: { !awake.contains($0.id) }) { return hero }
        let blank = pack.elements.filter { !awake.contains($0.id) }
        // 天空最后才推荐：一涂整个画面都变
        return blank.first { $0.word != nil } ?? blank.first { $0.place != .sky } ?? blank.first
    }

    /// 世界的名牌只在刚进来时露一会儿，不一直挡着天空。
    @Published private(set) var titleShown = false
    private var titleTimer: Task<Void, Never>?

    private func showTitle() {
        titleTimer?.cancel()
        withAnimation(.easeOut(duration: 0.4)) { titleShown = true }
        titleTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeIn(duration: 0.5)) { self.titleShown = false }
        }
    }

    /// 小手指着谁：门刚出现、还没进去过时指着门；还什么都没涂时马上指着第一个；之后她停了几秒没动，就指着下一个。
    var hintHero: String? {
        guard passage == nil, !isDoorMoment, worldVisible, !showUniverse, !showCreations, board == nil, quest == nil, wish == nil, !talking, !awakening, pen == nil, lit == nil else { return nil }
        if let world, world.hasDoor, let next = nextWorld(after: world.pack.id) {
            if progress.progress.attempts[world.pack.id, default: 0] == 0 { return World3D.doorID }
            // 进去过又出来的：她停下来时才指
            if world.hint != nil, !progress.isUnlocked(next.id), !progress.progress.isDone(world.pack.id) { return World3D.doorID }
        }
        // 门口的惊喜在招手，或者小动物正说着话：小手先不指别的
        if days.isBusy || days.isPointing || days.isWindingDown || gardener.isBusy || spring.isBusy || mirror.isBusy || parade.isBusy || doing.isBusy || tent.isBusy || welcome.isBusy || patrol.isBusy || feast.isBusy || tale.isBusy || tidy.isBusy || toys.isBusy || movie.isBusy || draws.isBusy { return nil }
        return created == 0 ? world?.invited : world?.hint
    }

    /// 点在空白的天上：旁边冒出小画笔，点它才涂天空。多半是没点中别的东西，
    /// 所以小画笔离手指远一点，在原地连着点几下也不会进画板。
    func tappedSky(at point: CGPoint) {
        talk.cancel()
        buddy.cancel()
        if days.tapped(at: point) || tale.tapped(at: point) || gardener.tapped(at: point) || gardener.isBusy || mirror.tapped(at: point) || mirror.isBusy || parade.tapped(at: point) || parade.isBusy || draws.tapped(at: point) { return }
        // 喷泉正问颜色：点天空也说天空是什么颜色
        if spring.isBusy {
            ripple(at: point)
            if let sky = pack?.sky { _ = spring.tapped(sky) }
            return
        }
        // 小动物正在各处玩：没点中什么，接着玩
        if doing.isBusy || tent.isBusy || welcome.isBusy || patrol.isBusy || feast.isBusy || tale.isBusy || tidy.isBusy || toys.isBusy || movie.isBusy || draws.isBusy { return ripple(at: point) }
        hidePen()
        if board == nil { ripple(at: point) }
        guard board == nil, quest == nil, !awakening, !isDelivering, let sky = pack?.sky else { return }
        cancelOpening()
        focused = nil
        if isBrushHeld { return open(sky, at: point) }
        showPen(for: sky, at: Self.aside(point, in: world?.viewSize ?? .zero))
    }

    /// 离手指 130 点、朝画面中间的地方：靠边时也不会被挤回手指底下。
    nonisolated static func aside(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x + (point.x > size.width / 2 ? -130 : 130), y: point.y)
    }

    /// 右下角的画笔按钮：挑一个还没涂的东西，镜头飞过去、念名字，然后自己进画板。
    func suggest() {
        guard board == nil, quest == nil, !awakening, !isDelivering, let world else { return }
        if isBrushHeld { return dropBrush() }
        dropWish()
        // 都涂好了：拿起画笔，想重新涂哪个就点哪个
        guard let element = world.invited.flatMap(world.pack.element) ?? Self.next(in: world.pack, awake: awakeIDs) else { return holdBrush() }
        cancelOpening()
        hidePen()
        name(element)
        if !element.isBackdrop { light(element, in: world) }
        world.focus(on: element, close: false)
        openSoon(element)
    }

    /// 停一小会儿（镜头飞近、念完名字）自己进画板。
    private func openSoon(_ element: WorldPack.Element) {
        cancelOpening()
        autoOpen = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.autoOpen = nil
            self?.open(element)
        }
    }

    /// 孩子开始拖世界了：她想看看别处，不再自己进画板，小画笔也收起来。
    func worldTouched() {
        cancelOpening()
        focused = nil
        voice.cancelLater()
        hidePen()
    }

    /// 从「我的创作」点一件作品：去它所在的世界，镜头飞过去，它开心地动一下。
    func visit(world id: String, element elementID: String) {
        guard let target = packs.first(where: { $0.id == id }) else { return }
        withAnimation(Ease.page) {
            showCreations = false
            // 要换世界时由 travel 来收起主界面，加载画面才知道飞向哪座岛
            if pack?.id == id { showUniverse = false }
        }
        Task { [weak self] in
            guard let self else { return }
            if self.pack?.id != id {
                self.travel(to: target)
                while self.world?.pack.id != id || !self.worldVisible {
                    guard self.loadError == nil else { return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            guard let world = self.world, let element = target.element(elementID) else { return }
            world.focus(on: element, close: false)
            world.greet(element.id)
            self.name(element, color: self.store.art(world: id, element: elementID)?.mainColor)
        }
    }

    var pack: WorldPack? { world?.pack }

    /// 进一个世界。
    func enter(_ pack: WorldPack) async {
        loadError = nil
        worldVisible = false
        worldTouchable = false
        loading = pack
        guard MTLCreateSystemDefaultDevice() != nil, !World3D.unsupportedSimulator else {
            failed("这台设备不能显示 3D 世界")
            return
        }
        let world: World3D
        do {
            world = try await ready(pack)
        } catch {
            failed("\(pack.name) 打不开：\(error.localizedDescription)")
            return
        }
        // 加载时家长重置了：这个不要了
        guard loading?.id == pack.id else { return }
        world.onGrab = { [weak self] in self?.worldTouched() }
        world.relay.play = { [weak self] name, volume, delay in self?.sound.play(name, volume: volume, after: delay) }
        world.relay.onInvite = { [weak self, weak world] id in
            // 头几个说出来，后面只发光，不一直催
            guard let self, let world, self.may(.invite), world.relay.count <= 3, let element = pack.element(id), let word = element.spoken else { return }
            self.say("Let's color the \(element.isMany ? Count.plural(word) : word)!", symbols: ["paintbrush.pointed.fill"], picture: self.picture(of: id), word: word,
                     chinese: "给\(element.chinese)涂颜色", interrupts: !self.voice.isBusy)      // 正念着她涂的颜色，等念完
        }
        // 台上有别的事：没涂的那个先不招手，免得两边一起叫她
        world.relay.isStageTaken = { [weak self] in
            guard let self else { return false }
            return !self.busy.isDisjoint(with: [.quest, .talk, .wish, .day, .kid, .passage, .asking, .wear, .garden, .spring, .mirror, .parade, .doing, .tent, .welcome, .patrol, .feast, .tale, .tidy, .toys, .movie, .draw])
        }
        world.wishes.onEvent = { [weak self, weak world] event in
            guard let self, let world, self.world === world else { return }
            self.heard(event, in: world)
        }
        world.stories.isOn = storiesOn
        world.stories.mayStart = { [weak self] in self?.may(.story) == true }
        world.stories.isWishWaiting = { [weak self] in
            // 过几秒自己就完的不算拦着：不然小故事会抢在愿望前面开始
            guard let self, !Demo.isOn, self.hasWishers else { return false }
            return Turns.may(.wish, self.busy.subtracting(.passing))
        }
        world.stories.isSomeoneWaiting = { [weak self] in
            guard let self else { return .no }
            // 挑战要用所有动物、她点了谁要聊天，马上散；惊喜等着来，演一会儿再散
            return self.quest?.kind == .challenge || self.buddy.isComing ? .now : self.days.isNext ? .soon : .no
        }
        world.gate.onLit = { [weak self] k in
            // 一颗比一颗高
            let steps = [0, 2, 4, 7, 9, 12, 14, 16, 19, 21]
            self?.sound.tone(523 * pow(2, Double(steps[min(k, steps.count - 1)]) / 12), 0.35, volume: 0.16)
        }
        let isFirstVisit = !hasArt(in: pack.id)
        voice.cast = Cast.bundled.adding(Cast.load(pack.url("cast.json")))
        guests = [:]
        world.talk.mouth = { [weak self] in self.map { max($0.voice.mouth, $0.buddy.mouth) } ?? 0 }
        self.world = world
        updateCreated()
        days.enter(world)
        kids.enter(world)
        wardrobe.enter(world)
        gardener.enter(world)
        spring.enter(world)
        doing.enter(world)
        tent.enter(world)
        welcome.enter(world)
        patrol.enter(world)
        feast.enter(world)
        tale.enter(world)
        tidy.enter(world)
        toys.enter(world)
        movie.enter(world)
        draws.enter(world)
        mirror.enter(world)
        parade.enter(world)
        Task { [weak self] in
            // 还没画出来就不要它了：别一直等，等着就放不掉
            while !world.hasRendered, self?.world === world { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard self?.world === world else { return }
            // 第一次打开时显卡还在准备着色器，这时揭开只看得到半成品：小岛多飞一会儿
            try? await Task.sleep(nanoseconds: Self.warm ? 300_000_000 : 2_500_000_000)
            // 实景也准备好了再揭开；太久就先揭开，不让孩子一直等
            // 只数真的在等的时间：中途切到别的 App 再回来不算
            let most = Demo.isOn ? LushWait.mostInDemo : LushWait.most
            var waited = 0.0, last = Date()
            while let lush = world.lush, !lush.isSettled, waited < most {
                try? await Task.sleep(nanoseconds: 50_000_000)
                waited += min(0.25, Date().timeIntervalSince(last))
                last = Date()
            }
            guard let self, self.world === world else { return }
            Self.warm = true
            world.lush?.revealed()
            world.isShown = true
            if isFirstVisit, !Demo.isShot { world.arrive() }
            withAnimation(.easeIn(duration: 0.6)) { self.worldVisible = true }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard let self, self.world === world, self.worldVisible else { return }
                self.worldTouchable = true
            }
            self.sound.startMusic(pack.id + "-music")
            self.showTitle()
            self.loading = nil
        }
        world.refreshRainbow(colors: colorsUsed(in: pack))
        progress.entered(pack.id)
        // 还什么都没涂：引导角色说一句，告诉她可以给东西涂色（D02 左下的气泡）
        if created == 0 {
            Task { [weak self] in
                // 揭开以后才说，盖着的时候她看不到能涂什么
                while let self, self.world === world, !self.worldVisible { try? await Task.sleep(nanoseconds: 100_000_000) }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self, self.world === world, self.created == 0, self.may(.invite) else { return }
                self.say("Find something to give it color.", symbols: SpeechBubble.findAndColor, chinese: "找一个东西，给它涂上颜色")
            }
        }
        refreshDoor()
        scheduleTask()
        talk.live(in: world)
    }

    /// 选小岛时先在后面把最可能去的那个世界读好，点了就少等一会。
    private var preparing: (id: String, task: Task<World3D, Error>)?

    /// 只在还没进过世界时做：进过的那个本来就留着，两个一起留太占内存。
    func prepare(_ pack: WorldPack? = nil) {
        // 和小手指着的是同一座：新开的、还没画过的；都画过了就是最近去过的
        let wanted = pack ?? packs.last { progress.isUnlocked($0.id) && !hasArt(in: $0.id) } ?? packs.first { $0.id == progress.progress.current } ?? packs.first
        guard world == nil, island == nil, loading == nil, preparing == nil, let wanted, progress.isUnlocked(wanted.id),
              MTLCreateSystemDefaultDevice() != nil, !World3D.unsupportedSimulator else { return }
        preparing = (wanted.id, load(wanted))
    }

    private func load(_ pack: WorldPack) -> Task<World3D, Error> {
        let store = self.store
        return Task {
            let world = World3D(pack: pack, store: store)
            try await world.load()
            return world
        }
    }

    /// 先读好的那个能用就用，正在读就接着等它，不读两遍；没读成就重新读一次。
    private func ready(_ pack: WorldPack) async throws -> World3D {
        if let early = preparing, early.id == pack.id {
            let world = try? await early.task.value
            // 等的时候可能内存不够，已经不要它了
            if preparing?.task == early.task {
                preparing = nil
                if let world {
                    world.refreshLush()      // 读好以后家长可能开关过「实景画面」
                    return world
                }
            }
        }
        await dropPrepared()
        return try await load(pack).value
    }

    /// 提前读的不要了：停下来、收干净，再读别的，不让两个世界同时占着内存。
    private func dropPrepared() async {
        if let early = preparing {
            preparing = nil
            early.task.cancel()
            dropping = Task { [before = dropping] in
                await before?.value
                if let world = try? await early.task.value { world.lush?.close() }
            }
        }
        await dropping?.value
        dropping = nil
    }
    private var dropping: Task<Void, Never>?

    /// 世界打不开：回到主界面，不把孩子留在加载画面里。
    private func failed(_ message: String) {
        loadError = message
        loading = nil
        guard !Demo.isOn else { return }
        withAnimation(Ease.page) { showUniverse = true }
    }

    // MARK: 点世界

    /// point 是手指在画面上的位置；演示脚本点实体时不给，就用它在画面上的中心。
    func tapped(_ entity: Entity, at point: CGPoint? = nil) {
        guard board == nil, let world else { return }
        if isBrushHeld, canRepaint(entity) {
            talk.cancel()
            buddy.cancel()
            if kids.canPaint(entity) {
                dropBrush()
                return paintKid()
            }
            if !world.isDoor(entity), let element = world.element(for: entity) {
                touched(element, at: point, in: world)
                name(element)
                return open(element, at: element.isBackdrop ? point : nil)
            }
        }
        if talk.tapped(kids.isKid(entity) ? Kid.id : world.element(for: entity)?.id) { return }
        if buddy.tapped(world.element(for: entity)?.id) { return }
        if days.tapped(at: point, over: entity) || gardener.tapped(at: point, over: entity) || mirror.tapped(at: point, over: entity) || parade.tapped(at: point, over: entity) || tale.tapped(at: point) || draws.tapped(at: point, over: entity) { return }
        // 菜地里正忙着、正要照镜子、正游行：点到别的只弹一下、念名字，没点中也不会跑去画别的
        if gardener.isBusy || mirror.isBusy || parade.isBusy, !world.isDoor(entity) {
            guard let element = world.element(for: entity) else { return }
            touched(element, at: point, in: world)
            return
        }
        if quest == nil, !isDelivering, !world.isDoor(entity), let element = world.element(for: entity), spring.tapped(element) || tent.tapped(element) || welcome.tapped(element) || patrol.tapped(element) || feast.tapped(element) || tale.tapped(element) || tidy.tapped(element) || toys.tapped(element) || movie.tapped(element) || doing.tapped(element) {
            touched(element, at: point, in: world)
            return
        }
        // 正猜帐篷里是谁、正迎接客人、潜水艇正巡游、正开水果宴、正演小故事、正收拾：点到别的只弹一下
        // 点门是要进去，马上让开；同一样还没涂的连着点两下，是想涂它，也让开
        if tent.isBusy || welcome.isBusy || patrol.isBusy || feast.isBusy || tale.isBusy || tidy.isBusy || toys.isBusy || movie.isBusy || draws.isBusy, !world.isDoor(entity) {
            guard let element = world.element(for: entity) else { return }
            guard wantsToPaint(element) else { return touched(element, at: point, in: world) }
            stopPlays()
        }
        // 正换着衣服：她点了别的，马上换好，让开
        if wardrobe.isBusy { wardrobe.stop() }
        // 正问着「它会不会」：再点它一下，马上做给她看；点别的就不问了
        if let now = canAsk {
            if let element = world.element(for: entity), element.id == now.id, !now.go.isGiven {
                touched(element, at: point, in: world)
                now.isHurried = true
                return
            }
            stopCanAsk()
        }
        hidePen()
        if kids.isKid(entity) {
            cancelOpening()
            focused = nil
            kids.tappedSelf()
            return
        }
        // 乌云正在送东西：点到什么只弹一下、念名字，不进画板
        if isDelivering {
            guard let element = world.element(for: entity) else { return }
            touched(element, at: point, in: world)
            return
        }
        // 点许愿的那只，和点它头上的泡泡一样
        if wishShown, let wish, world.element(for: entity)?.id == wish.who {
            acceptWish()
            return
        }
        if world.isDoor(entity) {
            startChallenge()
            return
        }
        if let gem = world.gem(for: entity), let q = quest {
            world.pressGem(gem.id)
            guard isAsking else { return }
            answer(id: gem.id, word: gem.phrase, in: q)
            return
        }
        guard let element = world.element(for: entity) else { return }
        if quest != nil {
            touched(element, at: point, in: world)
            if isAsking { answer(element) }
            return
        }
        cancelOpening()
        let saved = store.art(world: world.pack.id, element: element.id)
        let awake = saved?.isAwake == true
        // 涂好的角色会聊天（家长打开了才有）：点它就开始。拿着画笔、长按照样能重新涂
        if awake, buddy.start(element, in: world) { return }
        // 正在请她涂的那个也直接进画板
        let hero = world.pack.isHero(element.id) || world.invited == element.id
        // 涂好的草地、沙地：最近的小动物走过去，不冒小画笔，也不一直念名字。想换颜色还是长按
        if awake, element.isBackdrop, element.place == .ground, let point, callOver(to: point, in: world) {
            focused = nil
            ripple(at: point)
            return
        }
        let again = lastNamed.map { $0.id == element.id && Date().timeIntervalSince($0.at) < 8 } ?? false
        lastNamed = (element.id, Date())
        touched(element, at: point, in: world)
        if awake, !element.isBackdrop { world.glitter(element.id) }
        // 草地、树这些不是主角的：镜头不动，手指旁边冒出小画笔，点它才进画板
        if !awake, !hero {
            focused = nil
            // 没涂的地面：小画笔照旧，小动物也走过去
            if element.isBackdrop, element.place == .ground, let point { callOver(to: point, in: world) }
            showPen(for: element, at: point ?? world.circle(around: element.id)?.center ?? CGPoint(x: world.viewSize.width / 2, y: world.viewSize.height / 2), again: again)
            return
        }
        // 没涂过的主角：再点一下马上进画板
        if !awake, let focused, focused.id == element.id, Date().timeIntervalSince(focused.at) < 4 {
            name(element, again: true)
            open(element)
            return
        }
        focused = (element.id, Date())
        if awake, element.kind == .actor { actorTaps += 1 }
        let isAsked = awake && actorTaps % 6 == 2 && askCan(element, in: world)
        if !isAsked { name(element, color: awake ? saved?.mainColor : nil, again: again) }
        if let word = element.word { book.heard(word, in: "tap") }
        sound.tone(880, 0.1, volume: 0.1)
        if !isAsked, !(awake && showsAct(element, in: world)) { world.greet(element.id) }
        // 涂好的留在原地招呼她，镜头不动；旁边冒出小画笔，想换颜色就点它
        // 正问着「它会不会」时镜头要凑过去，小画笔不冒
        if isAsked { return }
        if awake {
            showPen(for: element, at: beside(element, point), says: false)
            wardrobe.tapped(element)
        } else {
            world.focus(on: element, close: false)
        }
        // 还没涂过的：念完名字停一下，自己进画板
        if !awake { openSoon(element) }
    }

    /// 它朝她点的地方走到了头：「我来啦！」
    func cameClose(_ id: String) {
        guard may(.ask), let world, let element = world.pack.element(id), let here = TalkContent.bundled?.here.filled(["zh": element.chinese]) else { return }
        say(here.en, chinese: here.zh, told: here.told, waits: false, as: .role(id), interrupts: false)
    }

    /// 点了空地：最近的小动物走过去。台上有别的事、没有谁过得去就返回 false。
    @discardableResult
    private func callOver(to point: CGPoint, in world: World3D) -> Bool {
        guard may(.ask), let seen = world.sight(at: point) else { return false }
        let at = world.eye + world.way(through: point) * seen.far
        // 过不去的（河对岸）：走到头了说一句，不让她觉得白点了
        return PlayScene.call(to: SIMD2(at.x, at.z), in: world, short: { [weak self] in self?.cameClose($0) }) != nil
    }

    private var actorTaps = 0
    private var lastAct: String?

    /// 每点三次涂好的小动物，有一次它做个动作，自己说在做什么："Jump!" 听熟了就说 "I'm jumping!"。
    /// 不开麦克风的孩子也能在玩里把动作词听熟，之后才拿来问（Ladder.acts）。一次只带一个新的。
    private func showsAct(_ element: WorldPack.Element, in world: World3D) -> Bool {
        guard element.kind == .actor, voiceOn, actorTaps % 3 == 2, let command = nextAct(for: element, in: world), PlayScene.show(command, by: element.id, in: world) else { return false }
        lastAct = command.id
        let line = command.telling(heard: book.words[command.key]?.heard ?? 0)
        say(line.en, symbols: ["heart.fill"], word: command.key, chinese: line.zh, told: line.told(by: element.chinese), waits: false,
            as: .role(element.id), interrupts: false)
        book.heard(command.key, in: "tap")
        return true
    }

    private func nextAct(for element: WorldPack.Element, in world: World3D) -> Command? {
        let ways = world.pack.elements.filter { $0.kind == .actor && awakeIDs.contains($0.id) }.map(\.behavior)
        let all = (TalkContent.bundled?.commands ?? []).filter { c in c.doing != nil && ways.contains { c.fits($0) } }
        let heard = Dictionary(uniqueKeysWithValues: all.map { ($0.id, book.words[$0.key]?.heard ?? 0) })
        return TalkPlan.next(for: element.behavior, open: TalkPlan.open(all, turns: heard, enough: Ladder.familiar), turns: heard, last: lastAct)
    }

    // MARK: 它会不会（CanPlan.swift）

    /// 正在问的那一次。
    private final class CanAsk {
        let id: String
        let role: Role
        let go: TalkCue
        /// 她又点了它一下：不等了，马上做。
        var isHurried = false
        /// 镜头凑过来之前在哪，问完回到那里。没动过镜头就是 nil。
        var back: CameraPose?
        /// 被走过来的挡住了多久（秒）；为这个换过几次角度。
        var covered = 0.0
        var turns = 0
        weak var world: World3D?
        var task: Task<Void, Never>?
        init(id: String, role: Role, go: TalkCue, world: World3D) {
            self.world = world
            self.id = id
            self.role = role
            self.go = go
        }
    }

    private var canAsk: CanAsk?
    var isAskingCan: Bool { canAsk != nil }
    /// 问完等着把镜头放回去：去哪、谁在等。
    private var comingBack: (to: CameraPose, task: Task<Void, Never>)?
    private var canRound = 0
    private var lastCan: String?

    /// 问一句 "Can it fly?"，停两三秒，再做给她看。她说、点、不理都一样。没有可问的、它正忙着就返回 false，照平常念名字。
    func askCan(_ element: WorldPack.Element, in world: World3D) -> Bool {
        guard voiceOn, may(.ask), let noun = element.word, let can = element.can,
              let plan = CanPlan.next(can: can, cannot: element.cannot ?? [], behavior: element.behavior, commands: Command.all, round: canRound, last: lastCan,
                                      heard: { book.words[$0.key]?.heard ?? 0 }),
              let actor = world.actors[element.id], let (role, go) = PlayScene.poise(element.id, in: world) else { return false }
        stopCanAsk()
        canRound += 1
        lastCan = plan.command.id
        let now = CanAsk(id: element.id, role: role, go: go, world: world), face = picture(of: element.id)
        canAsk = now
        // 点的是正飞着的小鸟：先飞下来停好再问
        let isFlying = actor.medium == .air && !actor.isPerched
        // 别的都站住，不从镜头前走过
        world.isHushed = true
        // 凑近看它。她正按着屏幕，镜头就不动
        if !world.isHeld {
            now.back = comingBack?.to ?? world.destination
            world.relay.hands = false
            world.lookAtWisher(element.id, at: isFlying ? actor.home : nil)
        }
        comingBack?.task.cancel()
        comingBack = nil
        now.task = Task { [weak self, weak world] in
            guard let self else { return }
            if !plan.usesName {
                self.say("What is it?", symbols: ["questionmark"], picture: face)
                guard await self.pause(now, 1.2, in: world) else { return }
                self.say("\(Voice.itIs(noun))!", picture: face, word: noun, chinese: element.chinese, waits: false, interrupts: false)
                guard await self.pause(now, 0.3, in: world) else { return }
            } else if isFlying {
                self.say("\(Voice.itIs(noun))!", picture: face, word: noun, chinese: element.chinese, waits: false)
            }
            if isFlying { guard await self.landed(now, in: world) else { return } }
            self.say(plan.question(noun), symbols: ["questionmark"], picture: face, word: plan.command.key, chinese: plan.questionChinese(element.chinese), waits: false,
                     interrupts: plan.usesName)
            self.book.heard(plan.command.key, in: "ask")
            guard await self.pause(now, CanPlan.pause, in: world) else { return }
            self.say(plan.answer, symbols: ["heart.fill"], picture: face, word: plan.shown.key, chinese: plan.answerChinese, waits: false, interrupts: false)
            if plan.shown.id != plan.command.id { self.book.heard(plan.shown.key, in: "ask") }
            guard self.act(plan.shown, now, in: world) else { return self.stopCanAsk() }
            // 做完、说完才算问完，中间别的先不来
            for _ in 0..<100 where !now.role.isGone {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }
            guard self.canAsk === now else { return }
            self.canAsk = nil
            now.world?.isHushed = false
            self.comeBack(from: now)
        }
        return true
    }

    /// 做给她看，镜头跟到看得见整段路。
    private func act(_ command: Command, _ now: CanAsk, in world: World3D?) -> Bool {
        guard let world, let actor = world.actors[now.id] else { return false }
        // 先算好去哪，镜头再过去：镜头一转，左右就变了
        let places = command.move.places(for: actor, in: world)
        now.role.then(command.move.steps(for: actor, in: world))
        if isLookingOn(now, in: world) { world.watch(now.id, over: places) }
        if DemoLog.on { DemoLog.step("\(now.id) 做 \(command.id)，镜头离它 \(String(format: "%.1f", world.destination.distance)) 米") }
        now.go.isGiven = true
        return true
    }

    /// 镜头是我们拿过来的，她后来也没自己动过。
    private func isLookingOn(_ now: CanAsk, in world: World3D) -> Bool { now.back != nil && !world.relay.hands && !world.isHeld }

    /// 镜头回到问之前的地方。isNow：马上回（要进画板了，画完才回得到原来的画面）；
    /// 不然等她手上的事完了再回：小画笔亮着、画板开着时不动。她自己动过镜头就不回了。
    private func comeBack(from now: CanAsk, isNow: Bool = false) {
        guard let back = now.back, let world, isLookingOn(now, in: world) else { return }
        let wait = Turns.Busy.stage.union(.hands).union([.relay, .asking])
        if isNow, Turns.Busy.stage.isDisjoint(with: busy) { return world.goBack(to: back) }
        comingBack?.task.cancel()
        comingBack = (back, Task { [weak self, weak world] in
            repeat {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, let world, self.world === world, !world.relay.hands else {
                    if !Task.isCancelled { self?.comingBack = nil }
                    return
                }
                if wait.isDisjoint(with: self.busy) {
                    self.comingBack = nil
                    world.goBack(to: back)
                    return
                }
            } while true
        })
    }

    /// 等它飞下来停好，最多等八秒。
    private func landed(_ now: CanAsk, in world: World3D?) async -> Bool {
        for _ in 0..<80 {
            if now.role.actor.isPerched { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isGoingOn(now, in: world) else { return false }
        }
        return await pause(now, 0.2, in: world)
    }

    /// 还在问着。她去做别的了、它被叫走了就收场，返回 false。
    private func isGoingOn(_ now: CanAsk, in world: World3D?) -> Bool {
        guard !Task.isCancelled, canAsk === now else { return false }
        guard let world, self.world === world, !now.role.isGone, !mustStop(.asking) else {
            stopCanAsk()
            return false
        }
        return true
    }

    /// 演着小故事的不能叫它站住，它走到前面挡着了，就换个角度看；一次问话最多换两回，镜头不乱晃。
    private func keepInSight(_ now: CanAsk, in world: World3D) {
        now.covered = world.isCovered(now.id) ? now.covered + 0.1 : 0
        guard now.covered > 0.35, now.turns < 2, now.role.actor.medium != .air || now.role.actor.isPerched, isLookingOn(now, in: world) else { return }
        now.covered = 0
        now.turns += 1
        world.lookAtWisher(now.id)
    }

    /// 等话说完，再停几秒。她去做别的了、它被叫走了就收场，返回 false。
    private func pause(_ now: CanAsk, _ seconds: Double, in world: World3D?) async -> Bool {
        var calm = 0.0
        while true {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isGoingOn(now, in: world) else { return false }
            if let world { keepInSight(now, in: world) }
            if voice.isBusy { continue }
            calm += 0.1
            if calm >= seconds || now.isHurried { return true }
        }
    }

    /// 要演别的了：不问了，镜头先回到凑近看之前的地方。
    func stopAskingCan() {
        stopCanAsk(isLeaving: true)
        guard let one = comingBack else { return }
        one.task.cancel()
        comingBack = nil
        if let world, !world.relay.hands, !world.isHeld { world.goBack(to: one.to) }
    }

    private func stopCanAsk(isLeaving: Bool = false) {
        guard let now = canAsk else { return }
        canAsk = nil
        now.task?.cancel()
        now.role.dismiss()
        now.world?.isHushed = false
        comeBack(from: now, isNow: isLeaving)
    }

    // MARK: 涂色时陪聊（PaintChat.swift）

    private var chat: PaintChat?
    private var chatTimer: Task<Void, Never>?
    /// 记到第几步了；撤销以后步数会变少。
    private var chatSteps = 0
    /// 正说着陪聊的那句。
    private var isChatting = false
    /// 两句隔多久，换一张画也接着用。
    private var chatWait = PaintChat.gap

    private func startChat(_ element: WorldPack.Element, _ engine: PaperEngine) {
        chatTimer?.cancel()
        chat = nil
        isChatting = false
        guard paintTalk, voiceOn, !Demo.isOn || Demo.screen == "animals", let parts = element.body else { return }
        chat = PaintChat(parts: parts, now: ProcessInfo.processInfo.systemUptime, wait: chatWait)
        chatSteps = engine.log.count
        chatTimer = Task { [weak self, weak engine] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, let engine, self.board?.engine === engine else { return }
                self.chatOn(engine)
            }
        }
    }

    /// 她涂完了一下。
    private func chatPainted(_ engine: PaperEngine) {
        guard chat != nil else { return }
        if isChatting { chatEnded(isSkipped: true) }
        let isNew = engine.log.count > chatSteps
        chatSteps = engine.log.count
        guard isNew, let step = engine.log.last, step.tool != Tool.eraser.rawValue, step.color != Paper.white || step.tool == Tool.magic.rawValue,
              let point = step.points.first?.at, let region = engine.sheet.region(at: point) else {
            chat?.forget()
            return
        }
        chat?.painted(region, tint: step.tool == Tool.magic.rawValue ? nil : tint(step.color), at: ProcessInfo.processInfo.systemUptime)
    }

    private func chatOn(_ engine: PaperEngine) {
        if isChatting {
            if engine.isDrawing { chatEnded(isSkipped: true) } else if !voice.isBusy { chatEnded(isSkipped: false) }
        }
        guard paintTalk, !resting, !showParent else { return }
        let fills = Dictionary(uniqueKeysWithValues: engine.fills.compactMap { key, hex in Int(key).flatMap { n in tint(hex).map { (n, $0) } } })
        guard let line = chat?.next(now: ProcessInfo.processInfo.systemUptime, isDrawing: engine.isDrawing, isTalking: voice.isBusy, fills: fills,
                                    times: { book.words[$0]?.heard ?? 0 }) else { return }
        say(line.en, symbols: ["paintbrush.pointed.fill"], word: line.heard.first, chinese: line.zh, waits: false, interrupts: false)
        for one in line.heard { book.heard(one, in: "chat") }
        isChatting = true
    }

    private func chatEnded(isSkipped: Bool) {
        isChatting = false
        if isSkipped { chat?.skipped() } else { chat?.listened() }
        chatWait = chat?.wait ?? chatWait
    }

    private func tint(_ hex: String) -> PaintChat.Tint? {
        guard let en = Voice.english(hex), let zh = PaintColor.find(hex)?.spokenName else { return nil }
        return PaintChat.Tint(en: en, zh: zh)
    }

    /// 点到东西了：小的亮一圈、弹一下；草地、河水这些大块的，在手指那里荡开一圈光。
    /// 演着的时候点了还没涂的：四秒里又点它一下，就是想涂它。
    private func wantsToPaint(_ element: WorldPack.Element) -> Bool {
        guard !element.isBackdrop, !awakeIDs.contains(element.id) else { return false }
        let isAgain = focused.map { $0.id == element.id && Date().timeIntervalSince($0.at) < 4 } ?? false
        focused = (element.id, Date())
        return isAgain
    }

    private func touched(_ element: WorldPack.Element, at point: CGPoint?, in world: World3D) {
        if !element.isBackdrop { light(element, in: world) } else if let point { ripple(at: point) }
    }

    private func ripple(at point: CGPoint) {
        let now = Ripple(point: point)
        ripple = now
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Ripple.seconds + 0.05) * 1_000_000_000))
            guard let self, self.ripple?.id == now.id else { return }
            self.ripple = nil
        }
    }

    /// 刚活过来的那个变出一颗星星，飞进右上角的计数。
    private func sendStar(from id: String, in world: World3D) {
        guard !UIAccessibility.isReduceMotionEnabled, let to = starSpot, let from = world.circle(around: id)?.center else { return }
        // 它在画面外面时，从边上飞出来
        let size = world.viewSize
        let now = Star(from: CGPoint(x: min(max(from.x, 40), max(size.width - 40, 40)), y: min(max(from.y, 40), max(size.height - 40, 40))), to: to)
        star = now
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((StarFlight.seconds + 0.3) * 1_000_000_000))
            guard let self, self.star?.id == now.id else { return }
            self.star = nil
        }
    }

    /// 马上看得出点中了谁：一圈金光，东西自己弹一下。
    private func light(_ element: WorldPack.Element, in world: World3D) {
        let now = Lit(element: element.id)
        lit = now
        world.pop(element.id)
        // 淡完就拿掉，不然它会一直占着每帧刷新
        litTimer?.cancel()
        litTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Lit.seconds + 0.1) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.lit?.id == now.id else { return }
            self.lit = nil
        }
    }

    /// 主角以外的东西：镜头不动，在手指点的地方冒出小画笔，念出名字，4 秒后自己收起。
    private func showPen(for element: WorldPack.Element, at point: CGPoint, says: Bool = true, again: Bool = false) {
        let pen = Pen(element: element, point: point)
        self.pen = pen
        if says {
            name(element, again: again)
            if let word = element.word { book.heard(word, in: "tap") }
            sound.tone(880, 0.1, volume: 0.1)
        }
        penTimer = Task { [weak self] in
            let isDone = self?.awakeIDs.contains(element.id) == true
            try? await Task.sleep(nanoseconds: UInt64((isDone ? Pen.longer : Pen.seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.pen?.id == pen.id else { return }
            withAnimation(.easeIn(duration: 0.25)) { self.pen = nil }
        }
    }

    /// 小画笔放在东西的右上角，不挡住它的脸。
    private func beside(_ element: WorldPack.Element, _ point: CGPoint?) -> CGPoint {
        let at = point ?? CGPoint(x: 0, y: 0)
        guard let circle = world?.circle(around: element.id), !element.isBackdrop else { return at }
        let far = min(circle.radius, 160) * 0.75 + 44
        return CGPoint(x: circle.center.x + far, y: circle.center.y - far)
    }

    func hidePen() {
        penTimer?.cancel()
        guard pen != nil else { return }
        withAnimation(Ease.quick) { pen = nil }
    }

    /// 点了小画笔：进这块背景的画板。
    func usePen() {
        guard let pen else { return }
        hidePen()
        open(pen.element, at: pen.point)
    }

    /// 长按这个能不能进画板。
    func canRepaint(_ entity: Entity) -> Bool {
        // 小任务随时能放下；守护者挑战时不行，手指按久了不该打断它
        board == nil && quest?.kind != .challenge && !awakening && !isDelivering && (world?.element(for: entity) != nil || kids.canPaint(entity))
    }

    /// 长按 1 秒：接着上次的画重新画（SPEC 5.4）。
    func longPressed(_ entity: Entity) {
        if canRepaint(entity), kids.canPaint(entity) {
            sound.tone(660, 0.12, volume: 0.1)
            if quest != nil { leaveQuest() }
            return paintKid()
        }
        guard canRepaint(entity), let world, let element = world.element(for: entity) else { return }
        if quest != nil { leaveQuest() }
        sound.tone(660, 0.12, volume: 0.1)
        open(element)
    }

    // MARK: 画板

    /// wish：是许愿想换颜色的那只，第一笔落下之前先把旧样子收起来。
    /// point：点的是哪里，画板从那里长出来；没给就从它身上。
    func open(_ element: WorldPack.Element, for wish: Wish? = nil, at point: CGPoint? = nil) {
        cancelOpening()
        focused = nil
        hidePen()
        dropBrush()
        guard board == nil, quest?.kind != .challenge, !isDelivering, let world, let sheet = world.pack.sheet(for: element) else { return }
        makeWay(for: wish)
        boardLeaps = false
        let pack = world.pack
        aimBoard(at: element.id, or: point)
        world.focus(on: element, close: true)
        let engine = store.open(world: pack.id, element: element.id, sheet: sheet)
        engine.stayInside = stayInside
        var toKeep = wish
        hasEdited = false
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            if !self.hasEdited { self.wardrobe.edited(element) }
            self.hasEdited = true
            self.voice.cancelLater()
            if let wish = toKeep {
                toKeep = nil
                self.wishes.keep(for: wish)
            }
            self.store.save(world: pack.id, element: element.id, engine: engine)
            self.chatPainted(engine)
        }
        if let word = element.word { book.heard(word, in: "paint") }
        if let entity = world.model(of: element.id) { world.preview.show(entity, engine: engine, coat: world.furLines(of: element.id)) }
        withAnimation(Ease.page) { board = Board(element: element, engine: engine, wish: wish) }
        startChat(element, engine)
    }

    private func aimBoard(at id: String, or point: CGPoint? = nil) {
        guard let world else { return }
        boardSpot = (point ?? world.circle(around: id)?.center).map { UnitPoint($0, in: world.viewSize) } ?? .center
    }

    /// 这次打开画板以后动过笔。
    private var hasEdited = false

    /// 不画了，回到世界。画过的都已经自动存了；画过一点就先换上贴图。
    func closeBoard() {
        if let board, let world, let element = board.element {
            let id = element.id, engine = board.engine
            // 擦干净了：变回原来的样子，存下的贴图也换掉。本来就没有贴图的不用换
            let cleared = engine.isBlank && (engine.sheet.base != nil ? store.art(world: world.pack.id, element: id) != nil
                                                                      : hasEdited && store.texture(world: world.pack.id, element: id) != nil)
            if !engine.isBlank || cleared, let image = engine.textureImage() {
                world.showDraft(id, with: image)
                // 贴图也存下：没点「画好了」就退出的，下次打开 App 也是现在的样子。活过来的还是活的
                if hasEdited || cleared {
                    let isAwake = store.art(world: world.pack.id, element: id)?.isAwake == true
                    store.save(world: world.pack.id, element: id, engine: engine, awake: isAwake ? true : nil, texture: image)
                }
            }
        }
        if board?.element != nil { world?.leaveBoard() }
        if let board, let gift = board.gift { days.paused(gift, engine: board.engine) }
        if let board, board.isKid { kids.paused(board.engine) }
        if let board, let paint = board.island { island?.painted(paint, engine: board.engine) }
        let wasForWish = board?.wish != nil
        withAnimation(Ease.page) { board = nil }
        // 没画完：它还在那儿等着，画过的留着下次接着画
        if wasForWish, wish != nil {
            world?.wishes.keepWaiting()
            withAnimation(Ease.pop) { wishShown = true }
        }
    }

    /// 画好了：存起来，回到世界活过来。
    func finishBoard() {
        if let board, let paint = board.island {
            sparkles = UUID()
            withAnimation(Ease.page) { self.board = nil }
            island?.painted(paint, engine: board.engine)
            return
        }
        guard let board, let world else { return }
        if board.isKid {
            sparkles = UUID()
            withAnimation(Ease.page) { self.board = nil }
            return kids.finished(board.engine)
        }
        guard let element = board.element else {
            if let crop = board.crop {
                sparkles = UUID()
                withAnimation(Ease.page) { self.board = nil }
                return gardener.painted(crop, engine: board.engine)
            }
            if let drawn = board.drawn {
                sparkles = UUID()
                withAnimation(Ease.page) { self.board = nil }
                return draws.painted(drawn, engine: board.engine)
            }
            return board.gift == nil ? serve(board) : unwrap(board)
        }
        guard !boardLeaps else { return }      // 正在收画板，又点了一下
        let engine = board.engine
        guard let image = engine.textureImage() else { return }
        let old = store.texture(world: world.pack.id, element: element.id)
        let first = engine.log.first?.points.first?.at
        store.save(world: world.pack.id, element: element.id, engine: engine, awake: true, texture: image)
        // 角色：画板一收起就已经是她的颜色（环境元素的颜色等一下从第一笔处晕开）
        if element.kind == .actor { world.paint(element.id, with: image) }
        wardrobe.painted(element, image: image, color: engine.mainColor(), isNew: hasEdited)
        var page: LeapShow.Page?
        if element.kind == .actor, !UIAccessibility.isReduceMotionEnabled, let frame = paperFrame {
            page = LeapShow.Page(frame: frame, drawing: image, image: engine.emptyPage())
        }
        if page == nil {
            // 0–0.4 秒：画板化成光点
            sparkles = UUID()
            withAnimation(Ease.page) { self.board = nil }
        } else {
            boardLeaps = true
            worldRest?.cancel()
        }
        if !sound.has("awaken") { sound.fanfare() }      // 有录好的声音时，由接力在活过来那一刻放
        awakening = true
        awakenings += 1
        let turn = awakenings
        // 念她涂的颜色：到时候念，跳过时马上念，只念一次
        sayAwake = { [weak self, weak world] in
            guard let self, let world, self.world === world else { return }
            self.name(element, color: engine.mainColor(), waits: false)
            self.buddy.happened("她刚把\(element.chinese)涂成\(BuddyWire.colorName(engine.mainColor()))")
            if let word = element.word { self.book.heard(word, in: "wake") }
        }
        if let page {
            world.onTakeOff = { [weak self, weak world] in
                guard let self, self.world === world, self.awakenings == turn else { return }
                self.sound.tone(420, 0.35, volume: 0.14, slide: 520)
                self.nameAwake()      // 跳在半空时念出她涂的颜色
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000)      // 先让画板知道这次是淡掉
                guard let self else { return }
                let ritual = Task { await world.awaken(element.id, image: image, old: old, from: first, page: page) }
                // 等底下的纸和它都画出来了，画板才淡掉，中间不露空白
                for _ in 0..<100 {
                    try? await Task.sleep(nanoseconds: 10_000_000)
                    if world.isLeapReady { break }
                }
                withAnimation(.easeOut(duration: 0.3)) { self.board = nil }
                world.startLeap()
                await ritual.value
                self.boardLeaps = false
                guard self.awakenings == turn else { return }
                self.nameAwake()
                self.endAwakening()
            }
            return
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            if element.kind == .actor { world.ceremonyView(element.id) } else { world.focus(on: element, close: false) }
            let ritual = Task { await world.awaken(element.id, image: image, old: old, from: first) }
            // 0.4–1.6 秒浮起、眨眼；这时念出她涂的颜色
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if let self, self.awakenings == turn { self.nameAwake() }
            await ritual.value
            guard let self, self.awakenings == turn else { return }
            self.endAwakening()
        }
    }

    /// 第几次唤醒；这一次的名字还没念就在这里。
    private var awakenings = 0
    private var sayAwake: (() -> Void)?

    private func nameAwake() {
        let say = sayAwake
        sayAwake = nil
        say?()
    }

    /// 点一下跳过唤醒仪式（名字照样念）。
    func skipAwakening() {
        // 画板刚收起、仪式还没开始的那一下不算，不然跳过了又从头演
        guard awakening, world?.isAwakening == true else { return }
        world?.settleAwakening()
        nameAwake()
        endAwakening()
    }

    private func endAwakening() {
        guard awakening, let world else { return }
        awakening = false
        let before = awakeIDs
        updateCreated()
        if let new = awakeIDs.subtracting(before).first { sendStar(from: new, in: world) }
        refreshDoor()
        world.refreshRainbow(colors: colorsUsed(in: world.pack))
        // 去涂别的时愿望已经放下了，所以这里涂好的就是许愿的那只
        if let wish, wish.kind == .color { thankForColor(wish) }
    }

    // MARK: 小动物许愿

    /// 乌云来了到吃完。
    var isDelivering: Bool { world?.wishes.isDelivering ?? false }

    /// 3D 世界那边走到哪一步了。
    private func heard(_ event: WishScene.Event, in world: World3D) {
        switch event {
        case .ready:
            guard !Demo.isOn else { return }
            offerWish()
        case .asks:
            guard let wish else { return }
            sound.play(wish.who, volume: 0.6)
            let whole = canSayWhole(wish), newFrame = wish.frame.map { !Ladder.knowsFrame($0, book: book) } ?? false
            say(wish.asking(knows: whole, newFrame: newFrame), as: wish.who, symbols: wish.symbols, picture: wishPicture)
            if whole, let frame = wish.frame { book.heard(frame, in: "wish") }
            if let key = wish.key { book.heard(key, in: "wish") }
            withAnimation(Ease.pop) { wishShown = true }
        case .ignored, .over:
            clearWish()
        case .bounce:
            sound.tone(520, 0.12, volume: 0.12)
        case .bite:
            sound.tone(210, 0.07, volume: 0.22, slide: 120)
        case .landed:
            guard let wish else { return }
            let color = wishColor
            if let word = wish.word {
                say(Voice.describe(word: word, color: color), picture: wishPicture, word: word,
                    chinese: Voice.describeChinese(name: Food.find(word)?.zh ?? word, color: color), waits: false)
                book.heard(word, in: "paint")
            } else {
                say("Wow!", symbols: ["sparkles"], picture: wishPicture)
            }
        case .thanks:
            guard let wish else { return }
            sound.play(wish.who, volume: 0.5)
            say(wish.thanks, as: wish.who, symbols: ["heart.fill"])
        }
    }

    /// 小动物说许愿的那几句。
    private func say(_ line: Wish.Line, as who: String, symbols: [String], picture: UIImage? = nil) {
        say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
            told: pack?.element(who).map { line.told(by: $0.chinese) }, as: .role(who))
    }

    /// 说整句还是只说那个词。
    private func canSayWhole(_ wish: Wish) -> Bool {
        guard let pack, let frame = wish.frame else { return true }
        return Ladder.canHearSentence(with: wish.key.map { [$0] } ?? [], frame: frame, in: pack, book: book)
    }

    /// 有没有能许愿的小动物。主角涂好几个以后才有。
    private var hasWishers: Bool {
        guard let world, let pack else { return false }
        return !world.wishes.walkers.isEmpty && pack.heroIDs.filter(awakeIDs.contains).count >= min(4, pack.heroIDs.count)
    }

    /// 许一个愿：上次没实现的接着许。only 是录像时指定哪一只。主角涂好几个以后才开始，刚来时先涂色。
    @discardableResult
    func offerWish(only one: String? = nil) -> Bool {
        guard may(.wish), hasWishers, let world, let pack else { return false }
        let walkers = world.wishes.walkers.filter { one == nil || $0 == one }
        var next = wishes.pending(in: pack.id).flatMap { walkers.contains($0.who) ? $0 : nil }
        if next == nil {
            next = Wish.next(in: pack.id, words: pack.coreWords, walkers: walkers, past: wishes.all(in: pack.id), rested: { book.rested($0) }) {
                Voice.english(store.art(world: pack.id, element: $0)?.mainColor)
            }
            if let next { wishes.add(next) }
        }
        guard let next else { return false }
        wishPicture = next.kind == .food ? next.word.flatMap { Food.find($0) }.flatMap { Food.sheet($0)?.art.lines }.map { UIImage(cgImage: $0) } : nil
        wish = next
        world.wishes.begin(next.who)
        return true
    }

    /// 点了泡泡或者它自己：去画。
    func acceptWish() {
        guard wishShown, let wish, let world, board == nil else { return }
        // 刚点过别的、正等着自己进画板的，不进了
        cancelOpening()
        focused = nil
        hidePen()
        voice.cancelLater()
        if wish.kind == .color {
            guard let element = world.pack.element(wish.who) else { return }
            open(element, for: wish)
            guard board != nil else { return }
        } else {
            guard let sheet = Food.sheet(wish.word.flatMap { Food.find($0) }) else { return }
            makeWay(for: wish)
            let engine = wishes.open(wish, sheet: sheet)
            engine.stayInside = stayInside
            engine.onEdit = { [weak self, weak engine] in
                guard let self, let engine else { return }
                self.wishes.save(wish, engine: engine)
            }
            aimBoard(at: wish.who)
            // 左上角的小预览：白纸上还没画，先空着
            if !sheet.brushOnly, let toy = Toy.make(engine, size: 1, isLush: world.lush != nil) {
                world.lush?.adopt(toy)
                world.preview.show(toy, engine: engine, ink: world.lush == nil ? nil : Toy.warm)
            }
            withAnimation(Ease.page) { board = Board(element: nil, engine: engine, wish: wish) }
        }
        world.wishes.startPainting()
        withAnimation(Ease.fade) { wishShown = false }
    }

    /// 吃的画好了：存起来，交给乌云。
    private func serve(_ board: Board) {
        let engine = board.engine
        guard let world, let wish = board.wish, let actor = world.actors[wish.who], let image = engine.textureImage(scale: 1),
              let toy = Toy.make(engine, size: min(max(actor.size * 0.85, 0.4), 0.7), isLush: world.lush != nil) else { return closeBoard() }
        wishes.save(wish, engine: engine, done: true)
        wishes.grant(wish)
        wishColor = engine.mainColor()
        sparkles = UUID()
        withAnimation(Ease.page) { self.board = nil }
        world.wishes.deliver(toy, colors: WashInk.colors(of: image))
    }

    /// 换好颜色了。涂成什么颜色都谢谢她。
    private func thankForColor(_ wish: Wish) {
        wishes.grant(wish)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, self.wish?.id == wish.id else { return }
            self.say(wish.thanks, as: wish.who, symbols: ["heart.fill"])
            self.world?.greet(wish.who)
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard self.wish?.id == wish.id else { return }
            self.world?.wishes.end()
            self.clearWish()
        }
    }

    // MARK: 小人（Kid/）

    /// 给小人涂色、挑发型和衣服。
    func paintKid() {
        guard board == nil, quest == nil, !awakening, !isDelivering, let world, let engine = kids.paper() else { return }
        makeWay()
        kids.preview(engine)
        boardSpot = kids.place2D.map { UnitPoint($0, in: world.viewSize) } ?? .center
        withAnimation(Ease.page) { board = Board(element: nil, engine: engine, isKid: true) }
    }

    /// 画板上换了一种发型或者一套衣服：纸换成新的，画板不关。
    func changeKid(_ engine: PaperEngine) {
        guard board?.isKid == true else { return }
        board = Board(element: nil, engine: engine, isKid: true)
    }

    // MARK: 每天的惊喜（Days/）

    /// 点了门口的惊喜：去画。
    func paint(_ gift: DayGift) {
        guard board == nil, let world, let engine = days.paper(for: gift) else { return }
        makeWay()
        engine.stayInside = stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.voice.cancelLater()
            self.days.store.save(gift, engine: engine)
        }
        if let toy = Toy.make(engine, size: 1, isLush: world.lush != nil) {
            world.lush?.adoptFriend(toy)
            world.preview.show(toy, engine: engine, ink: world.lush == nil ? nil : Toy.warm)
        }
        boardSpot = days.place(of: gift).map { UnitPoint($0, in: world.viewSize) } ?? .center
        withAnimation(Ease.page) { board = Board(element: nil, engine: engine, gift: gift) }
    }

    /// 挑好了种什么：去画。
    func plant(_ crop: Crop) {
        guard board == nil, let world, let engine = gardener.paper(for: crop) else { return }
        makeWay()
        engine.stayInside = stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.voice.cancelLater()
            self.gardener.store.save(crop, engine: engine)
        }
        if let toy = Toy.make(engine, size: 1, isLush: world.lush != nil) {
            world.lush?.adoptFriend(toy)
            world.preview.show(toy, engine: engine, ink: world.lush == nil ? nil : Toy.warm)
        }
        boardSpot = gardener.bedPoint.map { UnitPoint($0, in: world.viewSize) } ?? .center
        withAnimation(Ease.page) { board = Board(element: nil, engine: engine, crop: crop) }
    }

    /// 拿一张白纸，想画什么就画什么。上次没画完的接着画。
    func drawAnything() {
        guard board == nil, quest == nil, !awakening, !isDelivering, let world, draws.canDraw else { return }
        let one = draws.store.draft(in: world.pack.id)
        guard let engine = draws.paper(for: one) else { return }
        makeWay()
        engine.stayInside = stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.voice.cancelLater()
            self.draws.store.save(one, engine: engine)
        }
        boardSpot = UnitPoint(x: 0.86, y: 0.9)
        withAnimation(Ease.page) { board = Board(element: nil, engine: engine, drawn: one) }
    }

    /// 画好了：画板化成光点，回到门口打开它。
    private func unwrap(_ board: Board) {
        guard let gift = board.gift else { return closeBoard() }
        sparkles = UUID()
        withAnimation(Ease.page) { self.board = nil }
        days.painted(gift, engine: board.engine)
    }

    /// 孩子去做别的了：这个愿先放着，过一会儿它再来说。
    private func dropWish() {
        guard wish != nil else { return }
        // 镜头听孩子的，不替她飞回全景
        world?.relay.hands = true
        world?.wishes.end(rest: WishScene.ignoredGap)
        clearWish()
    }

    private func clearWish() {
        withAnimation(Ease.fade) { wishShown = false }
        wish = nil
        wishColor = nil
        wishPicture = nil
    }

    /// 数一数这个世界里哪些活过来了。
    func updateCreated() {
        guard let pack, !pack.elements.isEmpty else { return }
        let awake = pack.elements.map(\.id).filter { store.art(world: pack.id, element: $0)?.isAwake == true }
        withAnimation(.easeOut(duration: 0.8)) {
            awakeIDs = Set(awake)
            created = Double(awake.count) / Double(pack.elements.count)
        }
    }

    /// 在这个世界里画过东西没有。
    func hasArt(in world: String) -> Bool {
        FileManager.default.fileExists(atPath: store.root.appendingPathComponent(world).path)
    }

    /// 孩子在这个世界里用过的颜色，按第一次用的先后（填色 + 每笔的颜色），白色和橡皮不算。
    func colorsUsed(in pack: WorldPack) -> [String] {
        var seen = Set<String>(), order: [String] = []
        let arts = pack.elements.compactMap { store.art(world: pack.id, element: $0.id) }.sorted { $0.updated < $1.updated }
        for art in arts {
            for step in art.log where step.tool != Tool.eraser.rawValue && step.color != Paper.white {
                if seen.insert(step.color).inserted { order.append(step.color) }
            }
        }
        return order
    }

    // MARK: 语言任务（SPEC 5.5）

    /// 隔一会儿出一个小任务：某个角色「问」一句，她可以理会也可以不理。
    private func scheduleTask() {
        taskTimer?.cancel()
        guard !Demo.isOn else { return }
        taskTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64.random(in: 60...90) * 1_000_000_000)
                // 正在涂色、许愿：等她忙完就问。不能又等一分多钟，不然许愿一个接一个，小任务永远插不进来
                while !Task.isCancelled, self?.may(.task) == false {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                guard !Task.isCancelled, let self else { return }
                self.offerTask()
            }
        }
    }

    // MARK: 轮到谁（Turns.swift）

    /// 现在哪些事占着。谁能来、谁要让，都按这个算，别处不再另写一套条件。
    var busy: Turns.Busy {
        var now: Turns.Busy = []
        func add(_ one: Turns.Busy, _ isOn: Bool) { if isOn { now.insert(one) } }
        add(.covered, !worldVisible || showUniverse || showCreations || showParent || resting)
        add(.passage, passage != nil || isDoorMoment)
        add(.board, board != nil)
        add(.awakening, awakening || world?.isAwakening == true)
        add(.quest, quest != nil)
        add(.talk, talking)
        add(.wish, wish != nil || world?.wishes.isActive == true)
        add(.day, days.isBusy)
        add(.kid, kids.isBusy)
        add(.dayNext, days.isNext)
        add(.bedtime, days.isWindingDown)
        add(.pointing, days.isPointing)
        add(.brush, isBrushHeld)
        add(.pen, pen != nil)
        add(.opening, isOpening)
        add(.held, world?.isHeld == true)
        add(.relay, world?.relay.isBusy == true)
        add(.speech, voice.isBusy || cue != nil)
        add(.story, world?.stories.isPlaying == true)
        add(.asking, canAsk != nil)
        add(.wear, wardrobe.isBusy)
        add(.garden, gardener.isBusy)
        add(.spring, spring.isBusy)
        add(.mirror, mirror.isBusy)
        add(.parade, parade.isBusy)
        add(.doing, doing.isBusy)
        add(.tent, tent.isBusy)
        add(.welcome, welcome.isBusy)
        add(.patrol, patrol.isBusy)
        add(.feast, feast.isBusy)
        add(.tale, tale.isBusy)
        add(.tidy, tidy.isBusy)
        add(.toys, toys.isBusy)
        add(.movie, movie.isBusy)
        add(.draw, draws.isBusy)
        return now
    }

    /// 轮不轮得到它。
    func may(_ play: Turns.Play) -> Bool { Turns.may(play, busy) }
    /// besides：这几样不算，例如她刚点的那下正念着名字。
    func may(_ play: Turns.Play, besides: Turns.Busy) -> Bool { Turns.may(play, busy.subtracting(besides)) }

    /// 正在台上的 mine 要不要马上收场。
    func mustStop(_ mine: Turns.Busy) -> Bool { Turns.mustStop(mine, busy) }

    /// 她点开的那些玩法都收场。
    private func stopPlays() {
        gardener.stop()
        spring.stop()
        doing.stop()
        tent.stop()
        welcome.stop()
        patrol.stop()
        feast.stop()
        tale.stop()
        tidy.stop()
        toys.stop()
        movie.stop()
        draws.stop()
        mirror.stop()
        parade.stop()
    }

    /// 孩子自己要做别的了：台上的都让开。守护者挑战不在这里收，它有自己的返回按钮。
    /// wish：正要去实现的愿望，留着。
    func makeWay(for wish: Wish? = nil) {
        cancelOpening()
        focused = nil
        hidePen()
        dropBrush()
        talk.cancel()
        buddy.cancel()
        stopCanAsk(isLeaving: true)
        wardrobe.stop()
        wardrobe.close()
        stopPlays()
        if quest?.kind == .task { leaveQuest() }
        hushRole()
        if wish == nil { dropWish() }
        world?.relay.pause()
    }

    /// 能不能开始对小动物说话、教小熊。朗读关着时玩不了：听不到要说什么。
    var isFreeToTalk: Bool { voiceOn && may(.talk) }

    /// tries：轮到玩的题，可是正演着小故事，或者要演的那几只刚好在忙，过几秒再试；半分钟还不行就改问找一找。
    func offerTask(tries: Int = 0) {
        world?.stories.isTaskWaiting = false
        guard may(.task) else {
            // 已经在等故事散场的：刚好有人说着话、她正按着屏幕，再等等，不白等一场
            if tries > 0, tries < 20 { offerTaskSoon(tries: tries + 1) }
            return
        }
        guard pace.allows(Date()), let pack, let world else { return }
        let canWait = tries < 10
        if canWait, world.stories.isPlaying, Ladder.isPlayTurn(taskVariant, in: pack) {
            world.stories.isTaskWaiting = true
            return offerTaskSoon(tries: tries + 1)
        }
        var here = canWait ? Ladder.Here(actors: PlayScene.free(in: world), foods: Food.all.map(\.word), awake: awakeIDs) : .nobody
        if let shop = pack.shop { here.walks = world.walks(shop.guests.filter { here.actors[$0] != nil }, to: SIMD2(shop.counter[0], shop.counter[1])) }
        guard let q = Quest.task(world: pack, book: book, painted: paintedColors(in: pack), here: here, variant: taskVariant) else { return }
        start(q)
        guard quest === q else { return offerTaskSoon(tries: tries + 1) }
        taskVariant += 1
        pace.ask(Date())
        leaveWhenIgnored(q)
    }

    private func offerTaskSoon(tries: Int) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self?.offerTask(tries: tries)
        }
    }

    /// 没人理就悄悄收起，不记录。答过一次又走开的也一样：题目没有返回按钮，一直开着，画笔和别的玩法就都出不来。
    private func leaveWhenIgnored(_ q: Quest) {
        lastFeed = Date()
        Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.quest === q else { return }
                // 休息、家长中心开着的时候不算
                if self.resting || self.showParent { self.lastFeed = Date() }
                if Turns.isIgnored(isPlay: q.current?.play != nil, quiet: Date().timeIntervalSince(self.lastFeed)) { return self.leaveQuest() }
            }
        }
    }

    /// 涂好的东西各用了哪些颜色，问「找蓝色的鸟」时用。
    private func paintedColors(in pack: WorldPack) -> [String: Ladder.Painted] {
        var all: [String: Ladder.Painted] = [:]
        // 涂了一半的也算：世界里已经看得到她的颜色
        for id in pack.elements.map(\.id) {
            guard let art = store.art(world: pack.id, element: id) else { continue }
            let used = Array(art.fills.values) + art.log.filter { $0.tool != Tool.eraser.rawValue }.map(\.color)
            all[id] = Ladder.Painted(main: art.isAwake ? Voice.english(art.mainColor) : nil,
                                         used: Set(used.compactMap(PaintColor.find).flatMap(\.looksLike)))
        }
        return all
    }

    private func start(_ q: Quest) {
        // 要演的题先请大家站好；请不到就不出这题
        if let play = q.current?.play {
            guard let world, let scene = PlayScene(play, in: world) else { return }
            if case .give(let give) = play { foods = Dictionary(uniqueKeysWithValues: give.tray.compactMap { f in foodPicture(f).map { (f, $0) } }) }
            world.relay.pause()      // 涂好时排着队要高兴的，先不高兴了
            quest = q
            playScene = scene
            if scene.isShopping { scene.watchGuest() } else { world.overview(around: nil) }
        }
        // 问宝石的题，宝石先摆出来
        if q.questions.contains(where: \.usesGems) {
            world?.showGems(true)
            // 宝石散在岛的前面一圈，镜头凑得很近时看不见，先退回来
            world?.overview(around: nil)
        }
        withAnimation(Ease.fade) { quest = q }
        guard q.kind == .challenge else {
            asker = q.current.flatMap(someone(toAsk:))
            // 客人还在走过来：走到了再开口
            if let playScene, !playScene.isReady { return askWhenReady(q, playScene) }
            isAsking = true
            ask()
            startHelp()
            return
        }
        // 先说清楚要做什么，说完才出第一题；这时乱点不算答题
        isAsking = false
        helpTimer?.cancel()
        world?.overview(around: nil)
        if q.questions.contains(where: \.usesGems) {
            say("Help me find the magic gems!", symbols: ["sparkles", "arrow.right", "door.left.hand.open"], chinese: "帮我找回魔法宝石吧！")
        } else {
            say("Oh no, they are lost! Help them come home!", symbols: ["pawprint.fill", "arrow.right", "door.left.hand.open"], chinese: "大家迷路了，帮它们回家吧！")
        }
        askNext(q, after: voiceOn ? 4.8 : 1)
    }

    /// 客人道完谢，镜头退回来看整座岛。
    private func stepBack() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard let self, let world = self.world, !world.relay.hands, !world.isHeld, Turns.Busy.stage.isDisjoint(with: self.busy) else { return }
            world.overview(around: nil, duration: 1.4)
        }
    }

    private func askWhenReady(_ q: Quest, _ scene: PlayScene) {
        isAsking = false
        lastFeed = Date()
        // 一边走过来一边打招呼，她知道有客人来了
        if let asker { say("Hello!", symbols: ["hand.wave.fill"], word: "say:hello", chinese: "你好！", told: "你好！", waits: false, as: .role(asker)) }
        Task { [weak self] in
            // 被挡在半路上，等久了就在原地说（PlayScene 里走满几秒会自己停下）
            for _ in 0..<160 where !scene.isReady { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard let self, self.quest === q, !q.isOver else { return }
            if let targets = q.current?.targets { scene.watchGoods(targets) }
            self.isAsking = true
            self.ask()
            self.startHelp()
        }
    }

    /// 谁来问：想吃东西的自己说；找一找请一只有空的、不是答案的小动物问。看动作、听给谁的时候由主播问，免得说话的那只被当成答案。
    private func someone(toAsk question: Quest.Question) -> String? {
        switch question.play {
        case .act: return nil
        case .give(let give): return give.stage == .what ? give.who.first : nil
        case .buy(let who): return who
        case .seek(let seek): return seek.who
        case nil:
            guard let world else { return nil }
            return PlayScene.free(in: world).keys.filter { !question.targets.contains($0) && voice.cast.look(of: .role($0)) != nil }.sorted().randomElement()
        }
    }

    /// 一样吃的，她最近画的那张；没画过是 nil。
    func foodDrawing(_ food: String) -> UIImage? {
        guard let pack, let wish = wishes.gallery(in: pack.id).first(where: { $0.word == food }) else { return nil }
        return wishes.picture(of: wish)
    }

    /// 一样吃的什么样：她最近画的那张；没画过就用线稿。
    func foodPicture(_ food: String) -> UIImage? {
        foodDrawing(food) ?? Food.find(food).flatMap { Food.sheet($0)?.art.lines }.map { UIImage(cgImage: $0) }
    }

    /// 题目念出来了，点到的才算回答。
    @Published private(set) var isAsking = true

    /// 过几秒念现在这一题，开始计时给帮助。
    private func askNext(_ q: Quest, after seconds: Double) {
        isAsking = false
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, self.quest === q, !q.isOver else { return }
            self.isAsking = true
            self.ask()
            self.startHelp()
        }
    }

    private var helpTimer: Task<Void, Never>?

    /// 这一题开始计时：听不懂就一层层加帮助，孩子总能找得到。
    private func startHelp() {
        helpTimer?.cancel()
        guard let q = quest, let now = q.current else { return }
        let index = q.index, plan = q.helpPlan(chinese: chineseHelp, isSilent: !voiceOn)
        helpTimer = Task { [weak self] in
            var passed = 0.0
            for step in plan {
                try? await Task.sleep(nanoseconds: UInt64((step.after - passed) * 1_000_000_000))
                passed = step.after
                guard !Task.isCancelled, let self, self.quest === q, q.index == index, !q.isOver else { return }
                self.give(step.help, for: now, in: q)
            }
        }
    }

    private func give(_ help: Quest.Help, for question: Quest.Question, in q: Quest) {
        guard !resting else { return }
        withAnimation(Ease.pop) { q.give(help) }
        let target = example(of: question)
        switch help {
        case .slowly:
            voice.saySlowly(question.phrase)
            // 要演的题不放叫声：一听就知道是谁了
            if let target, question.play == nil { sound.play(target, volume: 0.5, after: 1.4) }
        case .glow:
            nudge(question)
            if let target, let element = pack?.element(target), let world, !element.isBackdrop { light(element, in: world) }
        case .finger:
            if let playScene, playScene.isShopping { playScene.watchGoods(question.targets) } else { world?.overview(around: nil) }
            voice.saySlowly(question.phrase)
            for id in question.targets { world?.cheerGem(id) }
        case .chinese:
            if let name = question.chinese { voice.addChinese(name) }
        case .picture, .none:
            break
        }
    }

    /// 让该找的那个动一动。正在做动作的那只不去惊动它，不然它就停下来了，只在身边闪一闪。
    private func nudge(_ question: Quest.Question) {
        for id in question.lights {
            if case .act = question.play { world?.praise(id) } else { world?.greet(id); world?.cheerGem(id) }
        }
    }

    /// 气泡里的小图：她自己涂的那个；没涂过就用线稿。
    func picture(of id: String) -> UIImage? {
        guard let pack, let element = pack.element(id) else { return nil }
        if awakeIDs.contains(id), let image = store.texture(world: pack.id, element: id) { return UIImage(cgImage: image) }
        return UIImage(contentsOfFile: pack.url(element.sheet + "/lines.png").path)
    }

    /// 盘子里一格的小图。整张画解开要七兆多，一排摆好几张，iPad 6 吃不消。
    func smallPicture(of id: String) -> UIImage? {
        guard let pack, awakeIDs.contains(id), let image = store.thumbnail(world: pack.id, element: id, most: 320) else { return picture(of: id) }
        return UIImage(cgImage: image)
    }

    /// 题目的小图，帮到这一层才有。宝石没有画，不出图。
    func picture(for q: Quest) -> UIImage? {
        guard q.help >= .picture, let question = q.current else { return nil }
        // 要挑吃的：盘子里对的那样发亮，不另外出图
        if let give = question.give, give.stage != .who { return nil }
        // 看谁在做动作：出图就等于说出答案
        if case .act = question.play { return nil }
        return example(of: question).flatMap { picture(of: $0) }
    }

    /// 算对的有好几个时拿哪个做提示：问树就给树，不给苹果树；再挑涂过的。
    private func example(of question: Quest.Question) -> String? {
        func rank(_ id: String) -> Int { (pack?.element(id)?.also == nil ? 0 : 2) + (awakeIDs.contains(id) ? 0 : 1) }
        return question.lights.sorted().min { rank($0) < rank($1) }
    }

    /// 帮到最后一层：小手指着谁。
    var questHint: String? {
        guard let q = quest, q.help >= .finger, board == nil else { return nil }
        return q.current.flatMap { example(of: $0) }.flatMap { pack?.element($0) }?.id
    }

    /// 念题（也是「再听一遍」按钮）。
    func ask() {
        guard isAsking, let quest, let q = quest.current else { return }
        lastFeed = Date()
        say(q.prompt, symbols: q.askSymbols, as: asker.map { .role($0) } ?? .host)
        for word in [q.word] + q.skills { quest.book.heard(word, in: "task") }
    }

    private func answer(_ element: WorldPack.Element) {
        guard let q = quest else { return }
        if let give = q.current?.give { return tappedToFeed(element, give) }
        lastFeed = Date()
        let art = pack.flatMap { store.art(world: $0.id, element: element.id) }
        let painted = art.flatMap { $0.isAwake ? Ladder.Painted(main: Voice.english($0.mainColor), used: []) : nil }
        answer(id: element.id, word: Ladder.tapped(element, for: q.current, painted: painted), in: q)
    }

    private func answer(id: String, word tapped: String?, in q: Quest) {
        guard let world else { return }
        lastFeed = Date()
        let index = q.index, cheer = q.current?.cheer, play = q.current?.play
        switch q.answer(element: id, word: tapped) {
        case .correct(let word):
            sound.right()
            world.greet(id)
            world.cheerGem(id)
            world.praise(id)
            if q.kind == .challenge { world.bringHome(id, index: index, of: q.questions.count) }
            say("Yes! \(cheer ?? "The \(word)!")", symbols: ["star.fill"], picture: picture(of: id))
            thank(for: play)
            if q.kind == .task { refreshDoor() }
            if q.isOver { finish(q) } else { askNext(q, after: 1.6) }
        case .other(let word):
            // 不说错：只说她点的是什么，再念一遍题，让对的东西发光
            say(word.map(Count.thats) ?? "Hmm!", picture: picture(of: id))
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard let self, self.quest === q, q.index == index, let current = q.current else { return }
                // 点错了：英文再说一遍，后面补中文；挑战里不补
                self.say(current.prompt, symbols: current.askSymbols, chinese: q.kind == .task ? current.chinese : nil)
                self.nudge(current)
            }
        case .finished:
            finish(q)
        }
    }

    /// 买到了、找到了，那位客人自己道谢。
    private func thank(for play: TaskPlay?) {
        let who: String
        switch play {
        case .buy(let guest): who = guest
        case .seek(let seek):
            who = seek.who
            book.heard(Ladder.place(seek.spot.how), in: "task")
        default: return
        }
        guard let world, let name = pack?.element(who)?.chinese else { return }
        world.greet(who)
        say("Thank you!", symbols: ["heart.fill"], word: "wear:thanks", chinese: "谢谢你！", told: "\(name)说谢谢你！", waits: false, as: .role(who), interrupts: false)
        book.heard("wear:thanks", in: "task")
    }

    // MARK: 喂食（UI/FeedTray.swift）

    /// 正拖着吃的。
    func holdsFood() { lastFeed = Date() }

    /// 点了盘子里的一样：它自己说想吃什么时，点一下就给它；别的时候先拿着，等她点小动物。
    func pickFood(_ food: String) {
        guard isAsking, let give = quest?.current?.give else { return }
        lastFeed = Date()
        if give.stage == .what, let who = give.who.first { return feed(food, to: who) }
        sound.tone(880, 0.1, volume: 0.1)
        withAnimation(Ease.pop) { pickedFood = food }
    }

    /// 拖到画面的 point 松手。落在谁身上（旁边一点也算）就喂给谁；谁都没碰到返回 false，自己回盘子里。
    func dropFood(_ food: String, at point: CGPoint) -> Bool {
        guard isAsking, let give = quest?.current?.give, let world else { return false }
        lastFeed = Date()
        let near = world.actors.keys.filter(awakeIDs.contains).compactMap { id -> (id: String, far: CGFloat)? in
            guard let circle = world.circle(around: id) else { return nil }
            let far = hypot(circle.center.x - point.x, circle.center.y - point.y)
            return far < max(circle.radius * 1.3, 80) ? (id, far) : nil
        }.min { $0.far < $1.far }
        guard let near else { return false }
        // 说想吃的只有一只，拖到旁边那只身上也是给它的
        feed(food, to: give.stage == .what ? give.who.first ?? near.id : near.id)
        return true
    }

    /// 喂食时点了世界里的东西：拿着吃的点小动物就是喂它；没拿就只念名字。
    private func tappedToFeed(_ element: WorldPack.Element, _ give: Give) {
        lastFeed = Date()
        guard element.kind == .actor, awakeIDs.contains(element.id), let food = pickedFood ?? (give.tray.count == 1 ? give.tray.first : nil) else { return name(element, waits: false) }
        feed(food, to: element.id)
    }

    private func feed(_ food: String, to who: String) {
        guard isAsking, let q = quest, let give = q.current?.give, let world, let element = pack?.element(who) else { return }
        let index = q.index, cheer = q.current?.cheer ?? "", image = foods[food], zh = Food.find(food)?.zh ?? food
        pickedFood = nil
        sound.tone(210, 0.07, volume: 0.22, slide: 120)
        world.greet(who)
        world.praise(who)
        switch q.answer(element: give.answer(food, to: who), word: food) {
        case .correct:
            sound.right()
            say("Yes! \(cheer)", symbols: ["star.fill"], picture: image)
            let thanks = Wish(world: q.world, who: who, kind: .food, word: food).thanks
            say(thanks.en, symbols: ["heart.fill"], word: thanks.key, chinese: thanks.zh, told: thanks.told(by: element.chinese), waits: false, as: .role(who), interrupts: false)
            refreshDoor()
            finish(q)
        case .other:
            // 喂给谁都吃得高兴，只说出它拿到的是什么；过一会儿再说一遍要什么
            isAsking = false
            helpTimer?.cancel()      // 帮助先停，不打断它道谢
            say("\(Voice.article(food).capitalizedFirst) for me! Yummy!", symbols: ["heart.fill"], picture: image, word: food, chinese: "给我的\(zh)！真好吃！",
                told: "\(element.chinese)吃到了\(zh)！", waits: false, as: .role(who))
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                guard let self, self.quest === q, q.index == index, let current = q.current else { return }
                self.isAsking = true
                self.say(current.prompt, symbols: current.askSymbols, chinese: current.chinese, as: self.asker.map { .role($0) } ?? .host)
                self.nudge(current)
                self.startHelp()
            }
        case .finished:
            finish(q)
        }
    }

    private func finish(_ q: Quest) {
        guard q.kind == .challenge else {
            // 让她先看到自己点中的宝石高兴一下，再收起来
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard let self, self.quest == nil else { return }
                self.world?.showGems(false)
            }
            withAnimation(Ease.fade) { quest = nil }
            return
        }
        // 走完就开门。马上记下来：这时退出去，新世界也已经是她的了
        let counts = q.book === book, next = counts ? nextWorld(after: q.world) : following(q.world)
        let isNew = next.map { !progress.isUnlocked($0.id) || !counts } ?? false
        if counts { progress.finished(q.world, passed: q.passed, opening: next?.id) } else if let next { progress.unlock(next.id) }
        if let next, isNew { newWorld = next.id }
        isAsking = false
        Task { [weak self] in
            // 等最后一颗星星飞到门上
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            guard let self, self.quest === q else { return }
            self.world?.showGems(false)
            withAnimation(Ease.fade) { self.quest = nil }
            self.pass(to: next)
        }
    }

    // MARK: 穿过门，去新的世界

    /// 门打开、光铺满画面。光散开以后是「我的宇宙」，新小岛当着她的面解锁。
    enum Passage { case opening, through }
    @Published private(set) var passage: Passage?
    /// 已经解锁、但还没当着孩子的面打开的小岛：宇宙里先画成锁着的，再开锁。
    @Published private(set) var newWorld: String?
    private var passing: Task<Void, Never>?
    /// 这次穿过门要去的世界。
    private var bound: WorldPack?
    /// 光涨满要几秒。
    static let lightSeconds = 0.6

    /// 没有下一个世界时，门照样打开庆祝，然后留在这里。
    private func pass(to next: WorldPack?) {
        guard passage == nil, let world else { return }
        dropWish()
        hidePen()
        passage = .opening
        bound = next
        world.relay.hands = false
        world.watchDoor()
        world.gate.open()
        world.cheerAll()
        sound.fanfare()
        say("You did it! The door is open!", symbols: ["star.fill", "door.left.hand.open"], chinese: "你做到了！门打开了！")
        passing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: next == nil ? 5_000_000_000 : 3_600_000_000)
            guard !Task.isCancelled, let self else { return }
            guard next != nil else { return self.land(in: nil) }
            world.enterDoor(duration: 1.3)
            self.sound.play("spread", volume: 0.6)
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.15)) { self.passage = .through }
            try? await Task.sleep(nanoseconds: UInt64((Self.lightSeconds + 0.1) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.land(in: next)
        }
    }

    /// 点一下跳过开门。
    func skipPassage() {
        guard passage == .opening, world != nil else { return }
        passing?.cancel()
        land(in: bound)
    }

    /// 光后面换成宇宙，光再慢慢散开。世界收拾好，回来时和平常一样。
    private func land(in next: WorldPack?) {
        guard passage != nil else { return }
        universeSpot = .center
        // 光已经铺满时直接换；点一下跳过的，慢慢换
        if next != nil { withAnimation(passage == .through ? nil : Ease.page) { showUniverse = true } }
        world?.gate.close()
        world?.overview(around: nil, duration: next == nil ? 1.2 : 0)
        withAnimation(.easeOut(duration: 0.9)) { passage = nil }
    }

    /// 宇宙里那座新小岛开锁了。
    func openNewWorld() {
        guard let id = newWorld, let pack = packs.first(where: { $0.id == id }) else { return }
        newWorld = nil
        sound.fanfare()
        say("A new world! \(pack.en)!", chinese: "新的世界，\(pack.name)！")
    }

    // MARK: 家长先看一遍

    enum Rehearsal { case challenge, passage }

    /// 家长中心：不等孩子涂完，马上玩一遍挑战，或者只看开门的过场。不记学习记录；走完会打开下一个世界。
    func rehearse(_ what: Rehearsal) {
        showParent = false
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)      // 等家长中心收起来
            guard let self, self.passage == nil else { return }
            self.closeBoard()
            self.leaveQuest()
            self.showCreations = false
            // 后面没有世界的，过场看不全：去有下一个世界的那座
            let target = self.pack.flatMap { self.following($0.id) == nil ? nil : $0 } ?? self.packs.first
            guard let target else { return }
            if self.pack?.id != target.id { self.travel(to: target) } else { withAnimation(Ease.page) { self.showUniverse = false } }
            while self.world?.pack.id != target.id || !self.worldVisible {
                guard self.loadError == nil else { return }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let world = self.world, world.pack.id == target.id else { return }
            self.skipAwakening()
            self.revealing?.cancel()
            world.showDoor(true, growing: true)
            switch what {
            case .challenge:
                world.watchDoor()
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                self.startChallenge(rehearsal: true)
            case .passage:
                guard let next = self.following(target.id) else { return }
                self.progress.unlock(next.id)
                self.newWorld = next.id
                self.pass(to: next)
            }
        }
    }

    // MARK: 守护者挑战（SPEC 5.6）

    /// 门正在出现：先不许愿、不出题、不催着涂别的。
    @Published private(set) var isDoorMoment = false
    private var revealing: Task<Void, Never>?

    func refreshDoor() {
        guard let world, !world.hasDoor else { return }
        if Demo.isOn {
            if ["door", "tour", "child"].contains(Demo.screen ?? "") { world.showDoor(true) }
            return
        }
        // 进过门的，门就一直留着
        let id = world.pack.id
        if progress.progress.guarded.contains(id) || progress.progress.attempts[id, default: 0] > 0 {
            world.showDoor(true)
            return
        }
        guard Ladder.isDoorDue(in: world.pack, awake: awakeIDs, book: book) else { return }
        // 等大家庆祝完、她手上没事了，再当着她的面出现
        revealing?.cancel()
        revealing = Task { [weak self, weak world] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, let world, self.world === world, !world.hasDoor else { return }
                guard self.may(.door) else { continue }
                await self.revealDoor()
                return
            }
        }
    }

    /// 门长出来：镜头凑过去看，再退回来，小手指着它。
    func revealDoor() async {
        guard let world, !world.hasDoor else { return }
        cancelOpening()
        isDoorMoment = true
        world.relay.hands = false
        world.showDoor(true, growing: true)
        world.watchDoor()
        sound.play("awaken", volume: 0.7)
        sound.fanfare()
        say("Look! A magic door!", symbols: ["door.left.hand.open", "sparkles"], chinese: "看！魔法门出现了！")
        try? await Task.sleep(nanoseconds: 4_200_000_000)
        isDoorMoment = false
        // 这几秒里她已经点进去了，或者去做别的了
        guard self.world === world, may(.invite), !isOpening else { return }
        if !world.relay.hands { world.overview(around: nil, duration: 1.3) }
        say("Tap the door!", symbols: ["hand.tap.fill", "door.left.hand.open"], chinese: "点一点这扇门", interrupts: !voice.isBusy)
    }

    /// 截图用：出这一题。
    func demoTask(_ question: Quest.Question) {
        guard quest == nil, let pack else { return }
        start(Quest(kind: .task, world: pack.id, questions: [question], book: book))
    }

    /// 演示录像用：出一个指定的小任务（平常按掌握度挑词）。
    func demoTask(word: String) {
        guard quest == nil, let pack else { return }
        let said = pack.asking(word, variant: 1)
        let q = Quest.Question(word: word, prompt: said.prompt, targets: pack.elements(for: word), phrase: said.phrase,
                               chinese: pack.elements.first { $0.word == word }?.chinese)
        start(Quest(kind: .task, world: pack.id, questions: [q], book: book))
    }

    /// rehearsal：家长试玩，用一本空的学习记录，不算孩子来过。
    func startChallenge(rehearsal: Bool = false) {
        guard quest == nil, passage == nil, let pack, let world else { return }
        let q = Quest.challenge(world: pack, book: rehearsal ? LanguageBook(file: nil) : book)
        guard !q.isOver else { return }
        makeWay()
        if !rehearsal { progress.attempted(pack.id) }
        world.gate.prepare(q.questions.count)
        start(q)
    }

    func leaveQuest() {
        world?.showGems(false)
        if quest?.kind == .challenge { world?.gate.close() }
        withAnimation(Ease.fade) { quest = nil }
    }

    // MARK: 休息提醒（只算在前台玩的时间）

    private func startRestTimer() {
        restTimer?.cancel()
        restTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                guard self.restMinutes > 0, !self.resting, !self.showParent,
                      UIApplication.shared.applicationState == .active else { continue }
                self.playedSeconds += 1
                if self.playedSeconds >= self.restMinutes * 60 {
                    self.beginRest()
                }
            }
        }
    }

    /// 盖上之前先都停下：正听着的关掉麦克风，正说着的不说了。题目留着，回来接着答。
    func beginRest() {
        talk.cancel()
        buddy.cancel()
        cancelOpening()
        voice.stop()
        withAnimation(Ease.dusk) { resting = true }
    }

    /// 家长长按小锁 2 秒，继续玩，计时归零。没答完的题再念一遍，不然她不知道在问什么。
    func endRest() {
        playedSeconds = 0
        withAnimation(Ease.dusk) { resting = false }
        guard quest != nil, isAsking else { return }
        ask()
        startHelp()
    }

    // MARK: 世界之间

    /// 从世界回到「我的宇宙」。世界留在下面，不丢。
    func openUniverse() {
        voice.cancelLater()
        makeWay()
        universeSpot = .center      // 现在的世界摆在正中间
        withAnimation(Ease.page) { showUniverse = true }
        leaveIsland()
    }

    /// 打开「我的创作」。spot 是按钮在画面的哪里，从那里长出来，关上时缩回去。
    func openCreations(from spot: UnitPoint) {
        voice.cancelLater()
        makeWay()
        creationsSpot = spot
        withAnimation(Ease.page) { showCreations = true }
    }

    func closeCreations() { withAnimation(Ease.page) { showCreations = false } }

    /// 从「我的宇宙」进一个已解锁的世界。上次的世界还留着，再进去是马上的。
    /// spot 是那座岛在画面的哪里，朝着它飞进去。
    func travel(to pack: WorldPack, at spot: UnitPoint = .center) {
        guard progress.isUnlocked(pack.id), loading == nil else { return }
        // 还没画过的世界是新的，跟着说一次中文名
        newWorld = nil
        closeIsland()
        // 正说着话的小动物先放走：旧世界马上就没了，晚一步它找不到自己的世界
        if pack.id != self.pack?.id {
            talk.cancel()
            buddy.cancel()
        }
        say(pack.en + "!", chinese: chineseHelp == .always || !hasArt(in: pack.id) ? pack.name : nil)
        if pack.id != self.pack?.id {
            leaveWorld()
            loading = pack
            Task {
                // 先飞起来再开始加载，不然主线程一忙，飞的那一下会卡住
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard loading?.id == pack.id else { return }      // 这一会儿里家长重置了
                await enter(pack)
            }
        }
        if pack.id == self.pack?.id { showTitle() }
        universeSpot = spot
        Task { [weak self] in
            // 等一帧：让宇宙先知道朝哪座岛放大
            try? await Task.sleep(nanoseconds: 34_000_000)
            guard let self else { return }
            withAnimation(Ease.page) { self.showUniverse = false }
        }
    }

    /// 现在的世界收干净：放掉它占的内存。
    private func leaveWorld() {
        quest = nil
        board = nil
        clearWish()
        days.leave()
        wardrobe.leave()
        gardener.leave()
        spring.leave()
        doing.leave()
        tent.leave()
        welcome.leave()
        patrol.leave()
        feast.leave()
        tale.leave()
        tidy.leave()
        toys.leave()
        movie.leave()
        draws.leave()
        mirror.leave()
        parade.leave()
        kids.leave()
        pen = nil
        lit = nil
        loadError = nil
        worldVisible = false
        worldTouchable = false
        world = nil
        awakeIDs = []
        created = 0
    }

    // MARK: 我的小岛

    /// 她自己的小岛，不排在课程里，一开始就能去。开着的时候没有别的世界，不占两份内存。
    @Published private(set) var island: IslandPlay?
    private var islandLeaving: Task<Void, Never>?

    /// 小动物现在能不能开口要东西。
    var isIslandClear: Bool { board == nil && !showUniverse && !showCreations && !showParent && !resting && !isTalking }

    func openIsland(at spot: UnitPoint = .center) {
        guard loading == nil, let content = IslandContent.bundled, !World3D.unsupportedSimulator else { return }
        islandLeaving?.cancel()
        newWorld = nil
        universeSpot = spot
        if let island {
            island.wake()
        } else {
            talk.cancel()
            buddy.cancel()
            leaveWorld()
            let play = IslandPlay(content: content, app: self, works: store)
            island = play
            Task { [weak self] in
                await self?.dropPrepared()
                await play.open()
            }
        }
        sound.startMusic("forest-music")
        Task { [weak self] in
            // 等一帧：让宇宙先知道朝哪座岛放大
            try? await Task.sleep(nanoseconds: 34_000_000)
            guard let self else { return }
            withAnimation(Ease.page) { self.showUniverse = false }
        }
    }

    /// 回到宇宙：等宇宙盖好了再放掉小岛。
    private func leaveIsland() {
        guard let island else { return }
        island.rest()
        islandLeaving?.cancel()
        islandLeaving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled, self.showUniverse else { return }
            self.closeIsland()
        }
    }

    private func closeIsland() {
        islandLeaving?.cancel()
        island?.close()
        island = nil
    }

    /// 给小岛上的花纹、地面涂色。
    func paint(_ paint: IslandPaint, engine: PaperEngine) {
        guard board == nil, island != nil else { return }
        voice.cancelLater()
        hushRole()
        boardSpot = .center
        withAnimation(Ease.page) { board = Board(element: nil, engine: engine, island: paint) }
    }

    func sparkle() { sparkles = UUID() }

    /// 家长区：重置全部进度和作品（第一个世界保留解锁）。
    func resetEverything() {
        talk.cancel()
        islandLeaving?.cancel()
        island?.forget()
        island = nil
        talk.store.reset()
        buddy.forget()
        hushRole()
        clearWish()
        wishes.forget()
        days.forget()
        kids.forget()
        wardrobe.forget()
        gardener.forget()
        spring.leave()
        doing.leave()
        tent.leave()
        welcome.leave()
        patrol.leave()
        feast.leave()
        tale.leave()
        tidy.leave()
        toys.leave()
        movie.leave()
        draws.forget()
        mirror.leave()
        parade.leave()
        store.clearAll()
        book.reset()
        progress.reset(first: packs.first?.id)
        taskTimer?.cancel()
        revealing?.cancel()
        passing?.cancel()
        passage = nil
        newWorld = nil
        isDoorMoment = false
        quest = nil
        board = nil
        worldVisible = false
        worldTouchable = false
        world = nil
        Task { await dropPrepared() }
        loading = nil
        awakeIDs = []
        created = 0
        showCreations = false
        showUniverse = true
    }

    /// 家长区：直接解锁所有世界（测试用）。
    func unlockAll() {
        for p in packs { progress.unlock(p.id) }
    }

    /// 走完它的门以后去哪，规则在 WorldOrder.swift。
    func nextWorld(after id: String) -> WorldPack? {
        WorldOrder.next(after: id, in: packs.map(\.id), progress: progress.progress).flatMap { next in packs.first { $0.id == next } }
    }

    /// 排在它后面的那个，不管开没开：家长先看一遍时用，不占孩子自己开的那一次。
    private func following(_ id: String) -> WorldPack? {
        WorldOrder.following(id, in: packs.map(\.id)).flatMap { next in packs.first { $0.id == next } }
    }

    /// 家长填了学到第几单元：到那里为止的世界都打开，当复习。只开不收。
    private func openLearned() { openLearned(unit: unit, starts: WorldOrder.starts) }

    func openLearned(unit: Int?, starts: [String: Int]) {
        for id in WorldOrder.learned(unit, starts: starts, in: packs.map(\.id)) { progress.unlock(id) }
    }
}
