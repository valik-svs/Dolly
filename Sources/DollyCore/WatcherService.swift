import Foundation

/// Runs `Dolly --watch` at login and once an hour through launchd. Nothing stays in memory between the runs.
public struct WatcherService {
    public static let label = "app.dolly.Dolly.watcher"
    public static let interval = 3600

    let executable: URL
    let folder: URL
    /// Replaced in tests, so they do not touch the real launchd.
    var launchctl: ([String]) -> Bool = { args in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    public init(executable: URL, folder: URL? = nil) {
        self.executable = executable
        self.folder = folder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
    }

    var plistURL: URL { folder.appendingPathComponent("\(Self.label).plist") }
    private var domain: String { "gui/\(getuid())" }

    public var plist: [String: Any] {
        ["Label": Self.label,
         "ProgramArguments": [executable.path, "--watch"],
         "RunAtLoad": true,
         "StartInterval": Self.interval,
         "LimitLoadToSessionType": "Aqua",
         "AssociatedBundleIdentifiers": ["app.dolly.Dolly"]]
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// Installs the service, or repairs it after Dolly was moved. Does nothing if it is already right.
    public func install() throws {
        if let current = NSDictionary(contentsOf: plistURL), current.isEqual(to: plist) { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: plistURL, options: .atomic)
        _ = launchctl(["bootout", "\(domain)/\(Self.label)"]) // fails when it was not loaded
        guard launchctl(["bootstrap", domain, plistURL.path]) else {
            try? FileManager.default.removeItem(at: plistURL)
            throw CocoaError(.featureUnsupported)
        }
    }

    public func remove() throws {
        guard isInstalled else { return }
        try FileManager.default.removeItem(at: plistURL)
        _ = launchctl(["bootout", "\(domain)/\(Self.label)"])
    }
}
