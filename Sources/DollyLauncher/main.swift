import AppKit
import DollyShared
import Foundation

// The launcher is the main executable of every shortcut bundle Dolly creates.
// It reads Contents/Resources/dolly-shortcut.json and starts the target.
// For Dock shortcuts it must exec() quickly and must NOT touch NSApplication,
// otherwise it would check in with LaunchServices as itself.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("DollyLauncher: \(message)\n".utf8))
    // For scripts and tests: no alert, and a distinct code if it could not have been shown.
    if ProcessInfo.processInfo.environment["DOLLY_NO_ALERT"] != nil { exit(Thread.isMainThread ? 1 : 70) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = L("Не удалось запустить клон")
    alert.informativeText = message
    alert.runModal()
    exit(1)
}

/// Keeps the process alive until a completion handler exits it. Unlike dispatchMain(), the main queue
/// stays on the main thread, which the alert in fail() needs.
func waitForCompletion() -> Never {
    while true { CFRunLoopRun() }
}

/// Path of this shortcut bundle, NOT resolving symlinks (the bundle may live behind one).
let bundleURL = Bundle.main.bundleURL
let configURL = bundleURL.appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)")

var config: LauncherConfig
do {
    config = try JSONDecoder().decode(LauncherConfig.self, from: Data(contentsOf: configURL))
    L10n.table = config.messages ?? [:]
} catch {
    fail("Dolly: \(configURL.path): \(error.localizedDescription)")
}

/// Arguments passed to the shortcut itself (e.g. from Terminal) are forwarded to the target.
let passthroughArgs = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }

func prepareDataDirectory() {
    guard let dir = config.dataDirectory, !dir.isEmpty else { return }
    let fm = FileManager.default
    var paths = [dir]
    if config.homeOverride {
        paths += ["Library/Application Support", "Library/Preferences", "Library/Caches",
                  "Library/Logs", "Library/Saved Application State", "Documents", "Desktop", "Downloads"]
            .map { (dir as NSString).appendingPathComponent($0) }
    }
    for path in paths {
        do {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            fail(L("Не удалось создать папку данных %1$@: %2$@", path, error.localizedDescription))
        }
    }
}

func mergedEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    for (key, value) in config.environment { env[key] = value }
    return env
}

func execOrFail(_ path: String, _ args: [String], _ env: [String: String]) -> Never {
    var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
    var cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    execve(path, &cArgs, &cEnv)
    let reason = String(cString: strerror(errno))
    fail(L("Не удалось запустить %1$@: %2$@", path, reason))
}

func isExecutable(_ path: String) -> Bool {
    var isDir: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
        && FileManager.default.isExecutableFile(atPath: path)
}

switch config.kind {
case .appDock:
    if BundleMirror.isOutdated(bundle: bundleURL, config: config) {
        // The original app was updated: follow it, so the shortcut runs the new version in full.
        do {
            config = try BundleMirror.update(bundle: bundleURL, config: config)
        } catch {
            // Not fatal while something runnable is still there.
            FileHandle.standardError.write(Data("DollyLauncher: update failed: \(error)\n".utf8))
            let original = URL(fileURLWithPath: config.targetPath)
            if config.usesClone == true, !FileManager.default.fileExists(atPath: BundleMirror.cloneURL(bundle: bundleURL, original: original).path) {
                fail(L("Не удалось скопировать %1$@ в клон: %2$@", original.path, error.localizedDescription))
            }
        }
    }
    guard let exe = config.executableName else { fail(L("В клоне не указан исполняемый файл.")) }
    // Exec through the symlink inside OUR bundle: the main bundle of the new process
    // resolves to the shortcut, so it gets the shortcut's Info.plist, icon and Dock tile.
    let exePath = bundleURL.appendingPathComponent("Contents/MacOS/\(exe)").path
    guard FileManager.default.fileExists(atPath: exePath) else {
        fail(L("Приложение не найдено. Его переместили или удалили?") + "\n" + config.targetPath)
    }
    prepareDataDirectory()
    execOrFail(exePath, [exePath] + config.arguments + passthroughArgs, mergedEnvironment())

case .appSystem:
    let appURL = URL(fileURLWithPath: config.targetPath)
    guard FileManager.default.fileExists(atPath: appURL.path) else {
        fail(L("Приложение не найдено. Его переместили или удалили?") + "\n" + config.targetPath)
    }
    prepareDataDirectory()
    let openConfig = NSWorkspace.OpenConfiguration()
    openConfig.arguments = config.arguments + passthroughArgs
    openConfig.environment = config.environment
    openConfig.createsNewApplicationInstance = config.newInstance
    openConfig.activates = true
    NSWorkspace.shared.openApplication(at: appURL, configuration: openConfig) { _, error in
        if let error {
            DispatchQueue.main.async { fail(error.localizedDescription) }
        } else {
            exit(0)
        }
    }
    waitForCompletion()

case .file:
    let url = URL(fileURLWithPath: config.targetPath)
    guard FileManager.default.fileExists(atPath: url.path) else {
        fail(L("Файл не найден: %@", config.targetPath))
    }
    if let appPath = config.openWithAppPath, !appPath.isEmpty {
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: appPath), configuration: openConfig) { _, error in
            if let error {
                DispatchQueue.main.async { fail(error.localizedDescription) }
            } else {
                exit(0)
            }
        }
        waitForCompletion()
    } else {
        guard NSWorkspace.shared.open(url) else { fail(L("Не удалось открыть: %@", config.targetPath)) }
        exit(0)
    }

case .command:
    let target = (config.targetPath as NSString).expandingTildeInPath
    guard FileManager.default.fileExists(atPath: target) else {
        fail(L("Исполняемый файл не найден: %@", target))
    }
    prepareDataDirectory()
    if let wd = config.workingDirectory, !wd.isEmpty {
        let dir = (wd as NSString).expandingTildeInPath
        guard FileManager.default.changeCurrentDirectoryPath(dir) else {
            fail(L("Не удалось перейти в папку %@", dir))
        }
    }
    let args = config.arguments + passthroughArgs
    if isExecutable(target) {
        execOrFail(target, [target] + args, mergedEnvironment())
    } else {
        // Not marked executable: run it as a shell script.
        execOrFail("/bin/zsh", ["/bin/zsh", target] + args, mergedEnvironment())
    }
}
