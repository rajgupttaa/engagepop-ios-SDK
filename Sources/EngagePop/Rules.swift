import Foundation

/// Parsed `campaigns.targeting`.
struct Targeting {
    struct Frequency {
        let mode: String   // session | day | week | max | every
        let max: Int
        let stopOnConvert: Bool
    }
    struct Condition {
        let field: String  // country | device | subscribed | (page/referrer/utm_* — ignored natively)
        let op: String     // is | is_not | contains | not_contains
        let value: String
    }

    let frequency: Frequency
    let matchAll: Bool     // "all" (AND) vs "any" (OR)
    let conditions: [Condition]

    static func parse(_ v: JSONValue?) -> Targeting {
        let root = v ?? .null
        let freq = root["frequency"] ?? .null
        let frequency = Frequency(
            mode: freq.string("mode", "session"),
            max: Int(freq.double("max", 3)),
            stopOnConvert: freq.bool("stopOnConvert", true)
        )
        let conditions = (root["conditions"]?.arrayValue ?? []).compactMap { c -> Condition? in
            guard let field = c["field"]?.stringValue else { return nil }
            return Condition(field: field, op: c.string("op", "is"), value: c.string("value", ""))
        }
        return Targeting(
            frequency: frequency,
            matchAll: root.string("match", "all") != "any",
            conditions: conditions
        )
    }
}

/// Runtime facts a native app can supply for audience conditions.
struct RuleContext {
    var device: String      // mobile | tablet
    var country: String?    // ISO-2, if known
    var subscribed: Bool
    /// The identify() attribute store, for "attr:<key>" conditions.
    var attributes: [String: String] = [:]
}

/// Evaluates audience conditions. Fields a native app can't know (page, referrer,
/// utm_*) are treated as satisfied so they never silently suppress a campaign.
enum Audience {
    static func matches(_ t: Targeting, _ ctx: RuleContext) -> Bool {
        guard !t.conditions.isEmpty else { return true }
        let results = t.conditions.map { evaluate($0, ctx) }
        return t.matchAll ? results.allSatisfy { $0 } : results.contains(true)
    }

    private static func evaluate(_ c: Targeting.Condition, _ ctx: RuleContext) -> Bool {
        let actual: String
        switch c.field {
        case "device": actual = ctx.device
        case "country": actual = ctx.country ?? ""
        case "subscribed": actual = ctx.subscribed ? "yes" : "no"
        default:
            // "attr:<key>" matches the identify() store (mirrors the web
            // loader's visitorAttrs conditions). Other fields a native app
            // can't know (page/referrer/utm_*) never block.
            guard c.field.hasPrefix("attr:") else { return true }
            actual = ctx.attributes[String(c.field.dropFirst(5))] ?? ""
        }
        let expect = c.value.lowercased()
        let got = actual.lowercased()
        switch c.op {
        case "is_not": return got != expect
        case "contains": return got.contains(expect)
        case "not_contains": return !got.contains(expect)
        default: return got == expect // "is"
        }
    }
}

/// Frequency capping, persisted per campaign. Mirrors the web loader's
/// `frequencyAllows`: stop-after-convert, once-per-session/day/week, or a max
/// count. `now` + `defaults` are injectable for tests.
final class FrequencyGate {
    private let defaults: UserDefaults
    private let now: () -> Date
    // Session = process lifetime, so an in-memory set is the native analogue of
    // sessionStorage.
    private var sessionSeen: Set<Int64> = []

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    func allows(campaignID: Int64, frequency f: Targeting.Frequency) -> Bool {
        if f.stopOnConvert, defaults.bool(forKey: key("conv", campaignID)) { return false }
        switch f.mode {
        case "session":
            return !sessionSeen.contains(campaignID)
        case "day":
            return elapsedSinceLast(campaignID) >= 24 * 3600
        case "week":
            return elapsedSinceLast(campaignID) >= 7 * 24 * 3600
        case "max":
            return defaults.integer(forKey: key("count", campaignID)) < f.max
        default: // "every"
            return true
        }
    }

    func recordShow(campaignID: Int64) {
        sessionSeen.insert(campaignID)
        defaults.set(now().timeIntervalSince1970, forKey: key("last", campaignID))
        defaults.set(defaults.integer(forKey: key("count", campaignID)) + 1, forKey: key("count", campaignID))
    }

    func recordConvert(campaignID: Int64) {
        defaults.set(true, forKey: key("conv", campaignID))
    }

    private func elapsedSinceLast(_ id: Int64) -> TimeInterval {
        let last = defaults.double(forKey: key("last", id))
        if last == 0 { return .greatestFiniteMagnitude } // never shown
        return now().timeIntervalSince1970 - last
    }

    private func key(_ kind: String, _ id: Int64) -> String { "engagepop.\(kind).\(id)" }
}
