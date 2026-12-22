import Foundation

/// Reads what Dolly needs to know about a target .app bundle.
public struct AppInfo: Sendable {
    public var url: URL
    public var info: [String: AnySendable]
    public var bundleIdentifier: String?
    public var executableName: String?
    public var displayName: String
    public var engine: Engine
    public var isSandboxed: Bool
    /// Apple apps in /System are protected by launch constraints: their binary is
    /// killed when started from any other bundle, so Dock mode cannot work.
    public var isPlatformApp: Bool

    public enum Engine: String, Sendable { case chromium, firefox, native }
}

/// Wrapper so the plist dictionary can be stored in a Sendable struct.
public struct AnySendable: @unchecked Sendable { public let value: Any }

public enum AppInspector {
    public static func inspect(_ path: String) -> AppInfo? {
        let url = URL(fileURLWithPath: path)
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return nil }
        let bundleID = dict["CFBundleIdentifier"] as? String
        let exe = dict["CFBundleExecutable"] as? String
        let name = (dict["CFBundleDisplayName"] as? String)
            ?? (dict["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return AppInfo(
            url: url,
            info: dict.mapValues { AnySendable(value: $0) },
            bundleIdentifier: bundleID,
            executableName: exe,
            displayName: name,
            engine: detectEngine(url: url, bundleID: bundleID, exe: exe),
            isSandboxed: isSandboxed(url: url, exe: exe),
            isPlatformApp: url.resolvingSymlinksInPath().path.hasPrefix("/System/")
        )
    }

    static func detectEngine(url: URL, bundleID: String?, exe: String?) -> AppInfo.Engine {
        if let id = bundleID?.lowercased(), id.hasPrefix("org.mozilla.") { return .firefox }
        if exe?.lowercased() == "firefox" { return .firefox }
        let fm = FileManager.default
        let resources = url.appendingPathComponent("Contents/Resources")
        for marker in ["app.asar", "default_app.asar", "electron.icns"]
        where fm.fileExists(atPath: resources.appendingPathComponent(marker).path) {
            return .chromium
        }
        // Electron, Chrome, Brave, Edge, Arc ... ship "<Name> Helper (Renderer).app" either directly in
        // Contents/Frameworks (Electron) or in <Name> Framework.framework/Versions/<v>/Helpers (Chromium).
        let frameworks = url.appendingPathComponent("Contents/Frameworks")
        let isRenderer = { (name: String) in name.hasSuffix("Helper (Renderer).app") }
        let top = (try? fm.contentsOfDirectory(atPath: frameworks.path)) ?? []
        if top.contains("Electron Framework.framework") || top.contains(where: isRenderer) { return .chromium }
        for fw in top where fw.hasSuffix(".framework") {
            let versions = frameworks.appendingPathComponent(fw).appendingPathComponent("Versions")
            for version in (try? fm.contentsOfDirectory(atPath: versions.path)) ?? [] {
                let helpers = versions.appendingPathComponent(version).appendingPathComponent("Helpers")
                if ((try? fm.contentsOfDirectory(atPath: helpers.path)) ?? []).contains(where: isRenderer) {
                    return .chromium
                }
            }
        }
        return .native
    }

    /// Best-effort: look for the sandbox entitlement in the main binary's signature blob.
    static func isSandboxed(url: URL, exe: String?) -> Bool {
        guard let exe else { return false }
        let binary = url.appendingPathComponent("Contents/MacOS/\(exe)")
        guard let handle = try? FileHandle(forReadingFrom: binary) else { return false }
        defer { try? handle.close() }
        // Entitlements live near the end of the binary in the code signature; scan the tail.
        let size = (try? handle.seekToEnd()) ?? 0
        let tail: UInt64 = min(size, 2 * 1024 * 1024)
        try? handle.seek(toOffset: size - tail)
        guard let data = try? handle.readToEnd() else { return false }
        let needle = Data("com.apple.security.app-sandbox</key>".utf8)
        guard let r = data.range(of: needle) else { return false }
        let after = data[r.upperBound..<min(r.upperBound + 40, data.endIndex)]
        return String(decoding: after, as: UTF8.self).contains("<true/>")
    }

    /// The data mode `automatic` turns into for this app.
    public static func resolve(_ mode: DataMode, for app: AppInfo?) -> DataMode {
        guard mode == .automatic else { return mode }
        switch app?.engine {
        case .chromium: return .chromium
        case .firefox: return .firefox
        // Not a HOME override: it hides the login keychain, so apps cannot save passwords.
        default: return .none
        }
    }
}
