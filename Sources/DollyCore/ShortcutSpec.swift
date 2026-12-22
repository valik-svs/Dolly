import Foundation

public enum ShortcutKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case app, file, command
    public var id: String { rawValue }
}

public enum AppLaunchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Shortcut gets its own Dock icon, name and bundle id (exec through symlinks).
    case dock
    /// Target is opened via LaunchServices; its own Dock icon appears.
    case system
    public var id: String { rawValue }
}

public enum DataMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case none
    /// HOME / CFFIXED_USER_HOME point to the data path. Opt-in: hides the login keychain from the app.
    case homeOverride
    /// Chromium / Electron: --user-data-dir=<path>
    case chromium
    /// Firefox: -profile <path> -no-remote
    case firefox
    public var id: String { rawValue }
}

public enum BundleStrategy: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    /// Symlinks straight into the original app: always runs the installed version.
    case symlink
    /// Symlinks into an APFS clone kept inside the shortcut (refreshed when the original changes).
    case clone
    public var id: String { rawValue }
}

public struct RGBA: Codable, Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public init(_ hex: Int) {
        self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255)
    }
    /// "#RRGGBB", the leading # is optional.
    public init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = Int(text, radix: 16) else { return nil }
        self.init(value)
    }
    public var hexString: String {
        "#" + [r, g, b].map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
    public static let white = RGBA(1, 1, 1)
    public static let black = RGBA(0, 0, 0)
    public static let red = RGBA(0.92, 0.23, 0.2)
}

/// Everything the user configures for one shortcut. Persisted by the app.
public struct ShortcutSpec: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: ShortcutKind = .app
    public var name: String = ""
    public var targetPath: String = ""

    // App shortcuts
    public var launchMode: AppLaunchMode = .dock
    public var bundleStrategy: BundleStrategy = .automatic
    public var dataMode: DataMode = .automatic
    /// Empty = default (~/Library/Application Support/Dolly/Data/<name>).
    public var dataPath: String = ""
    public var keepBundleIdentifier = false
    public var openWithPassthrough = false
    public var newInstance = true
    public var infoPlistOverridesText = ""

    // Shared launch options
    public var environmentText = ""
    public var argumentsText = ""

    // File shortcuts
    public var openWithAppPath: String = ""
    // Command shortcuts
    public var workingDirectory: String = ""

    // Icon
    public var customIconPath: String = ""
    /// Recolours the whole icon; nil keeps the original colours.
    public var tint: RGBA?
    public var label = IconLabel()

    /// Folder the .app is written to.
    public var outputDirectory: String = ShortcutSpec.defaultOutputDirectory
    /// Where the bundle was last written (for update / reveal / delete).
    public var builtPath: String?

    public init() {}

    public static var defaultOutputDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
    }

    public static func defaultDataPath(for name: String) -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Dolly/Data")
            .appendingPathComponent(Self.safeFileName(name.isEmpty ? "Shortcut" : name))
            .path
    }

    public var resolvedDataPath: String {
        dataPath.isEmpty ? Self.defaultDataPath(for: name) : (dataPath as NSString).expandingTildeInPath
    }

    /// The target is an app but the shortcut has another type. Such a shortcut would only bring the
    /// original app to the front (file) or fail to start (command), with no data separation.
    /// Opening an app bundle in some other chosen program is still allowed.
    public var needsAppKind: Bool {
        guard kind != .app, kind != .file || openWithAppPath.isEmpty else { return false }
        return AppInspector.inspect((targetPath as NSString).expandingTildeInPath) != nil
    }

    public var bundleURL: URL {
        URL(fileURLWithPath: (outputDirectory as NSString).expandingTildeInPath)
            .appendingPathComponent(Self.safeFileName(name.isEmpty ? "Shortcut" : name) + ".app")
    }

    public static func safeFileName(_ s: String) -> String {
        let cleaned = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Tolerant decoding so older saved shortcuts keep loading when fields are added.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShortcutSpec()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? d.id
        kind = try c.decodeIfPresent(ShortcutKind.self, forKey: .kind) ?? d.kind
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        targetPath = try c.decodeIfPresent(String.self, forKey: .targetPath) ?? d.targetPath
        launchMode = try c.decodeIfPresent(AppLaunchMode.self, forKey: .launchMode) ?? d.launchMode
        bundleStrategy = try c.decodeIfPresent(BundleStrategy.self, forKey: .bundleStrategy) ?? d.bundleStrategy
        dataMode = try c.decodeIfPresent(DataMode.self, forKey: .dataMode) ?? d.dataMode
        dataPath = try c.decodeIfPresent(String.self, forKey: .dataPath) ?? d.dataPath
        keepBundleIdentifier = try c.decodeIfPresent(Bool.self, forKey: .keepBundleIdentifier) ?? d.keepBundleIdentifier
        openWithPassthrough = try c.decodeIfPresent(Bool.self, forKey: .openWithPassthrough) ?? d.openWithPassthrough
        newInstance = try c.decodeIfPresent(Bool.self, forKey: .newInstance) ?? d.newInstance
        infoPlistOverridesText = try c.decodeIfPresent(String.self, forKey: .infoPlistOverridesText) ?? d.infoPlistOverridesText
        environmentText = try c.decodeIfPresent(String.self, forKey: .environmentText) ?? d.environmentText
        argumentsText = try c.decodeIfPresent(String.self, forKey: .argumentsText) ?? d.argumentsText
        openWithAppPath = try c.decodeIfPresent(String.self, forKey: .openWithAppPath) ?? d.openWithAppPath
        workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory) ?? d.workingDirectory
        customIconPath = try c.decodeIfPresent(String.self, forKey: .customIconPath) ?? d.customIconPath
        tint = try c.decodeIfPresent(RGBA.self, forKey: .tint)
        label = try c.decodeIfPresent(IconLabel.self, forKey: .label) ?? d.label
        outputDirectory = try c.decodeIfPresent(String.self, forKey: .outputDirectory) ?? d.outputDirectory
        builtPath = try c.decodeIfPresent(String.self, forKey: .builtPath)
    }
}
