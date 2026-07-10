import Foundation

/// A/B test model parsed from `config.ab`.
struct ABTest {
    struct Variant {
        let key: String
        let split: Int
        /// Holdout arm: measured (exposure impression) but never rendered.
        var holdout: Bool = false
        let config: JSONValue? // nil = inherit the base config
    }
    let variants: [Variant]

    static func parse(_ v: JSONValue?) -> ABTest? {
        guard let list = v?["variants"]?.arrayValue, list.count >= 2 else { return nil }
        let variants = list.compactMap { item -> Variant? in
            guard let key = item["key"]?.stringValue else { return nil }
            return Variant(
                key: key,
                split: Int(item.double("split", 0)),
                holdout: item.bool("holdout", false),
                config: item["config"].flatMap { if case .null = $0 { return nil } else { return $0 } }
            )
        }
        return variants.count >= 2 ? ABTest(variants: variants) : nil
    }
}

/// Deterministic variant bucketing — identical to the web loader's `pickVariant`
/// (djb2-style hash of `visitorId:campaignId`, then cumulative-split walk) so a
/// device always sees the same variant, and web + native agree.
enum VariantPicker {
    static func pick(visitorID: String, campaignID: Int64, variants: [ABTest.Variant]) -> ABTest.Variant? {
        guard !variants.isEmpty else { return nil }
        let total = variants.reduce(0) { $0 + max(0, $1.split) }
        guard total > 0 else { return variants.first }

        var h: Int32 = 0
        for scalar in (visitorID + ":" + String(campaignID)).unicodeScalars {
            h = (h &<< 5) &- h &+ Int32(truncatingIfNeeded: scalar.value)
        }
        let bucket = abs(Int(h)) % total

        var cumulative = 0
        for v in variants {
            cumulative += max(0, v.split)
            if bucket < cumulative { return v }
        }
        return variants.last
    }
}
