import Foundation

/// 随便什么 JSON。看不懂也能原样存下、原样带回去。
indirect enum JSON: Codable, Equatable {
    case null, bool(Bool), int(Int), number(Double), text(String), list([JSON]), object([String: JSON])

    init(from decoder: Decoder) throws {
        let one = try decoder.singleValueContainer()
        if one.decodeNil() { self = .null }
        else if let v = try? one.decode(Bool.self) { self = .bool(v) }
        else if let v = try? one.decode(Int.self) { self = .int(v) }
        else if let v = try? one.decode(Double.self) { self = .number(v) }
        else if let v = try? one.decode(String.self) { self = .text(v) }
        else if let v = try? one.decode([JSON].self) { self = .list(v) }
        else { self = .object(try one.decode([String: JSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var one = encoder.singleValueContainer()
        switch self {
        case .null: try one.encodeNil()
        case .bool(let v): try one.encode(v)
        case .int(let v): try one.encode(v)
        case .number(let v): try one.encode(v)
        case .text(let v): try one.encode(v)
        case .list(let v): try one.encode(v)
        case .object(let v): try one.encode(v)
        }
    }

    var object: [String: JSON]? {
        guard case .object(let all) = self else { return nil }
        return all
    }

    var count: Int? {
        switch self {
        case .int(let v): return v
        case .number(let v): return Int(exactly: v.rounded())
        default: return nil
        }
    }
}
