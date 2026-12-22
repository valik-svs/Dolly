import XCTest
@testable import DollyCore
@testable import DollyShared

/// Builds real shortcuts for a throwaway app in a temporary folder.
final class BuilderTests: XCTestCase {
    private var dir: URL!
    private var builder: ShortcutBuilder!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("DollyTests-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let launcher = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("DollyLauncher")
        builder = ShortcutBuilder(launcherURL: launcher)
        builder.registersWithLaunchServices = false
    }

    override func tearDownWithError() throws { try fm.removeItem(at: dir) }

    private func makeApp(_ name: String = "Probe", executable: Bool = true) throws -> URL {
        let app = dir.appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "test.dolly.probe", "CFBundleExecutable": name,
                                   "CFBundleName": name, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        if executable {
            // A script: macOS kills copies of its own binaries such as /bin/echo.
            let binary = macOS.appendingPathComponent(name)
            try Data("#!/bin/sh\necho \"$@\"\n".utf8).write(to: binary)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }
        return app
    }

    private func spec(_ name: String, target: String = "/bin/echo", kind: ShortcutKind = .command) -> ShortcutSpec {
        var s = ShortcutSpec()
        s.name = name
        s.kind = kind
        s.targetPath = target
        s.outputDirectory = dir.appendingPathComponent("out").path
        return s
    }

