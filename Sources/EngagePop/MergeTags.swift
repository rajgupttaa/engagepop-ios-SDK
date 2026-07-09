import Foundation

/// Resolves `{{ variable | fallback }}` tags against the identify store — the
/// native equivalent of the web loader's `applyVars`. Same syntax and regex as
/// the builder + web loader so text renders identically.
enum MergeTags {
    // Mirrors the one canonical regex used across the web codebase.
    private static let pattern = "\\{\\{\\s*([a-zA-Z][\\w-]*)\\s*(?:\\|([^}]*))?\\}\\}"
    private static let regex = try? NSRegularExpression(pattern: pattern)

    static func resolve(_ text: String, attributes: [String: String]) -> String {
        guard let regex = regex, text.contains("{{") else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let key = ns.substring(with: match.range(at: 1))
            let fallback = match.range(at: 2).location != NSNotFound
                ? ns.substring(with: match.range(at: 2))
                : ""
            let value = attributes[key]
            result += (value?.isEmpty == false) ? value! : fallback
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
