import Foundation
import RealityKit

// 和小动物聊天，在安卓上缺的那几样：麦克风、听写、联网、放声音、存凭证都在 Kotlin 那边。
// 聊天本身是 ios/ColorWorld/Talk/Buddy 里那几份，一个字没改；要 Kotlin 做的事放进 ChatDesk.out，它来取，做完了从 ChatDesk.tell 交回来。

/// 要 Kotlin 做的一件事。凭证只在 Kotlin 那边，这里看不到，也不写进任何记录。
struct ChatOrder: Encodable {
    /// ask 问中转（id、path、body、address）；forget 扔掉凭证；mic 问麦克风权限；listen 开麦克风（words、isWaiting）；begin、hurry、goOn、finish、unlisten；
    /// play 放刚收到的声音；stop 停下；say 念一句录好的（text）。
    let what: String
    var id: Int?
    var path: String?, body: String?, address: String?, text: String?
    var words: [String]?, isWaiting: Bool?
}

@MainActor
final class ChatDesk {
    static let shared = ChatDesk()
    private var out: [ChatOrder] = []
    /// 聊天的记录写在哪；安卓打开时先告诉它。
    static var folder: URL?
    /// 这台设备不能离线识别的语言，Kotlin 说的。一开始当作都不能。
    static var missing = ["中文", "英语"]
    static var isMicAllowed = false
    private(set) lazy var buddy: Buddy = Buddy(model: nil, store: BuddyStore(file: Self.folder?.appendingPathComponent("rabbit-chat.json")), link: BuddyLink())
    fileprivate weak var ears: BuddyEars?
    fileprivate weak var player: AVAudioPlayer?
    fileprivate weak var mouth: ChatMouth?
    private var last = 0
    private var replies: [Int: CheckedContinuation<(status: Int, body: String), Never>] = [:]
    private var permits: [CheckedContinuation<Bool, Never>] = []
    private var status = ""

    func send(_ order: ChatOrder) { out.append(order) }

    func ask(_ path: String, _ body: String, address: String) async -> (status: Int, body: String) {
        last += 1
        let id = last
        send(ChatOrder(what: "ask", id: id, path: path, body: body, address: address))
        return await withCheckedContinuation { replies[id] = $0 }
    }

    func askMic() async -> Bool {
        send(ChatOrder(what: "mic"))
        return await withCheckedContinuation { permits.append($0) }
    }

    // MARK: 画面

    /// 聊天时盖在世界上面的东西。没有字。
    struct Look: Encodable {
        let stage: String
        let who: String?
        let isOpen: Bool
        let loudness: Float
    }
    private var look: Look {
        let stage: String
        switch buddy.stage {
        case .none: stage = "none"
        case .ready: stage = "ready"
        case .hearing: stage = "hearing"
        case .thinking: stage = "thinking"
        case .speaking: stage = "speaking"
        case .asleep: stage = "asleep"
        }
        return Look(stage: stage, who: buddy.who, isOpen: buddy.isOpen, loudness: buddy.loudness)
    }

    struct News: Encodable {
        let look: Look
        let orders: [ChatOrder]
        /// 说完一句、醒来一次就换一个，家长中心看它变了没有。
        let isBusy: Bool
    }

    /// Kotlin 每隔一会儿来取一次：现在什么样、要它做什么。
    func news() -> News {
        Beat.wake()
        Beat.settle()
        defer { out = [] }
        return News(look: look, orders: out, isBusy: buddy.isJoining)
    }

    // MARK: Kotlin 说的

    struct Told: Decodable {
        var id: Int?, status: Int?, body: String?, text: String?, address: String?
        var loud: Float?, seconds: Double?, isOn: Bool?, index: Int?
        var zh: Part?, en: Part?
        var missing: [String]?
        struct Part: Decodable { var text: String, sure: Float }
    }

