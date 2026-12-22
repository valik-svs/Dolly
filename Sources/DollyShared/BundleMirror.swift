import Foundation

/// Builds the "mirror" part of a Dock-mode shortcut: every item of the source app's
/// Contents is symlinked into the shortcut, except the files the shortcut owns
/// (Info.plist, the launcher, its icon and config).
///
/// The source is either the original app (symlink strategy) or an APFS clone of it kept
/// inside the shortcut at `Contents/Dolly/<App>.app` (clone strategy). The clone keeps the
/// original's Info.plist and signature intact, while all resolved paths stay inside the
/// shortcut bundle, which Chromium's helper-process sandbox requires.
public enum BundleMirror {
    public static let iconFileName = "DollyIcon.icns"
    public static let cloneFolder = "Dolly"

    /// Top-level Contents entries the shortcut owns or that must not be mirrored.
    static let reservedTopLevel: Set<String> = [
        "Info.plist", "PkgInfo", "MacOS", "Resources", "_CodeSignature", "CodeResources", cloneFolder,
    ]

    /// (Re)creates all mirror symlinks of `bundle` pointing into `source`.
    /// Links are relative when `source` lives inside `bundle`, so the shortcut can be moved.
    public static func link(bundle: URL, source: URL) throws {
        let fm = FileManager.default
        let src = source.appendingPathComponent("Contents")
        let dst = bundle.appendingPathComponent("Contents")
        let relative = source.standardizedFileURL.path.hasPrefix(bundle.standardizedFileURL.path + "/")

        for dir in [dst, dst.appendingPathComponent("MacOS"), dst.appendingPathComponent("Resources")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try removeMirror(in: dst)

        func make(_ link: URL, _ target: URL) throws {
            let dest = relative ? relativePath(from: link.deletingLastPathComponent(), to: target) : target.path
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: dest)
        }

        for name in try fm.contentsOfDirectory(atPath: src.path) where !reservedTopLevel.contains(name) {
            try make(dst.appendingPathComponent(name), src.appendingPathComponent(name))
        }

        let srcMacOS = src.appendingPathComponent("MacOS")
        for name in (try? fm.contentsOfDirectory(atPath: srcMacOS.path)) ?? [] where name != LauncherConfig.launcherName {
            try make(dst.appendingPathComponent("MacOS/\(name)"), srcMacOS.appendingPathComponent(name))
        }

        // Resources: localized InfoPlist.strings are left out, otherwise they would
        // override the shortcut's name in the Dock and menu bar.
        let srcRes = src.appendingPathComponent("Resources")
        let dstRes = dst.appendingPathComponent("Resources")
        for name in (try? fm.contentsOfDirectory(atPath: srcRes.path)) ?? [] {
            if name == iconFileName || name == LauncherConfig.fileName { continue }
            let item = srcRes.appendingPathComponent(name)
            let out = dstRes.appendingPathComponent(name)
            if name.hasSuffix(".lproj"), fm.fileExists(atPath: item.appendingPathComponent("InfoPlist.strings").path) {
                try fm.createDirectory(at: out, withIntermediateDirectories: true)
                for sub in try fm.contentsOfDirectory(atPath: item.path) where sub != "InfoPlist.strings" {
                    try make(out.appendingPathComponent(sub), item.appendingPathComponent(sub))
                }
            } else {
                try make(out, item)
            }
        }
    }

    /// Deletes mirror symlinks (and the .lproj folders made of them) but nothing the shortcut owns.
    static func removeMirror(in contents: URL) throws {
        let fm = FileManager.default
        func isLink(_ url: URL) -> Bool { (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil }
        for dir in [contents, contents.appendingPathComponent("MacOS"), contents.appendingPathComponent("Resources")] {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                let url = dir.appendingPathComponent(name)
                if isLink(url) {
                    try fm.removeItem(at: url)
                } else if dir.lastPathComponent == "Resources", name.hasSuffix(".lproj") {
                    let children = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
                    if children.allSatisfy({ isLink(url.appendingPathComponent($0)) }) {
                        try fm.removeItem(at: url)
                    }
                }
            }
        }
    }

    // MARK: Following updates of the original app

