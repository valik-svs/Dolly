import AppKit
import DollyCore
import Foundation

// Command-line mode, handy for scripting and tests:
//   Dolly --watch               check for updated originals and new versions of Dolly once (run by launchd)
//   Dolly --build <spec.json>   build a shortcut from a saved ShortcutSpec JSON, print its path
let args = CommandLine.arguments
if args.count >= 3, args[1] == "--build" {
    do {
        let spec = try JSONDecoder().decode(ShortcutSpec.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        guard let launcher = ShortcutBuilder.locateLauncher() else { throw BuildError.launcherMissing }
        let url = try ShortcutBuilder(launcherURL: launcher).build(spec, overwrite: true)
        print(url.path)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

if args.dropFirst().first == "--watch" {
    // One background check; the process ends when there is nothing left to say.
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        await Watcher.run()
        exit(0)
    }
    app.run()
} else {
    DollyApp.main()
}
