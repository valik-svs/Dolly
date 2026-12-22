import AppKit
import CoreServices
import CryptoKit
import DollyShared
import Foundation

public enum BuildError: LocalizedError {
    case emptyName
    case missingTarget(String)
    case notAnApp(String)
    case launcherMissing
    case notADollyShortcut(String)
    case nameTaken(String)
    case iconRenderFailed
    case invalidField(String, Error)
    case executableNameClash
    case platformAppInDockMode
    case appNeedsAppKind(String)
    case signingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName: return L("Не задано имя клона.")
        case .missingTarget(let p): return L("Цель не найдена: %@", p)
        case .notAnApp(let p): return L("Это не приложение (.app): %@", p)
        case .launcherMissing: return L("В Dolly.app нет DollyLauncher. Пересоберите приложение.")
        case .notADollyShortcut(let p): return L("%@ уже существует и создан не Dolly. Выберите другое имя или папку.", p)
        case .nameTaken(let p): return L("%@ уже занят другим клоном. Выберите другое имя или папку.", p)
        case .iconRenderFailed: return L("Не удалось нарисовать иконку.")
        case .invalidField(let f, let e): return "\(f): \(e.localizedDescription)"
        case .executableNameClash: return L("Исполняемый файл приложения называется %@: такое не поддерживается.", LauncherConfig.launcherName)
        case .platformAppInDockMode: return L("macOS не даёт запускать системные приложения Apple из другого бандла (launch constraints). Используйте системный запуск.")
        case .signingFailed(let m): return L("Не удалось подписать клон: %@", m)
        case .appNeedsAppKind(let p): return L("%@ — приложение. Клон файла или команды не запустит отдельный экземпляр.", p)
        }
    }
}

public struct ShortcutBuilder {
    public var launcherURL: URL
    /// Off in tests, so throwaway bundles do not end up in the LaunchServices database.
    public var registersWithLaunchServices = true
    let fm = FileManager.default

    public init(launcherURL: URL) { self.launcherURL = launcherURL }