    private func config(_ url: URL) throws -> LauncherConfig {
        try JSONDecoder().decode(LauncherConfig.self, from: Data(
            contentsOf: url.appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)")))
    }

    private func bundleID(_ url: URL) -> String? {
        NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    private func outputs() throws -> [String] {
        try fm.contentsOfDirectory(atPath: dir.appendingPathComponent("out").path).sorted()
    }

    private func launch(_ url: URL) throws -> (status: Int32, reason: Process.TerminationReason, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = url.appendingPathComponent("Contents/MacOS/DollyLauncher")
        process.environment = ProcessInfo.processInfo.environment.merging(["DOLLY_NO_ALERT": "1"]) { $1 }
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: watchdog)
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        watchdog.cancel()
        return (process.terminationStatus, process.terminationReason, output)
    }

    // MARK: Updates of the original

    /// Releases a new version of a test app: other binary name, a new framework, a removed resource.
    private func release(_ app: URL, _ version: String, executable: String = "Probe") throws {
        let contents = app.appendingPathComponent("Contents")
        try? fm.removeItem(at: contents.appendingPathComponent("MacOS"))
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let binary = contents.appendingPathComponent("MacOS/\(executable)")
        try Data("#!/bin/sh\necho version \(version)\n".utf8).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        try? fm.removeItem(at: contents.appendingPathComponent("Frameworks"))
        try? fm.removeItem(at: contents.appendingPathComponent("Resources"))
        try fm.createDirectory(at: contents.appendingPathComponent("Frameworks/\(version).framework"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try Data(version.utf8).write(to: contents.appendingPathComponent("Resources/only-\(version).txt"))
        let info: [String: Any] = ["CFBundleIdentifier": "test.dolly.probe", "CFBundleExecutable": executable, "CFBundleName": "Probe",
                                   "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "CFBundleVersion": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
    }

    func testShortcutFollowsUpdatedOriginal() throws {
        for strategy in [BundleStrategy.symlink, .clone] {
            let app = try makeApp("Updating")
            try release(app, "1.0")
            var s = spec("Follow \(strategy)", target: app.path, kind: .app)
            s.bundleStrategy = strategy
            let url = try builder.build(s)
            XCTAssertFalse(BundleMirror.isOutdated(bundle: url, config: try config(url)))
            XCTAssertEqual(try launch(url).output, "version 1.0\n")

            try release(app, "2.0", executable: "Renamed")
            XCTAssertTrue(BundleMirror.isOutdated(bundle: url, config: try config(url)))
            s.builtPath = url.path
            let outdated = try XCTUnwrap([s].outdatedClones().first)
            XCTAssertEqual([outdated.oldVersion, outdated.newVersion], ["1.0", "2.0"])
            XCTAssertFalse(outdated.isSettled())
            XCTAssertTrue(outdated.isSettled(now: Date().addingTimeInterval(120)))
            XCTAssertEqual(try launch(url).output, "version 2.0\n", "\(strategy)")
            XCTAssertTrue([s].outdatedClones().isEmpty)
            XCTAssertEqual(BundleMirror.version(of: url)?["CFBundleShortVersionString"], "2.0")
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: url.appendingPathComponent("Contents/Frameworks").path), ["2.0.framework"])
            let resources = try fm.contentsOfDirectory(atPath: url.appendingPathComponent("Contents/Resources").path)
            XCTAssertTrue(resources.contains("only-2.0.txt"))
            XCTAssertFalse(resources.contains("only-1.0.txt"))
            XCTAssertTrue(resources.contains("DollyIcon.icns"))

            // The original disappears while being replaced: not an update, and clones keep working.
            try fm.removeItem(at: app)
            XCTAssertFalse(BundleMirror.isOutdated(bundle: url, config: try config(url)))
            XCTAssertEqual(try launch(url).status, strategy == .clone ? 0 : 1)
        }
    }

    func testUpdateKeepsVersionSetByUser() throws {
        let app = try makeApp("Pinned")
        try release(app, "1.0")
        var s = spec("Pinned clone", target: app.path, kind: .app)
        s.infoPlistOverridesText = "CFBundleShortVersionString=mine"
        let url = try builder.build(s)
        XCTAssertFalse(BundleMirror.isOutdated(bundle: url, config: try config(url)))
        try release(app, "2.0")
        XCTAssertEqual(try launch(url).output, "version 2.0\n")
        XCTAssertEqual(BundleMirror.version(of: url), ["CFBundleShortVersionString": "mine", "CFBundleVersion": "2.0"])
        XCTAssertFalse(BundleMirror.isOutdated(bundle: url, config: try config(url)))
    }

    // MARK: Replacing bundles

    func testFailedRebuildKeepsOldShortcut() throws {
        var s = spec("Keep")
        s.argumentsText = "old"
        let url = try builder.build(s)
        s.argumentsText = #""open"#
        XCTAssertThrowsError(try builder.build(s, replacing: url))
        XCTAssertEqual(try config(url).arguments, ["old"])

        s.name = "Renamed"
        XCTAssertThrowsError(try builder.build(s, replacing: url))
        XCTAssertEqual(try outputs(), ["Keep.app"])
    }

    func testFailedInstallRestoresOldShortcut() throws {
        let url = try builder.build(spec("Keep"))
        XCTAssertThrowsError(try builder.install(dir.appendingPathComponent("missing.app"), at: url))
        XCTAssertTrue(ShortcutBuilder.isDollyShortcut(url))
        XCTAssertEqual(try outputs(), ["Keep.app"])
    }

    func testRefusesToTurnAppShortcutIntoAnotherKind() throws {
        let app = try makeApp().path
        var s = spec("App", target: app, kind: .app)
        let url = try builder.build(s)
        for kind in [ShortcutKind.file, .command] {
            s.kind = kind
            XCTAssertThrowsError(try builder.build(s, replacing: url)) {
                guard case BuildError.appNeedsAppKind = $0 else { return XCTFail("\($0)") }
            }
        }
        XCTAssertEqual(try config(url).kind, .appDock) // the working shortcut is untouched
        s.kind = .file
        s.openWithAppPath = "/System/Applications/TextEdit.app"
        XCTAssertFalse(s.needsAppKind)
    }

    func testRebuildAndRename() throws {
        var s = spec("One")
        let first = try builder.build(s)
        s.argumentsText = "new"
        XCTAssertEqual(try config(builder.build(s, replacing: first)).arguments, ["new"])
        s.name = "ONE" // letter case only: same file on a case-insensitive volume
        let second = try builder.build(s, replacing: first)
        XCTAssertEqual(try outputs(), ["ONE.app"])
        s.name = "Two"
        try builder.build(s, replacing: second)
        XCTAssertEqual(try outputs(), ["Two.app"])
    }

    func testDoesNotOverwriteOtherBundles() throws {
        var a = spec("Same"), b = spec("Same")
        a.argumentsText = "a"
        b.argumentsText = "b"
        let url = try builder.build(a)
        XCTAssertThrowsError(try builder.build(b)) {
            guard case BuildError.nameTaken = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try config(url).arguments, ["a"])
        try builder.build(b, overwrite: true)
        XCTAssertEqual(try config(url).arguments, ["b"])

        let foreign = dir.appendingPathComponent("out/Foreign.app")
        try fm.createDirectory(at: foreign, withIntermediateDirectories: true)
        XCTAssertThrowsError(try builder.build(spec("Foreign"), overwrite: true))
        XCTAssertTrue(fm.fileExists(atPath: foreign.path))
    }

    func testListKeepsBundlesAndDataApart() {
        var a = spec("Same", kind: .app), b = spec("Same", kind: .app)
        a.dataPath = [a].dataPath(for: a)
        XCTAssertEqual(a.dataPath, ShortcutSpec.defaultDataPath(for: "Same"))
        XCTAssertEqual([a, b].dataPath(for: b), a.dataPath + " 2")
        b.dataPath = "/custom"
        XCTAssertEqual([a, b].dataPath(for: b), "/custom")

        a.builtPath = "/x/Same.app"
        XCTAssertEqual([a, b].ownedBundle(of: a)?.path, "/x/Same.app")
        b.builtPath = "/x/same.app"
        XCTAssertNil([a, b].ownedBundle(of: a))
    }

    // MARK: Bundle ID and data

    /// macOS keeps the permissions of a clone as long as its launcher satisfies the same requirement.
    func testLauncherKeepsItsIdentityBetweenVersions() throws {
        func codesign(_ args: String...) throws -> (Int32, String) {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            p.arguments = args
            p.standardOutput = pipe
            p.standardError = pipe
            try p.run()
            let out = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: out, as: UTF8.self))
        }
        // The launcher alone, away from the bundle around it.
        func launcher(_ app: URL, _ copy: String) throws -> String {
            let url = dir.appendingPathComponent(copy)
            try fm.copyItem(at: app.appendingPathComponent("Contents/MacOS/DollyLauncher"), to: url)
            return url.path
        }
        let mine = spec("Tool"), other = spec("Other")
        let first = try launcher(builder.build(mine), "first")
        // A "new version" of the launcher: any other executable will do.
        builder.launcherURL = URL(fileURLWithPath: "/usr/bin/true")
        let second = try launcher(builder.build(mine, replacing: mine.bundleURL), "second")
        let foreign = try launcher(builder.build(other), "foreign")
        XCTAssertNotEqual(try Data(contentsOf: URL(fileURLWithPath: first)), try Data(contentsOf: URL(fileURLWithPath: second)))

        let details = try codesign("-d", "-r-", first).1
        let requirement = try XCTUnwrap(details.components(separatedBy: "designated => ").last?.components(separatedBy: "\n").first)
        XCTAssertFalse(requirement.contains("cdhash"), requirement)
        XCTAssertEqual(try codesign("-v", "-R=\(requirement)", first).0, 0)
        XCTAssertEqual(try codesign("-v", "-R=\(requirement)", second).0, 0)
        XCTAssertNotEqual(try codesign("-v", "-R=\(requirement)", foreign).0, 0)
    }

