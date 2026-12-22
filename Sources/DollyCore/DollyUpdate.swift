import CryptoKit
import DollyShared
import Foundation

/// What changed in one version of Dolly. The list ships with the app and with every release.
public struct ChangelogEntry: Codable, Sendable {
    public struct Change: Codable, Sendable {
        public enum Kind: String, Codable, Sendable { case added, changed, fixed }
        public let kind: Kind
        /// Language code -> text.
        public let text: [String: String]
    }
    public let version: String
    public let changes: [Change]

    public static func decode(_ data: Data) throws -> [ChangelogEntry] { try JSONDecoder().decode([ChangelogEntry].self, from: data) }

    /// Readable text of the versions after `old`, up to and including `new`.
    public static func text(_ entries: [ChangelogEntry], after old: String?, upTo new: String, language: String) -> String {
        entries.filter { entry in
            !DollyRelease.isNewer(entry.version, than: new) && (old.map { DollyRelease.isNewer(entry.version, than: $0) } ?? (entry.version == new))
        }.map { entry in
            let groups: [(Change.Kind, String)] = [(.added, L("Добавлено")), (.changed, L("Изменено")), (.fixed, L("Исправлено"))]
            let parts = groups.compactMap { kind, title -> String? in
                let lines = entry.changes.filter { $0.kind == kind }.compactMap { $0.text[language] ?? $0.text["en"] ?? $0.text["ru"] }
                return lines.isEmpty ? nil : ([title] + lines.map { "• " + $0 }).joined(separator: "\n")
            }
            return "Dolly \(entry.version)\n\n" + parts.joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }
}

/// A published version of Dolly on GitHub.
public struct DollyRelease: Sendable {
    public static let feed = URL(string: "https://api.github.com/repos/valik-svs/Dolly/releases/latest")!

    public let version: String
    public let notes: String
    public let page: URL
    public let image: URL
    /// Hex SHA-256 of the image, as GitHub computed it.
    public let sha256: String
    public let changelog: URL?

    public enum Failure: LocalizedError {
        case noRelease, badImage, notWritable(String)
        public var errorDescription: String? {
            switch self {
            case .noRelease: return L("Не удалось узнать о новой версии. Проверьте интернет и попробуйте позже.")
            case .badImage: return L("Скачанный файл не прошёл проверку, поэтому Dolly не обновлена.")
            case .notWritable(let path): return L("Dolly не может обновить себя в папке %@. Перенесите её в «Программы».", path)
            }
        }
    }

    public static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    public init(github data: Data) throws {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: URL, digest: String? }
            let tag_name: String, body: String?, html_url: URL, assets: [Asset]
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard let dmg = answer.assets.first(where: { $0.name.hasSuffix(".dmg") }), dmg.browser_download_url.scheme == "https",
              let digest = dmg.digest, digest.hasPrefix("sha256:") else { throw Failure.noRelease }
        version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        notes = answer.body ?? ""
        page = answer.html_url
        image = dmg.browser_download_url
        sha256 = String(digest.dropFirst("sha256:".count)).lowercased()
        changelog = answer.assets.first { $0.name == "changelog.json" }?.browser_download_url
    }

    public static func latest() async throws -> DollyRelease {
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)),
              (response as? HTTPURLResponse)?.statusCode == 200, let release = try? DollyRelease(github: data) else { throw Failure.noRelease }
        return release
    }

    /// What is new compared to `current`, in the given language if the release has it.
    public func changes(since current: String, language: String) async -> String {
        if let changelog, let (data, _) = try? await URLSession.shared.data(from: changelog), let entries = try? ChangelogEntry.decode(data) {
            let text = ChangelogEntry.text(entries, after: current, upTo: version, language: language)
            if !text.isEmpty { return text }
        }
        return notes
    }

    /// Downloads the image and puts the new Dolly in place of `app`.
    public func install(over app: URL) async throws {
        let (file, response) = try await URLSession.shared.download(from: image)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.noRelease }
        try await Task.detached { try install(image: file, over: app) }.value
    }

    /// Only an intact image with exactly this version of Dolly is accepted; `app` stays as it was on any failure.
    func install(image: URL, over app: URL) throws {
        let fm = FileManager.default
        let digest = SHA256.hash(data: try Data(contentsOf: image, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw Failure.badImage }
        let folder = app.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: folder.path), fm.isWritableFile(atPath: app.path), !app.path.contains("/AppTranslocation/")
        else { throw Failure.notWritable(folder.path) }

        let mount = fm.temporaryDirectory.appendingPathComponent("dolly-update-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }
        guard Self.run("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path) else { throw Failure.badImage }
        defer { _ = Self.run("/usr/bin/hdiutil", "detach", "-force", mount.path) }

        let fresh = folder.appendingPathComponent(".dolly-update-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: fresh) }
        try fm.copyItem(at: mount.appendingPathComponent("Dolly.app"), to: fresh)
        let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
        let old = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleShortVersionString"] as? String == version, let id = info?["CFBundleIdentifier"] as? String,
              id == old?["CFBundleIdentifier"] as? String, Self.run("/usr/bin/codesign", "--verify", "--deep", "--strict", fresh.path)
        else { throw Failure.badImage }

        let backup = folder.appendingPathComponent(".dolly-old-\(UUID().uuidString).app")
        try fm.moveItem(at: app, to: backup)
        do {
            try fm.moveItem(at: fresh, to: app)
        } catch {
            try? fm.moveItem(at: backup, to: app)
            throw error
        }
        try? fm.removeItem(at: backup)
    }

    private static func run(_ tool: String, _ args: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