    /// Finds the launcher next to the running executable or in the app's Resources.
    public static func locateLauncher() -> URL? {
        let candidates = [
            Bundle.main.url(forResource: LauncherConfig.launcherName, withExtension: nil),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(LauncherConfig.launcherName),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Writes (or rewrites) the shortcut bundle. Returns its URL.
    ///
    /// `previous` is where this same shortcut was built before; it is replaced or, after a rename, removed.
    /// Any other Dolly shortcut at the destination is an error unless `overwrite` is set.
    /// Existing bundles are only touched once the new one is complete.
    @discardableResult
    public func build(_ spec: ShortcutSpec, replacing previous: URL? = nil, overwrite: Bool = false) throws -> URL {
        guard !ShortcutSpec.safeFileName(spec.name).isEmpty else { throw BuildError.emptyName }
        guard fm.isExecutableFile(atPath: launcherURL.path) else { throw BuildError.launcherMissing }
        let target = (spec.targetPath as NSString).expandingTildeInPath
        guard !target.isEmpty, fm.fileExists(atPath: target) else { throw BuildError.missingTarget(spec.targetPath) }

        guard !spec.needsAppKind else { throw BuildError.appNeedsAppKind(target) }

        let dest = spec.bundleURL
        // Also true for a rename that only changes letter case on a case-insensitive volume.
        let replacesPrevious = previous.map { Self.isSameItem($0, dest) } ?? false
        if itemExists(at: dest) {
            guard Self.isDollyShortcut(dest) else { throw BuildError.notADollyShortcut(dest.path) }
            guard replacesPrevious || overwrite else { throw BuildError.nameTaken(dest.path) }
        }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Build in a temp sibling and move into place, so a failure leaves nothing half-written.
        let staging = dest.deletingLastPathComponent()
            .appendingPathComponent(".dolly-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: staging) }

        var config: LauncherConfig
        var info: [String: Any]
        switch spec.kind {
        case .app where spec.launchMode == .dock:
            (config, info) = try buildDockApp(spec, target: target, into: staging)
        case .app:
            (config, info) = try buildWrapper(spec, target: target, kind: .appSystem, into: staging)
        case .file:
            (config, info) = try buildWrapper(spec, target: target, kind: .file, into: staging)
        case .command:
            (config, info) = try buildWrapper(spec, target: target, kind: .command, into: staging)
        }

        do {
            for (k, v) in try Parsers.parsePlistOverrides(spec.infoPlistOverridesText) { info[k] = v }
        } catch { throw BuildError.invalidField(L("Переопределения Info.plist"), error) }

        config.messages = L10n.table.filter { L10n.launcherKeys.contains($0.key) }

        let contents = staging.appendingPathComponent("Contents")
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("APPL????".utf8).write(to: contents.appendingPathComponent("PkgInfo"))

        let resources = contents.appendingPathComponent("Resources")
        try IconRenderer.icnsData(for: spec).write(to: resources.appendingPathComponent("DollyIcon.icns"))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(config).write(to: resources.appendingPathComponent(LauncherConfig.fileName))

        try install(staging, at: dest)
        if let previous, !replacesPrevious, Self.isDollyShortcut(previous) {
            try? fm.removeItem(at: previous)
        }
        if registersWithLaunchServices { register(dest) }
        return dest
    }

    // MARK: - Dock mode

    /// Mirrors the target bundle (or an internal clone of it) with symlinks and adds our Info.plist, icon and launcher.
    func buildDockApp(_ spec: ShortcutSpec, target: String, into root: URL) throws -> (LauncherConfig, [String: Any]) {
        guard let app = AppInspector.inspect(target), let exe = app.executableName else {
            throw BuildError.notAnApp(target)
        }
        if exe == LauncherConfig.launcherName { throw BuildError.executableNameClash }
        if app.isPlatformApp { throw BuildError.platformAppInDockMode }
        let original = URL(fileURLWithPath: target)
        let dst = root.appendingPathComponent("Contents")
        try fm.createDirectory(at: dst.appendingPathComponent("MacOS"), withIntermediateDirectories: true)

        let useClone = Self.resolveStrategy(spec.bundleStrategy, for: app) == .clone
        var source = original
        if useClone {
            // APFS clone: copy-on-write, takes no extra space on the same volume.
            source = BundleMirror.cloneURL(bundle: root, original: original)
            try fm.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: original, to: source)
        }
        try BundleMirror.link(bundle: root, source: source)
        try installLauncher(for: spec, in: dst)

        var info = app.info.mapValues(\.value)
        info["CFBundleExecutable"] = LauncherConfig.launcherName
        // Electron locates "<CFBundleName> Helper.app" at runtime, so Chromium-based apps keep
        // their CFBundleName; the Dock still shows CFBundleDisplayName / the bundle file name.
        if app.engine != .chromium { info["CFBundleName"] = spec.name }
        info["CFBundleDisplayName"] = spec.name
        info["CFBundleIconFile"] = "DollyIcon"
        info.removeValue(forKey: "CFBundleIconName") // asset-catalog icon would win over ours
        if !spec.keepBundleIdentifier {
            info["CFBundleIdentifier"] = derivedBundleID(base: app.bundleIdentifier ?? "app", spec: spec)
        }
        if !spec.openWithPassthrough {
            for key in ["CFBundleDocumentTypes", "CFBundleURLTypes", "UTExportedTypeDeclarations",
                        "UTImportedTypeDeclarations", "NSServices"] {
                info.removeValue(forKey: key)
            }
        }
        // Sparkle would "update" the shortcut by replacing it with a full copy of the app.
        info["SUEnableAutomaticChecks"] = false
        info["SUAllowsAutomaticUpdates"] = false

        let (args, env, dataDir, home) = try launchOptions(spec, app: app)
        var config = LauncherConfig(
            kind: .appDock, targetPath: target, executableName: exe,
            arguments: args, environment: env, dataDirectory: dataDir, homeOverride: home
        )
        config.usesClone = useClone
        config.sourceVersion = BundleMirror.version(of: original)
        return (config, info)
    }

    // MARK: - Wrapper (system mode, file, command)

    func buildWrapper(_ spec: ShortcutSpec, target: String, kind: LaunchKind, into root: URL) throws -> (LauncherConfig, [String: Any]) {
        let contents = root.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try installLauncher(for: spec, in: contents)

        var config = LauncherConfig(kind: kind, targetPath: target)
        switch kind {
        case .appSystem:
            guard let app = AppInspector.inspect(target) else { throw BuildError.notAnApp(target) }
            let (args, env, dataDir, home) = try launchOptions(spec, app: app)
            config.arguments = args
            config.environment = env
            config.dataDirectory = dataDir
            config.homeOverride = home
            config.newInstance = spec.newInstance
        case .file:
            config.openWithAppPath = spec.openWithAppPath.isEmpty ? nil : spec.openWithAppPath
        case .command:
            config.arguments = try field(L("Аргументы командной строки")) { try Parsers.splitArguments(spec.argumentsText) }
            config.environment = try field(L("Переменные окружения")) { try Parsers.parseEnvironment(spec.environmentText) }
            config.workingDirectory = spec.workingDirectory.isEmpty ? nil : spec.workingDirectory
        case .appDock:
            break
        }

        let info: [String: Any] = [
            "CFBundleIdentifier": "app.dolly.shortcut.\(spec.id.uuidString.lowercased())",
            "CFBundleExecutable": LauncherConfig.launcherName,
            "CFBundleName": spec.name,
            "CFBundleDisplayName": spec.name,
            "CFBundleIconFile": "DollyIcon",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleInfoDictionaryVersion": "6.0",
            "LSMinimumSystemVersion": "14.0",
            // No Dock icon of its own: the launcher only starts something and exits.
            "LSUIElement": true,
        ]
        return (config, info)
    }

    // MARK: - Helpers

    /// Copies the launcher into the bundle, signed under a name that stays the same between builds.
    ///
    /// macOS ties privacy permissions (Accessibility, Screen Recording...) to the launcher's designated requirement.
    /// For a plain ad-hoc signature that is the hash of the file, so every new launcher would lose them.
    /// The trade-off: without a certificate the name alone does not prove who made the file.
    func installLauncher(for spec: ShortcutSpec, in contents: URL) throws {
        // Signed outside the bundle: codesign would treat the main executable of a bundle as the whole bundle.
        let temp = fm.temporaryDirectory.appendingPathComponent("DollyLauncher-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        try fm.copyItem(at: launcherURL, to: temp)
        let name = "app.dolly.clone.\(spec.id.uuidString.lowercased())"
        let codesign = Process(), errors = Pipe()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", "--identifier", name,
                              "--requirements", "=designated => identifier \"\(name)\"", temp.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = errors
        try codesign.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        codesign.waitUntilExit()
        guard codesign.terminationStatus == 0 else {
            throw BuildError.signingFailed(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        try fm.moveItem(at: temp, to: contents.appendingPathComponent("MacOS/\(LauncherConfig.launcherName)"))
    }

    /// Chromium/Electron helpers run in a sandbox that may only read the shortcut's own bundle,
    /// so symlinks into /Applications break them: those apps get an internal clone.
    public static func resolveStrategy(_ s: BundleStrategy, for app: AppInfo?) -> BundleStrategy {
        guard s == .automatic else { return s }
        return app?.engine == .chromium ? .clone : .symlink
    }

    /// Whether an APFS clone of `a` placed in folder `b` is free (same volume).
    public static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        func volume(_ u: URL) -> NSObject? {
            var url = u
            while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
            return (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let va = volume(a), let vb = volume(b) else { return false }
        return va.isEqual(vb)
    }

    func launchOptions(_ spec: ShortcutSpec, app: AppInfo) throws -> ([String], [String: String], String?, Bool) {
        var args = try field(L("Аргументы командной строки")) { try Parsers.splitArguments(spec.argumentsText) }
        var env = try field(L("Переменные окружения")) { try Parsers.parseEnvironment(spec.environmentText) }
        let path = spec.resolvedDataPath
        switch AppInspector.resolve(spec.dataMode, for: app) {
        case .none, .automatic:
            return (args, env, nil, false)
        case .chromium:
            args.insert("--user-data-dir=\(path)", at: 0)
            return (args, env, path, false)
        case .firefox:
            args.insert(contentsOf: ["-no-remote", "-profile", path], at: 0)
            return (args, env, path, false)
        case .homeOverride:
            env["HOME"] = path
            env["CFFIXED_USER_HOME"] = path
            return (args, env, path, true)
        }
    }

    func field<T>(_ name: String, _ body: () throws -> T) throws -> T {
        do { return try body() } catch { throw BuildError.invalidField(name, error) }
    }

    func derivedBundleID(base: String, spec: ShortcutSpec) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let slug = String(spec.name.unicodeScalars.map { allowed.contains($0) && $0.isASCII ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var suffix = slug.isEmpty ? String(spec.id.uuidString.prefix(8)) : slug
        // Letters outside ASCII are lost in the slug, so "Chrome Работа" and "Chrome Личное" would share
        // an ID (and preferences). A hash of the full name keeps them apart and stable between builds.
        if !slug.isEmpty, !spec.name.unicodeScalars.allSatisfy(\.isASCII) {
            let digest = SHA256.hash(data: Data(spec.name.precomposedStringWithCanonicalMapping.utf8))
            suffix += "-" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        }
        return "\(base).dolly.\(suffix)"
    }

    /// Puts a finished bundle in place; the old one is restored if that fails.
    func install(_ staging: URL, at dest: URL) throws {
        guard itemExists(at: dest) else { return try fm.moveItem(at: staging, to: dest) }
        let backup = dest.deletingLastPathComponent().appendingPathComponent(".dolly-old-\(UUID().uuidString).app")
        try fm.moveItem(at: dest, to: backup)
        do {
            try fm.moveItem(at: staging, to: dest)
        } catch {
            try? fm.moveItem(at: backup, to: dest)
            throw error
        }
        try? fm.removeItem(at: backup)
    }

    /// Like fileExists, but also true for a dangling symlink.
    func itemExists(at url: URL) -> Bool {
        fm.fileExists(atPath: url.path) || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func isSameItem(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL == b.standardizedFileURL { return true }
        func identifier(_ url: URL) -> NSObject? {
            // A fresh URL: resource values are cached per instance.
            (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier as? NSObject
        }
        guard let ia = identifier(a), let ib = identifier(b) else { return false }
        return ia.isEqual(ib)
    }

    public static func isDollyShortcut(_ url: URL) -> Bool {
        let cfg = url.appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)")
        let res = url.appendingPathComponent("Contents/Resources")
        // Resources must be a real folder (not a symlink into some app) holding our config.
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: res.path)) != nil
        return !isLink && FileManager.default.fileExists(atPath: cfg.path)
    }

    func register(_ url: URL) {
        LSRegisterURL(url as CFURL, true)
        NSWorkspace.shared.noteFileSystemChanged(url.path)
    }
}