    func tell(_ what: String, _ told: Told) {
        switch what {
        // 她按的
        case "press": buddy.press()
        case "release": buddy.release()
        case "puzzled": buddy.puzzled()
        case "leave": buddy.leave()
        case "cancel": buddy.cancel()
        // 做完的
        case "reply": if let id = told.id { replies.removeValue(forKey: id)?.resume(returning: (told.status ?? 0, told.body ?? "")) }
        case "mic":
            Self.isMicAllowed = told.isOn == true
            let all = permits
            permits = []
            for one in all { one.resume(returning: Self.isMicAllowed) }
        case "able":
            Self.missing = told.missing ?? []
            Self.isMicAllowed = told.isOn == true
        case "loud": ears?.level?(told.loud ?? 0, told.seconds ?? 0)
        case "heard": ears?.answered(BuddyWire.pick(zh: Self.heard(told.zh), en: Self.heard(told.en)))
        case "deaf": ears?.failed(told.status ?? 0)
        case "sound": player?.loud = told.loud ?? 0
        case "played":
            player?.isPlaying = false
            mouth?.done()
        // 家长中心
        case "on": buddy.setOn(told.isOn == true)
        case "agree": buddy.agree()
        case "decline": buddy.isAsking = false
        case "auto": buddy.isAuto = told.isOn == true
        case "style": if let style = told.text { buddy.style = style }
        case "join": Task { await buddy.join() }
        case "pair": Task { await pair(told.address ?? BuddyLink.builtIn?.address.absoluteString ?? "", told.text ?? "") }
        case "unpair":
            buddy.unpair()
            status = ""
        case "check": Task { status = await buddy.check() }
        case "seen": buddy.store.change { $0.cares = [] }
        case "drop-note": if let k = told.index { buddy.store.change { if $0.notes.indices.contains(k) { $0.notes.remove(at: k) } } }
        case "clear-notes": buddy.store.change { $0.notes = [] }
        case "clear-rounds": buddy.store.change { $0.rounds = [] }
        case "forget": buddy.forget()
        case "pretend": pretend()
        default: break
        }
    }

    private static func heard(_ part: Told.Part?) -> BuddyWire.Heard { BuddyWire.Heard(text: part?.text ?? "", sure: part?.sure ?? 0) }

    private func pair(_ address: String, _ code: String) async { if await buddy.pair(address: address, code: code) { status = "" } }

    /// 自动试玩：不联网、不碰麦克风。
    private func pretend() {
        Demo.isOn = true
        buddy.pretendChat()
    }

    // MARK: 家长中心那一栏

    struct Page: Encodable {
        struct Row: Encodable { let title: String, value: String }
        struct Talk: Encodable { let she: String, who: String, said: String }
        let isOn: Bool, hasAgreed: Bool, isAsking: Bool, isPaired: Bool, isJoining: Bool, hasJoined: Bool, canJoin: Bool, isAuto: Bool, needsAddress: Bool
        let style: String, status: String
        let trouble: String?, deaf: String?, rest: String?, lately: String?
        let cares: [Row], learned: [Row], today: Int
        let notes: [String]
        let rounds: [Talk]
    }

    private static let kinds = ["urgent": "可能有危险", "hurt": "可能受了伤，或者有人欺负她", "stranger": "提到陌生人", "alone": "说自己一个人"]

    func page() -> Page {
        let record = buddy.store.record, learned = BuddyLearned.read(record.learned, today: BuddyWire.day(Date.now))
        let form = DateFormatter()
        form.locale = Locale(identifier: "zh_CN")
        form.dateFormat = "M月d日"
        let cares = record.cares.reversed().map { Page.Row(title: "请留意：" + (Self.kinds[$0.kind] ?? "说到了要紧的事"), value: form.string(from: LanguageBook.date(of: $0.day))) }
        let words = learned.map { one -> Page.Row in
            let said = one.said == 0 ? "听过、点过，还没用英语说" : "用英语说了 \(one.said) 次，其中自己说的 \(one.own) 次"
            return Page.Row(title: one.word + (one.isKept ? "（隔几天还会）" : ""), value: said)
        }
        let rounds = record.rounds.reversed().map { Page.Talk(she: $0.she, who: $0.who ?? "兔子", said: $0.rabbit.map(\.text).joined(separator: " ")) }
        return Page(isOn: buddy.isOn, hasAgreed: buddy.hasAgreed, isAsking: buddy.isAsking, isPaired: buddy.isPaired, isJoining: buddy.isJoining, hasJoined: buddy.hasJoined,
                    canJoin: buddy.canJoin(), isAuto: buddy.isAuto, needsAddress: BuddyLink.builtIn == nil, style: buddy.style, status: status,
                    trouble: buddy.trouble == buddy.deaf ? nil : buddy.trouble, deaf: buddy.deaf, rest: buddy.isResting ? buddy.rest?.explained : nil, lately: buddy.lately,
                    cares: Array(cares), learned: words, today: learned.map(\.today).reduce(0, +), notes: record.notes, rounds: Array(rounds))
    }
}

