import DollyShared
import Foundation

/// A clone whose original was updated after the clone was built.
public struct OutdatedClone: Identifiable, Sendable {
    public let spec: ShortcutSpec
    public let bundle: URL
    public let oldVersion: String
    public let newVersion: String
    public var id: ShortcutSpec.ID { spec.id }

    /// nil when the clone is up to date, is not built or its original is missing.
    public init?(_ spec: ShortcutSpec, bundle: URL) {
        guard spec.kind == .app, let config = BundleMirror.config(of: bundle), BundleMirror.isOutdated(bundle: bundle, config: config)
        else { return nil }
        func short(_ v: [String: String]?) -> String { v?["CFBundleShortVersionString"] ?? v?["CFBundleVersion"] ?? "?" }
        self.spec = spec
        self.bundle = bundle
        oldVersion = short(config.sourceVersion ?? BundleMirror.version(of: bundle))
        newVersion = short(BundleMirror.version(of: URL(fileURLWithPath: config.targetPath)))
    }

    /// Whether the original was written long enough ago to be sure that its installer has finished.
    public func isSettled(for seconds: TimeInterval = 60, now: Date = Date()) -> Bool {
        var info = stat()
        guard stat(spec.targetPath + "/Contents/Info.plist", &info) == 0 else { return false }
        return now.timeIntervalSince1970 - Double(info.st_ctimespec.tv_sec) > seconds
    }
}

extension Array where Element == ShortcutSpec {
    public func outdatedClones() -> [OutdatedClone] {
        compactMap { spec in
            guard let url = ownedBundle(of: spec), ShortcutBuilder.isDollyShortcut(url) else { return nil }
            return OutdatedClone(spec, bundle: url)
        }
    }
}
