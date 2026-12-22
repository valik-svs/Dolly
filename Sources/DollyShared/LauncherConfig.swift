import Foundation

/// How the launcher inside a shortcut bundle starts its target.
public enum LaunchKind: String, Codable, Sendable {
    /// exec() the target app's binary through a symlink inside the shortcut bundle,
    /// so the running process belongs to the shortcut (own Dock icon, name, bundle id).
    case appDock
    /// Ask LaunchServices to open the target app with extra arguments / environment.
    case appSystem
    /// Open a file or folder with its default app (or a chosen one).
    case file
    /// exec() an arbitrary executable or script.
    case command
}

/// Runtime configuration stored in `Contents/Resources/dolly-shortcut.json`.
public struct LauncherConfig: Codable, Sendable, Equatable {
    public static let fileName = "dolly-shortcut.json"
    public static let launcherName = "DollyLauncher"

    public var kind: LaunchKind
    /// App bundle, file/folder or executable path.
    public var targetPath: String
    /// appDock: name of the symlinked target binary in `Contents/MacOS`.
    public var executableName: String?
    public var arguments: [String]
    public var environment: [String: String]
    /// appSystem: start a new instance even if the app is already running.
    public var newInstance: Bool
    /// file: open with this app instead of the default one.
    public var openWithAppPath: String?
    /// Directory created before launch (data separation storage).
    public var dataDirectory: String?
    /// When true, the data directory is used as a fake HOME: standard Library folders are created in it.
    public var homeOverride: Bool
    /// command: working directory.
    public var workingDirectory: String?
    /// appDock with clone strategy: keep `Contents/Dolly/<App>.app` in sync with the original.
    public var usesClone: Bool?
    /// appDock: version keys of the original's Info.plist when the shortcut was last brought up to date.
    public var sourceVersion: [String: String]?
    /// Translated texts of the launcher's error messages.
    public var messages: [String: String]?

    public init(
        kind: LaunchKind,
        targetPath: String,
        executableName: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        newInstance: Bool = false,
        openWithAppPath: String? = nil,
        dataDirectory: String? = nil,
        homeOverride: Bool = false,
        workingDirectory: String? = nil
    ) {
        self.kind = kind
        self.targetPath = targetPath
        self.executableName = executableName
        self.arguments = arguments
        self.environment = environment
        self.newInstance = newInstance
        self.openWithAppPath = openWithAppPath
        self.dataDirectory = dataDirectory
        self.homeOverride = homeOverride
        self.workingDirectory = workingDirectory
    }
}
