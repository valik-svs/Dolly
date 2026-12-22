import DollyShared
import Foundation

/// Rules that depend on the other shortcuts in the list.
extension Array where Element == ShortcutSpec {
    /// Where `spec` was last built, unless another shortcut claims the same bundle:
    /// then it is not safe to replace or delete it on behalf of `spec`.
    public func ownedBundle(of spec: ShortcutSpec) -> URL? {
        guard let path = spec.builtPath else { return nil }
        let claimed = contains { $0.id != spec.id && $0.builtPath?.lowercased() == path.lowercased() }
        return claimed ? nil : URL(fileURLWithPath: path)
    }

    /// The data folder of `spec`. The default one gets a number if another shortcut already uses it.
    public func dataPath(for spec: ShortcutSpec) -> String {
        guard spec.dataPath.isEmpty else { return spec.resolvedDataPath }
        let taken = Set(filter { $0.id != spec.id && !$0.dataPath.isEmpty }.map { $0.resolvedDataPath.lowercased() })
        let base = spec.resolvedDataPath
        var path = base, n = 2
        while taken.contains(path.lowercased()) { path = "\(base) \(n)"; n += 1 }
        return path
    }

    /// A new clone of `target`: "Telegram 🐑", then "Telegram 🐑 2" if that name is taken in the list or on disk.
    public func newClone(kind: ShortcutKind, target: String, baseName: String) -> ShortcutSpec {
        var spec = ShortcutSpec()
        spec.kind = kind
        spec.targetPath = target
        let taken = Set(map { ShortcutSpec.safeFileName($0.name).lowercased() })
        var n = 1
        repeat {
            spec.label.text = n == 1 ? "🐑" : "🐑 \(n)"
            spec.name = "\(baseName) \(spec.label.text)"
            n += 1
        } while taken.contains(ShortcutSpec.safeFileName(spec.name).lowercased())
            || FileManager.default.fileExists(atPath: spec.bundleURL.path)
        return spec
    }
}

extension ShortcutSpec {
    /// "Automatic" used to mean a HOME override for native apps. Shortcuts built that way keep it
    /// explicitly, so rebuilding them does not detach them from their data.
    public mutating func pinLegacyDataMode() {
        guard kind == .app, dataMode == .automatic, let builtPath else { return }
        let url = URL(fileURLWithPath: builtPath).appendingPathComponent("Contents/Resources/\(LauncherConfig.fileName)")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(LauncherConfig.self, from: data) else { return }
        if config.homeOverride { dataMode = .homeOverride }
    }
}