// MARK: 联网

/// 和中转说话（iPad 的 BuddyLink.swift）。凭证由 Kotlin 收着（Android 的钥匙串），这里只知道配没配对、地址是哪。
@MainActor
final class BuddyLink {
    enum Trouble: Error, Equatable { case notPaired, revoked, stopped, agree, code, busy, money, offline, server }

    struct Pass: Codable, Equatable {
        let address: URL
        /// 第几次配的，不是真的凭证。
        let token: String
    }
    private static let key = "buddyPass"

    private(set) var pass: Pass?
    var onStopped: (@MainActor () -> Void)?
    var pretend: (@MainActor (BuddyWire.Ask) -> BuddyWire.Answer)?

    init() { pass = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Pass.self, from: $0) } }

    /// 家长填的地址。只收 https。
    nonisolated static func address(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("://") { t = "https://" + t }
        guard let parts = URLComponents(string: t), let host = parts.host, !host.isEmpty, parts.user == nil, parts.scheme == "https" else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host
        clean.port = parts.port
        return clean.url
    }

    struct Packed: Equatable {
        let address: URL
        let code: String?
    }

    nonisolated static var builtIn: Packed? { packed(Bundle.main.url(forResource: "relay", withExtension: "json").flatMap { try? Data(contentsOf: $0) }) }

    nonisolated static func packed(_ data: Data?) -> Packed? {
        struct File: Decodable {
            let address: String
            let code: String?
        }
        guard let data, let file = try? JSONDecoder().decode(File.self, from: data), let place = address(file.address) else { return nil }
        let code = tidy(code: file.code ?? "")
        return Packed(address: place, code: code.count == 8 ? code : nil)
    }

    /// 全角变半角，变大写，只留字母和数字。
    nonisolated static func tidy(code: String) -> String {
        let half = String(String.UnicodeScalarView(code.unicodeScalars.compactMap { (0xFF01...0xFF5E).contains($0.value) ? Unicode.Scalar($0.value - 0xFEE0) : $0 }))
        return half.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    func pair(address text: String, code: String, agreed: Int? = nil) async throws {
        guard let address = Self.address(text) else { throw Trouble.offline }
        struct Ask: Encodable {
            let code: String
            let agreed: Int?
        }
        /// 凭证 Kotlin 已经收走了，只回一句收好了没有。
        struct Out: Decodable { let isKept: Bool }
        let out: Out = try await post("pair", Ask(code: Self.tidy(code: code), agreed: agreed), to: address)
        guard out.isKept else { throw Trouble.server }
        let new = Pass(address: address, token: UUID().uuidString)
        pass = new
        if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func pretendPaired() { if let nobody = URL(string: "https://127.0.0.1:9") { pass = Pass(address: nobody, token: "") } }

    func forget() {
        pass = nil
        UserDefaults.standard.removeObject(forKey: Self.key)
        ChatDesk.shared.send(ChatOrder(what: "forget"))
    }

    func hello() async throws {
        struct Out: Decodable { let ok: Bool }
        let _: Out = try await send("hello", [String: String]())
    }

    @discardableResult
    func wake() -> Task<Void, Never>? {
        guard pass != nil, pretend == nil else { return nil }
        return Task { try? await self.hello() }
    }

    func talk(_ ask: BuddyWire.Ask) async throws -> BuddyWire.Answer {
        if let pretend { return pretend(ask) }
        return try await send("talk", ask)
    }

    struct Notes: Decodable {
        var notes: [String] = []
        var tab: String?
    }

    func notes(_ memory: BuddyWire.Memory) async throws -> Notes {
        if pretend != nil { return Notes() }
        return try await send("notes", ["memory": memory])
    }

    private func send<In: Encodable, Out: Decodable>(_ path: String, _ body: In) async throws -> Out {
        guard let pass else { throw Trouble.notPaired }
        do { return try await post(path, body, to: pass.address) } catch Trouble.stopped {
            if self.pass == pass {
                forget()
                onStopped?()
            }
            throw Trouble.stopped
        }
    }

    private func post<In: Encodable, Out: Decodable>(_ path: String, _ body: In, to address: URL) async throws -> Out {
        let text = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        let reply = await ChatDesk.shared.ask(path, text, address: address.absoluteString)
        if Task.isCancelled { throw CancellationError() }
        // 0：没连上
        guard reply.status > 0 else { throw Trouble.offline }
        let data = Data(reply.body.utf8)
        if let trouble = Self.trouble(reply.status, why: Self.why(data)) { throw trouble }
        do { return try JSONDecoder().decode(Out.self, from: data) } catch { throw Trouble.server }
    }

    nonisolated static func why(_ data: Data) -> String? {
        struct Out: Decodable { let error: String? }
        return (try? JSONDecoder().decode(Out.self, from: data))?.error
    }

    nonisolated static func trouble(_ status: Int, why: String? = nil) -> Trouble? {
        switch status {
        case 401 where why == "stopped": return .stopped
        case 403 where why == "agree": return .agree
        case 200: return nil
        case 400, 403: return .code
        case 401: return .revoked
        case 402: return .money
        case 429: return .busy
        default: return .server
        }
    }
}

// MARK: 听

@MainActor
protocol BuddyHearing: AnyObject {
    func start(words: [String], isWaiting: Bool, level: @escaping @MainActor (Float, Double) -> Void) throws
    func begin()
    func hurry()
    func goOn()
    func finish() async throws -> String
    func stop()
}

/// 系统听写报的错。
struct HearingFault: Error, Equatable {
    var domain: String
    var code: Int
    var advice: String {
        "系统的离线听写没能工作（\(code)），所以小伙伴听不到她说话。请到系统设置里搜「语音」，在离线语音识别里下载中文和英语，再试一次。"
    }
}

/// 每次听写怎么样了，绝不写她说了什么。只存在这台设备里，留最近 40 条。
enum HearingLog {
    static let key = "buddyHearing"
    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ text: String) { UserDefaults.standard.set(Array((lines + ["\(Int(Date.now.timeIntervalSince1970)) " + text]).suffix(40)), forKey: key) }
}

