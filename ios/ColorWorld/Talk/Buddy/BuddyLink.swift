import Foundation
import Security

/// 和中转说话。App 里没有阿里云的密钥，只有配对时中转发给这台 iPad 的凭证，存在钥匙串里，可以在电脑上单独作废。
@MainActor
final class BuddyLink {
    enum Trouble: Error, Equatable {
        /// 还没配对；凭证被作废；配对码不对或过期；太快或今天太多；余额快没了；连不上；中转或 DeepSeek 出错；这一家被停用了；家长还没同意现在这版说明。
        case notPaired, revoked, stopped, agree, code, busy, money, offline, server
    }

    struct Pass: Codable, Equatable {
        let address: URL
        let token: String
    }

    private(set) var pass: Pass?
    /// 中转说这一家停用了：凭证已经扔掉。
    var onStopped: (@MainActor () -> Void)?
    private let session: URLSession
    private let keychain: Bool

    /// keychain：测试时不碰钥匙串。
    init(keychain: Bool = true, session: URLSession? = nil) {
        self.keychain = keychain
        let quiet = URLSessionConfiguration.ephemeral      // 不留缓存、不带 cookie
        quiet.timeoutIntervalForRequest = 15
        quiet.httpCookieStorage = nil
        quiet.urlCache = nil
        self.session = session ?? URLSession(configuration: quiet)
        if keychain { pass = Self.read() }
    }

    /// 家长填的地址。只收 https；模拟器里可以连这台 Mac 自己。
    nonisolated static func address(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("://") { t = "https://" + t }
        guard let parts = URLComponents(string: t), let host = parts.host, !host.isEmpty, parts.user == nil else { return nil }
        #if targetEnvironment(simulator)
        let isLocal = parts.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)
        #else
        let isLocal = false
        #endif
        guard parts.scheme == "https" || isLocal else { return nil }
        var clean = URLComponents()
        clean.scheme = parts.scheme
        clean.host = host
        clean.port = parts.port
        return clean.url
    }

    /// 装包时放进来的（relay.json，见 tools/add-course.py）：中转地址，和可有可无的一次性配对码。
    struct Packed: Equatable {
        let address: URL
        let code: String?
    }

    /// 没放、地址写得不对就是 nil，家长自己填。
    nonisolated static let builtIn: Packed? = packed(Bundle.main.url(forResource: "relay", withExtension: "json").flatMap { try? Data(contentsOf: $0) })

    nonisolated static func packed(_ data: Data?) -> Packed? {
        struct File: Decodable {
            let address: String
            let code: String?
        }
        guard let data, let file = try? JSONDecoder().decode(File.self, from: data), let place = address(file.address) else { return nil }
        let code = tidy(code: file.code ?? "")
        return Packed(address: place, code: code.count == 8 ? code : nil)
    }

    /// 配对码只有字母和数字：变大写，全角变半角，空格、横线这些都去掉。多打的不截掉，留给家长自己改。
    nonisolated static func tidy(code: String) -> String {
        let half = code.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? code
        return half.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// agreed：家长同意的是第几版说明，没同意是 nil。别人家没同意，中转不给配。
    func pair(address text: String, code: String, agreed: Int? = nil) async throws {
        guard let address = Self.address(text) else { throw Trouble.offline }
        struct Ask: Encodable {
            let code: String
            let agreed: Int?
        }
        struct Out: Decodable { let token: String }
        let out: Out = try await post("pair", Ask(code: Self.tidy(code: code), agreed: agreed), to: address, token: nil)
        let new = Pass(address: address, token: out.token)
        if keychain, !Self.write(new) { throw Trouble.server }
        pass = new
    }

    /// 演示用：当成配过对，但那头没有人。真的钥匙串在用时不许这样。
    func pretendPaired() {
        guard !keychain, let nobody = URL(string: "https://127.0.0.1:9") else { return }
        pass = Pass(address: nobody, token: "")
    }

    func forget() {
        pass = nil
        if keychain { Self.erase() }
    }

    func hello() async throws {
        struct Out: Decodable { let ok: Bool }
        let _: Out = try await send("hello", [String: String]())
    }

    /// 她刚点了小动物：先把云端叫醒、连接建好，后面的 talk 用同一个 session，就快一些。不等结果，不成就当没发生。
    @discardableResult
    func wake() -> Task<Void, Never>? {
        guard pass != nil, pretend == nil else { return nil }
        return Task { try? await self.hello() }
    }

    /// 演示用：不联网，现编一个回答。
    var pretend: (@MainActor (BuddyWire.Ask) -> BuddyWire.Answer)?

    func talk(_ ask: BuddyWire.Ask) async throws -> BuddyWire.Answer {
        if let pretend { return pretend(ask) }
        return try await send("talk", ask)
    }

    struct Notes: Decodable {
        var notes: [String] = []
        /// 记笔记也花钱，新的账一起带回来。
        var tab: String?
    }

    func notes(_ memory: BuddyWire.Memory) async throws -> Notes {
        if pretend != nil { return Notes() }
        return try await send("notes", ["memory": memory])
    }

    private func send<In: Encodable, Out: Decodable>(_ path: String, _ body: In) async throws -> Out {
        guard let pass else { throw Trouble.notPaired }
        do { return try await post(path, body, to: pass.address, token: pass.token) } catch Trouble.stopped {
            // 等回答时换过配对的，不能扔新的
            if self.pass == pass {
                forget()
                onStopped?()
            }
            throw Trouble.stopped
        }
    }

    private func post<In: Encodable, Out: Decodable>(_ path: String, _ body: In, to address: URL, token: String?) async throws -> Out {
        var request = URLRequest(url: address.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ColorWorld", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let data: Data, reply: URLResponse
        do { (data, reply) = try await session.data(for: request) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw Trouble.offline
        }
        let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
        if let trouble = Self.trouble(status, why: Self.why(data)) { throw trouble }
        do { return try JSONDecoder().decode(Out.self, from: data) } catch { throw Trouble.server }
    }

    /// 中转说的原因，一个英文词。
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

    // MARK: 钥匙串

    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.colorworld.buddy", kSecAttrAccount as String: "pass"]

    private static func read() -> Pass? {
        var out: CFTypeRef?
        let ask = query.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Pass.self, from: data)
    }

    private static func write(_ pass: Pass) -> Bool {
        guard let data = try? JSONEncoder().encode(pass) else { return false }
        erase()
        // 只留在这台 iPad，不跟着备份走
        let item = query.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func erase() { SecItemDelete(query as CFDictionary) }
}