    static let versionKeys = ["CFBundleShortVersionString", "CFBundleVersion"]

    static func info(_ bundle: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// Version keys of an app; nil if its Info.plist cannot be read.
    public static func version(of app: URL) -> [String: String]? {
        info(app).map { plist in
            Dictionary(uniqueKeysWithValues: versionKeys.compactMap { key in (plist[key] as? String).map { (key, $0) } })
        }
    }

    public static func config(of bundle: URL) -> LauncherConfig? {
        let url = bundle.appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LauncherConfig.self, from: $0) }
    }

    /// True when the original of a Dock-mode shortcut was updated after the shortcut.
    public static func isOutdated(bundle: URL, config: LauncherConfig) -> Bool {
        guard config.kind == .appDock else { return false }
        let original = URL(fileURLWithPath: config.targetPath)
        guard let current = version(of: original) else { return false } // original gone or being replaced
        if config.usesClone == true, cloneIsStale(original: original, clone: cloneURL(bundle: bundle, original: original)) { return true }
        // Shortcuts built before the version was recorded carry the original's version in their own Info.plist.
        return current != config.sourceVersion ?? version(of: bundle)
    }

    /// Brings the mirror, the executable name and the version number in line with the updated original.
    /// Returns the new config, already saved in the bundle.
    public static func update(bundle: URL, config old: LauncherConfig) throws -> LauncherConfig {
        var config = old
        let original = URL(fileURLWithPath: config.targetPath)
        guard let source = info(original), let current = version(of: original),
              let executable = source["CFBundleExecutable"] as? String,
              FileManager.default.fileExists(atPath: original.appendingPathComponent("Contents/MacOS/\(executable)").path)
        else { throw CocoaError(.fileReadCorruptFile) } // probably still being installed
        if config.usesClone == true {
            if cloneIsStale(original: original, clone: cloneURL(bundle: bundle, original: original)) {
                try refreshClone(bundle: bundle, original: original)
            }
        } else {
            try link(bundle: bundle, source: original)
        }

        if var plist = info(bundle) {
            for key in versionKeys {
                // A value that differs from the recorded one was set by the user in the shortcut's settings.
                if let recorded = old.sourceVersion, plist[key] as? String != recorded[key] { continue }
                plist[key] = current[key]
            }
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: bundle.appendingPathComponent("Contents/Info.plist"), options: .atomic)
        }
        config.executableName = executable
        config.sourceVersion = current
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: bundle.appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)"), options: .atomic)
        return config
    }

    /// Path of the internal clone for a given original app.
    public static func cloneURL(bundle: URL, original: URL) -> URL {
        bundle.appendingPathComponent("Contents/\(cloneFolder)/\(original.lastPathComponent)")
    }

    /// True when the original app changed (e.g. was updated) since the clone was made.
    public static func cloneIsStale(original: URL, clone: URL) -> Bool {
        let a = try? Data(contentsOf: original.appendingPathComponent("Contents/Info.plist"))
        let b = try? Data(contentsOf: clone.appendingPathComponent("Contents/Info.plist"))
        guard let a else { return false } // original gone: keep using the clone
        return a != b
    }

    /// Replaces the clone with a fresh APFS clone of the original (copy-on-write: near-instant,
    /// no extra disk space on the same volume) and relinks the mirror.
    public static func refreshClone(bundle: URL, original: URL) throws {
        let fm = FileManager.default
        let clone = cloneURL(bundle: bundle, original: original)
        let folder = clone.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let tmp = folder.appendingPathComponent(".refresh-\(UUID().uuidString)")
        try fm.copyItem(at: original, to: tmp) // FileManager uses clonefile() on APFS
        if fm.fileExists(atPath: clone.path) { try fm.removeItem(at: clone) }
        try fm.moveItem(at: tmp, to: clone)
        try link(bundle: bundle, source: clone)
    }

    static func relativePath(from dir: URL, to target: URL) -> String {
        let a = dir.standardizedFileURL.pathComponents
        let b = target.standardizedFileURL.pathComponents
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        let ups = Array(repeating: "..", count: a.count - i)
        return (ups + b[i...]).joined(separator: "/")
    }
}
