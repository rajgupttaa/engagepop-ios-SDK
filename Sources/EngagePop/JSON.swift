import Foundation

/// A tolerant JSON value used to decode the dynamic campaign `config` document
/// (a Puck tree whose block props vary by type). Typed accessors keep the
/// renderer readable without a giant Codable hierarchy.
indirect enum JSONValue: Decodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let o = try? c.decode([String: JSONValue].self) {
            self = .object(o)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .null
        }
    }

    // MARK: - Accessors

    subscript(_ key: String) -> JSONValue? {
        if case let .object(o) = self { return o[key] }
        return nil
    }

    var stringValue: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case let .number(n): return n
        case let .string(s): return Double(s)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case let .bool(b): return b
        case let .number(n): return n != 0
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case let .array(a) = self { return a }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case let .object(o) = self { return o }
        return nil
    }

    /// String with a default, tolerating numbers.
    func string(_ key: String, _ fallback: String = "") -> String {
        self[key]?.stringValue ?? fallback
    }

    func double(_ key: String, _ fallback: Double) -> Double {
        self[key]?.doubleValue ?? fallback
    }

    func bool(_ key: String, _ fallback: Bool) -> Bool {
        self[key]?.boolValue ?? fallback
    }
}