    func testBundleIDs() throws {
        let app = try makeApp().path
        func id(_ name: String) throws -> String? { try bundleID(builder.build(spec(name, target: app, kind: .app), overwrite: true)) }
        XCTAssertEqual(try id("Probe Work"), "test.dolly.probe.dolly.Probe-Work")
        let work = try XCTUnwrap(id("Probe Работа"))
        XCTAssertNotEqual(work, try id("Probe Личное"))
        XCTAssertEqual(work, try id("Probe Работа"))
        XCTAssertNotNil(work.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression), work)
    }

    func testAutomaticModeKeepsRealHome() throws {
        var s = spec("Auto", target: try makeApp().path, kind: .app)
        let automatic = try config(builder.build(s))
        XCTAssertFalse(automatic.homeOverride)
        XCTAssertNil(automatic.environment["HOME"])

        s.name = "Home"
        s.dataMode = .homeOverride
        s.dataPath = dir.appendingPathComponent("home").path
        let url = try builder.build(s)
        XCTAssertEqual(try config(url).environment["HOME"], s.dataPath)

        // Built before "automatic" changed its meaning: keeps its data folder.
        s.dataMode = .automatic
        s.builtPath = url.path
        s.pinLegacyDataMode()
        XCTAssertEqual(s.dataMode, .homeOverride)
        var new = spec("Auto", target: s.targetPath, kind: .app)
        new.builtPath = dir.appendingPathComponent("out/Auto.app").path
        new.pinLegacyDataMode()
        XCTAssertEqual(new.dataMode, .automatic)
    }

    // MARK: Launcher

    func testLauncherRunsCommandAndDockApp() throws {
        var s = spec("Echo")
        s.argumentsText = #"hello "two words""#
        XCTAssertEqual(try launch(builder.build(s)).output, "hello two words\n")
        s = spec("Dock", target: try makeApp().path, kind: .app)
        s.argumentsText = "from dock"
        XCTAssertEqual(try launch(builder.build(s)).output, "from dock\n")
    }

    /// Errors arrive in a LaunchServices callback; the alert must still be on the main thread (70 = it was not).
    func testLauncherReportsAsyncErrorsOnMainThread() throws {
        let broken = try makeApp("Broken", executable: false).path
        var system = spec("System", target: broken, kind: .app)
        system.launchMode = .system
        var file = spec("File", target: "/etc/hosts", kind: .file)
        file.openWithAppPath = broken
        for s in [system, file] {
            let result = try launch(builder.build(s))
            XCTAssertEqual(result.reason, .exit, s.name)
            XCTAssertEqual(result.status, 1, "\(s.name): \(result.output)")
            XCTAssertTrue(result.output.hasPrefix("DollyLauncher: "), result.output)
        }
    }
}