@MainActor
enum BuddyDictation { static func prepare() async {} }

@MainActor
enum Listener {
    static var isAllowed: Bool { ChatDesk.isMicAllowed }
    static func ask() async -> Bool { await ChatDesk.shared.askMic() }
}

/// 录音、两种语言的听写都在 Kotlin 那边，只用系统在本机识别的那种。
@MainActor
final class BuddyEars: BuddyHearing {
    static var missing: [String] { ChatDesk.missing }
    nonisolated static let longest = 20.0
    nonisolated static func swell(_ loud: Float) -> Float { min(max((decibels(loud) + 55) / 40, 0), 1) }
    /// 安卓的 log10 只收 Double。
    nonisolated static func decibels(_ loud: Float) -> Float { Float(20 * log10(Double(max(loud, 0.000_01)))) }

    fileprivate var level: (@MainActor (Float, Double) -> Void)?
    private var waiting: CheckedContinuation<String, any Error>?

    func start(words: [String], isWaiting: Bool, level: @escaping @MainActor (Float, Double) -> Void) throws {
        stop()
        self.level = level
        ChatDesk.shared.ears = self
        ChatDesk.shared.send(ChatOrder(what: "listen", words: words, isWaiting: isWaiting))
    }
    func begin() { ChatDesk.shared.send(ChatOrder(what: "begin")) }
    func hurry() { ChatDesk.shared.send(ChatOrder(what: "hurry")) }
    func goOn() { ChatDesk.shared.send(ChatOrder(what: "goOn")) }
    func finish() async throws -> String {
        level = nil
        ChatDesk.shared.send(ChatOrder(what: "finish"))
        return try await withCheckedThrowingContinuation { waiting = $0 }
    }
    func stop() {
        level = nil
        waiting?.resume(throwing: CancellationError())
        waiting = nil
        if ChatDesk.shared.ears === self { ChatDesk.shared.send(ChatOrder(what: "unlisten")) }
    }

