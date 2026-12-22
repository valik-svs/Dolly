import DollyShared
import Foundation

public enum ParseError: LocalizedError, Equatable {
    case unterminatedQuote(String)
    case missingEquals(String)

    public var errorDescription: String? {
        switch self {
        case .unterminatedQuote(let s): return L("Незакрытая кавычка: %@", s)
        case .missingEquals(let s): return L("Ожидается КЛЮЧ=значение, а не: %@", s)
        }
    }
}

public enum Parsers {
    /// Shell-like split: whitespace separates, "double" and 'single' quotes group, backslash escapes.
    public static func splitArguments(_ text: String) throws -> [String] {
        try split(text, separators: { $0.isWhitespace })
    }

    /// `KEY=VALUE; KEY2="value with ; and spaces"` (semicolons or newlines separate pairs).
    public static func parseEnvironment(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for pair in try keyValuePairs(text) { result[pair.key] = pair.value }
        return result
    }

    /// `LSUIElement=1; NSDisableX=true; Name=Foo` -> typed plist values.
    public static func parsePlistOverrides(_ text: String) throws -> [String: Any] {
        var result: [String: Any] = [:]
        for pair in try keyValuePairs(text) { result[pair.key] = typedValue(pair.value, wasQuoted: pair.quoted) }
        return result
    }

    static func typedValue(_ raw: String, wasQuoted: Bool) -> Any {
        if wasQuoted { return raw }
        switch raw.lowercased() {
        case "true", "yes": return true
        case "false", "no": return false
        default: break
        }
        if let i = Int(raw) { return i }
        if let d = Double(raw), raw.contains(".") { return d }
        return raw
    }

    struct Pair { var key: String; var value: String; var quoted: Bool }

    static func keyValuePairs(_ text: String) throws -> [Pair] {
        // Split into entries on ; or newline outside quotes, keeping quotes for the value parse.
        var entries: [String] = []
        var current = ""
        var quote: Character?
        var escape = false
        for ch in text {
            if escape { current.append(ch); escape = false; continue }
            if ch == "\\" { current.append(ch); escape = true; continue }
            if let q = quote {
                if ch == q { quote = nil }
                current.append(ch)
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); continue }
            if ch == ";" || ch == "\n" {
                entries.append(current); current = ""; continue
            }
            current.append(ch)
        }
        if quote != nil { throw ParseError.unterminatedQuote(text) }
        entries.append(current)

        var pairs: [Pair] = []
        for entry in entries {
            let trimmed = entry.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let eq = trimmed.firstIndex(of: "=") else { throw ParseError.missingEquals(trimmed) }
            let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
            let rawValue = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key.isEmpty { throw ParseError.missingEquals(trimmed) }
            let quoted = rawValue.first == "\"" || rawValue.first == "'"
            let parts = try split(rawValue, separators: { _ in false })
            pairs.append(Pair(key: key, value: parts.joined(), quoted: quoted))
        }
        return pairs
    }

    static func split(_ text: String, separators: (Character) -> Bool) throws -> [String] {
        var result: [String] = []
        var current = ""
        var hasToken = false
        var quote: Character?
        var escape = false
        for ch in text {
            if escape { current.append(ch); escape = false; hasToken = true; continue }
            if let q = quote {
                if ch == q { quote = nil }
                else if ch == "\\" && q == "\"" { escape = true }
                else { current.append(ch) }
                continue
            }
            if ch == "\\" { escape = true; continue }
            if ch == "\"" || ch == "'" { quote = ch; hasToken = true; continue }
            if separators(ch) {
                if hasToken { result.append(current); current = ""; hasToken = false }
                continue
            }
            current.append(ch); hasToken = true
        }
        if quote != nil { throw ParseError.unterminatedQuote(text) }
        if escape { current.append("\\") }
        if hasToken { result.append(current) }
        return result
    }
}
