import XCTest
@testable import DollyShared

final class LocalizationTests: XCTestCase {
    /// Every L("...") in the sources has a translation in every language, with the same placeholders.
    func testTranslationsAreComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var keys = Set(L10n.launcherKeys)
        let pattern = try NSRegularExpression(pattern: #"\bL\(("(?:[^"\\]|\\.)*")"#)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let literal = String(text[Range(match.range(at: 1), in: text)!])
                keys.insert(try JSONDecoder().decode(String.self, from: Data(literal.utf8)))
            }
        }
        XCTAssertGreaterThan(keys.count, 200)
        func placeholders(_ s: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: #"%(\d\$)?@"#)
            return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }.sorted()
        }
        let folder = root.appendingPathComponent("Resources/Localizations")
        let languages = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        XCTAssertEqual(languages.count, 5)
        for language in languages {
            let table = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: language))
            XCTAssertEqual(keys.subtracting(table.keys), [], language.lastPathComponent)
            XCTAssertEqual(Set(table.keys).subtracting(keys), [], "unused in \(language.lastPathComponent)")
            for (key, value) in table { XCTAssertEqual(placeholders(key), placeholders(value), "\(language.lastPathComponent): \(key)") }
        }
    }

    func testFormatting() {
        XCTAssertEqual(L("нет перевода 100%"), "нет перевода 100%")
        L10n.table = ["a %1$@ b %2$@": "%2$@ then %1$@"]
        defer { L10n.table = [:] }
        XCTAssertEqual(L("a %1$@ b %2$@", "1", "2"), "2 then 1")
    }
}
