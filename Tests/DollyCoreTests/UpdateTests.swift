import CryptoKit
import XCTest
@testable import DollyCore
@testable import DollyShared

final class UpdateTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("DollyUpdateTests-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try fm.removeItem(at: dir) }

    private func answer(tag: String = "v9.9.0", url: String = "https://example.com/Dolly-9.9.0.dmg", digest: String? = "sha256:AB") -> Data {
        let asset: [String: Any] = ["name": "Dolly-9.9.0.dmg", "browser_download_url": url, "digest": digest ?? NSNull()]
        return try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "body": "notes", "html_url": "https://example.com", "assets": [asset]])
    }

    func testReleaseParsing() throws {
        let release = try DollyRelease(github: answer())
        XCTAssertEqual(release.version, "9.9.0")
        XCTAssertEqual(release.sha256, "ab")
        XCTAssertThrowsError(try DollyRelease(github: answer(digest: nil))) // nothing to verify the image with
        XCTAssertThrowsError(try DollyRelease(github: answer(url: "http://example.com/a.dmg")))
        XCTAssertThrowsError(try DollyRelease(github: Data("{}".utf8)))
        XCTAssertTrue(DollyRelease.isNewer("0.10.0", than: "0.9.1"))
        XCTAssertFalse(DollyRelease.isNewer("0.3.0", than: "0.3.0"))
        XCTAssertFalse(DollyRelease.isNewer("0.2.9", than: "0.3.0"))
    }

    func testChangelogText() throws {
        let json = #"[{"version":"3.0","changes":[{"kind":"fixed","text":{"en":"C","ru":"В"}}]},{"version":"2.0","changes":[{"kind":"added","text":{"en":"B"}}]},{"version":"1.0","changes":[{"kind":"added","text":{"en":"A"}}]}]"#
        let entries = try ChangelogEntry.decode(Data(json.utf8))
        let text = ChangelogEntry.text(entries, after: "1.0", upTo: "3.0", language: "ru")
        XCTAssertTrue(text.contains("• В"))
        XCTAssertTrue(text.contains("• B")) // English when the language is missing
        XCTAssertFalse(text.contains("• A"))
        XCTAssertFalse(ChangelogEntry.text(entries, after: nil, upTo: "3.0", language: "en").contains("• B"))
    }

    func testBundledChangelogIsComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let entries = try ChangelogEntry.decode(Data(contentsOf: root.appendingPathComponent("Resources/changelog.json")))
        let version = NSDictionary(contentsOf: root.appendingPathComponent("Resources/Info.plist"))?["CFBundleShortVersionString"] as? String
        XCTAssertEqual(entries.first?.version, version)
        for change in entries.flatMap(\.changes) { XCTAssertEqual(Set(change.text.keys), Set(["ru", "en", "zh-Hans", "ja", "pt-BR", "es"])) }
    }

    private func makeDolly(_ version: String, in folder: URL, id: String = "test.dolly.self") throws -> URL {
        let app = folder.appendingPathComponent("Dolly.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Dolly", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try fm.copyItem(at: Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DollyLauncher"),
                        to: app.appendingPathComponent("Contents/MacOS/Dolly"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    private func run(_ tool: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, tool)
    }

    func testInstallsOnlyTheVerifiedImage() throws {
        let old = dir.appendingPathComponent("old"), new = dir.appendingPathComponent("new")
        let app = try makeDolly("1.0", in: old)
        _ = try makeDolly("9.9.0", in: new)
        let image = dir.appendingPathComponent("Dolly.dmg")
        try run("/usr/bin/hdiutil", "create", "-srcfolder", new.path, "-fs", "HFS+", "-format", "UDZO", image.path)
        func version() -> String? { BundleMirror.version(of: app)?["CFBundleShortVersionString"] }
        let sha = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()

        XCTAssertThrowsError(try DollyRelease(github: answer(digest: "sha256:00")).install(image: image, over: app))
        XCTAssertThrowsError(try DollyRelease(github: answer(tag: "v9.9.1", digest: "sha256:\(sha)")).install(image: image, over: app))
        XCTAssertEqual(version(), "1.0")
        try DollyRelease(github: answer(digest: "sha256:\(sha)")).install(image: image, over: app)
        XCTAssertEqual(version(), "9.9.0")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: old.path), ["Dolly.app"]) // no leftovers
    }

    func testWatcherService() throws {
        var calls: [[String]] = []
        func service(_ path: String, works: Bool = true) -> WatcherService {
            var s = WatcherService(executable: URL(fileURLWithPath: path), folder: dir)
            s.launchctl = { calls.append($0); return works || $0[0] == "bootout" }
            return s
        }
        XCTAssertThrowsError(try service("/A/Dolly", works: false).install())
        XCTAssertFalse(service("/A/Dolly").isInstalled)
        calls = []
        try service("/A/Dolly").install()
        try service("/A/Dolly").install()
        XCTAssertEqual(calls.map(\.[0]), ["bootout", "bootstrap"]) // the second time nothing changed
        try service("/B/Dolly").install() // Dolly was moved
        XCTAssertEqual(calls.count, 4)
        XCTAssertEqual((NSDictionary(contentsOf: service("/").plistURL)?["ProgramArguments"] as? [String])?.first, "/B/Dolly")
        try service("/B/Dolly").remove()
        XCTAssertFalse(service("/B/Dolly").isInstalled)
    }
}
