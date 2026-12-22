import XCTest
@testable import DollyCore
@testable import DollyShared

final class ParsersTests: XCTestCase {
    func testSplitArguments() throws {
        XCTAssertEqual(try Parsers.splitArguments(#"--a 1 "two words" 'x y' back\ slash"#),
                       ["--a", "1", "two words", "x y", "back slash"])
        XCTAssertEqual(try Parsers.splitArguments("   "), [])
        XCTAssertEqual(try Parsers.splitArguments(#"--empty """#), ["--empty", ""])
        XCTAssertThrowsError(try Parsers.splitArguments(#""open"#))
    }

    func testEnvironment() throws {
        let env = try Parsers.parseEnvironment(#"Key1=Val1; Key2="Val 2; still 2"\#nKEY3 = x=y"#)
        XCTAssertEqual(env, ["Key1": "Val1", "Key2": "Val 2; still 2", "KEY3": "x=y"])
        XCTAssertThrowsError(try Parsers.parseEnvironment("NOEQUALS"))
    }

    func testPlistOverrides() throws {
        let o = try Parsers.parsePlistOverrides(#"LSUIElement=1; NSX=true; Name=Foo; Q="true"; F=1.5"#)
        XCTAssertEqual(o["LSUIElement"] as? Int, 1)
        XCTAssertEqual(o["NSX"] as? Bool, true)
        XCTAssertEqual(o["Name"] as? String, "Foo")
        XCTAssertEqual(o["Q"] as? String, "true")
        XCTAssertEqual(o["F"] as? Double, 1.5)
    }

    func testIcnsHeader() throws {
        var spec = ShortcutSpec()
        spec.targetPath = "/System/Applications/Calculator.app"
        spec.label.text = "GG"
        let data = try IconRenderer.icnsData(for: spec)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "icns")
        let len = data[4..<8].reduce(0) { $0 << 8 | UInt32($1) }
        XCTAssertEqual(Int(len), data.count)
    }
}

final class InspectorTests: XCTestCase {
    func testPlatformApp() throws {
        let info = try XCTUnwrap(AppInspector.inspect("/System/Applications/Calculator.app"))
        XCTAssertTrue(info.isPlatformApp)
        XCTAssertTrue(info.isSandboxed)
        XCTAssertEqual(info.engine, .native)
    }

    func testInstalledEngines() throws {
        let expected: [String: AppInfo.Engine] = [
            "/Applications/Claude.app": .chromium,
            "/Applications/Google Chrome.app": .chromium,
            "/Applications/Brave Browser.app": .chromium,
            "/Applications/Firefox.app": .firefox,
        ]
        for (path, engine) in expected where FileManager.default.fileExists(atPath: path) {
            XCTAssertEqual(AppInspector.inspect(path)?.engine, engine, path)
        }
    }
}

final class MirrorTests: XCTestCase {
    func testRelativePath() {
        let r = BundleMirror.relativePath(from: URL(fileURLWithPath: "/a/X.app/Contents/Resources/en.lproj"),
                                          to: URL(fileURLWithPath: "/a/X.app/Contents/Dolly/Y.app/Contents/Resources/en.lproj/f"))
        XCTAssertEqual(r, "../../Dolly/Y.app/Contents/Resources/en.lproj/f")
    }
}

final class SpecDecodingTests: XCTestCase {
    func testPartialSpecDecodes() throws {
        let json = #"{"kind":"command","name":"X","targetPath":"/bin/echo","label":{"text":"T"}}"#
        let spec = try JSONDecoder().decode(ShortcutSpec.self, from: Data(json.utf8))
        XCTAssertEqual(spec.kind, .command)
        XCTAssertEqual(spec.label.text, "T")
        XCTAssertEqual(spec.label.form, TagForm())
        XCTAssertEqual(spec.outputDirectory, ShortcutSpec.defaultOutputDirectory)
    }
}