    fileprivate func answered(_ text: String) {
        waiting?.resume(returning: text)
        waiting = nil
    }
    fileprivate func failed(_ code: Int) {
        waiting?.resume(throwing: HearingFault(domain: "android", code: code))
        waiting = nil
    }
}

// MARK: 说

/// 回答的声音。声音本身留在 Kotlin 那边，这里只管开始、停、说完没有、多响。
@MainActor
final class AVAudioPlayer {
    var isMeteringEnabled = false
    fileprivate(set) var isPlaying = false
    fileprivate var loud: Float = 0
    /// 演示用的一段安静，写着几秒。
    private let text: String?
    init(data: Data) throws {
        let mark = String(decoding: data.prefix(20), as: UTF8.self)
        text = mark.hasPrefix("silence:") ? mark : nil
    }
    func play() -> Bool {
        isPlaying = true
        ChatDesk.shared.player = self
        ChatDesk.shared.send(ChatOrder(what: "play", text: text))
        return true
    }
    func stop() {
        if isPlaying { ChatDesk.shared.send(ChatOrder(what: "stop")) }
        isPlaying = false
    }
    func updateMeters() {}
    /// 多响，分贝。
    func averagePower(forChannel: Int) -> Float { BuddyEars.decibels(loud) }
}

/// 自己说的那一句「没听清」，放录好的。
@MainActor
final class ChatMouth {
    private var onEnd: (@MainActor () -> Void)?
    func play(_ text: String, onEnd: @escaping @MainActor () -> Void) {
        self.onEnd = onEnd
        ChatDesk.shared.mouth = self
        ChatDesk.shared.send(ChatOrder(what: "say", text: text))
    }
    func stop() {
        if onEnd != nil { ChatDesk.shared.send(ChatOrder(what: "stop")) }
        onEnd = nil
    }
    fileprivate func done() {
        let end = onEnd
        onEnd = nil
        end?()
    }
}

// MARK: 苹果的几样小东西

@MainActor
final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    /// 退到后台时 Kotlin 会先叫它收场。
    var applicationState = State.active
}

@MainActor
func withAnimation(_ ease: Ease.Kind, _ body: () -> Void) { body() }

extension Ease {
    enum Kind { case pop }
    static let pop = Kind.pop
}

/// 几个开关和小记录，写在 App 自己的文件夹里（不进系统备份）。
final class UserDefaults: @unchecked Sendable {
    static let standard = UserDefaults()
    private let lock = NSLock()
    private var file: URL?
    private var all: [String: JSON] = [:]

    func open(_ file: URL) {
        lock.withLock {
            self.file = file
            all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: JSON].self, from: $0) } ?? [:]
        }
    }
    private func get(_ key: String) -> JSON? { lock.withLock { all[key] } }
    private func put(_ value: JSON?, _ key: String) {
        lock.withLock {
            all[key] = value
            if let file, let data = try? JSONEncoder().encode(all) { try? data.write(to: file, options: .atomic) }
        }
    }

    func object(forKey key: String) -> Any? {
        switch get(key) {
        case .bool(let v): return v
        case .int(let v): return v
        case .number(let v): return v
        case .text(let v): return v
        default: return nil
        }
    }
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func integer(forKey key: String) -> Int { object(forKey: key) as? Int ?? 0 }
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func data(forKey key: String) -> Data? { string(forKey: key).flatMap { Data(base64Encoded: $0) } }
    func stringArray(forKey key: String) -> [String]? {
        guard case .list(let list)? = get(key) else { return nil }
        return list.compactMap { if case .text(let v) = $0 { return v } else { return nil } }
    }
    func set(_ value: Bool, forKey key: String) { put(.bool(value), key) }
    func set(_ value: Int, forKey key: String) { put(.int(value), key) }
    func set(_ value: String, forKey key: String) { put(.text(value), key) }
    func set(_ value: Data, forKey key: String) { put(.text(value.base64EncodedString()), key) }
    func set(_ value: [String], forKey key: String) { put(.list(value.map { JSON.text($0) }), key) }
    func removeObject(forKey key: String) { put(nil, key) }
}
