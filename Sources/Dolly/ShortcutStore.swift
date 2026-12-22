import AppKit
import DollyShared
import DollyCore
import Foundation

/// Clones on disk (`shortcuts`), unapplied edits to them (`drafts`) and the clone being created.
@MainActor
final class ShortcutStore: ObservableObject {
    /// Always describes the bundles as they were built.
    @Published private(set) var shortcuts: [ShortcutSpec] = [] {
        didSet { save(shortcuts, to: Self.listURL) }
    }
    @Published private var drafts: [ShortcutSpec] = [] {
        didSet { save(drafts, to: Self.draftsURL) }
    }
    @Published private(set) var newClone: ShortcutSpec?
    /// nil shows the app picker.
    @Published var selection: ShortcutSpec.ID?
    @Published var lastError: String?

    /// Clones whose original has a newer version.
    @Published private(set) var outdated: [ShortcutSpec.ID: OutdatedClone] = [:]
    /// Being rebuilt right now (a running clone has to quit first).
    @Published private(set) var busy: ShortcutSpec.ID?

    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dolly")
    static let listURL = folder.appendingPathComponent("shortcuts.json")
    private static let draftsURL = folder.appendingPathComponent("drafts.json")
    private var loading = false

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        loading = true
        shortcuts = load(Self.listURL)
        drafts = load(Self.draftsURL).filter { draft in shortcuts.contains { $0.id == draft.id } }
        loading = false
        selection = shortcuts.first?.id
        refreshOutdated()
    }

    static func read(_ url: URL) throws -> [ShortcutSpec] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        var list = try JSONDecoder().decode([ShortcutSpec].self, from: data)
        for i in list.indices { list[i].pinLegacyDataMode() }
        return list
    }

    private func load(_ url: URL) -> [ShortcutSpec] {
        do {
            return try Self.read(url)
        } catch {
            // Keep the unreadable file instead of overwriting it with an empty list.
            let backup = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            lastError = L("Не удалось прочитать список клонов: %1$@. Копия: %2$@", error.localizedDescription, backup.path)
            return []
        }
    }

    private func save(_ list: [ShortcutSpec], to url: URL) {
        guard !loading else { return }
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(list).write(to: url, options: .atomic)
        } catch {
            lastError = L("Не удалось сохранить список: %@", error.localizedDescription)
        }
    }

    // MARK: Editing

    /// Everything in the sidebar, with unapplied edits.
    var visible: [ShortcutSpec] { (newClone.map { [$0] } ?? []) + shortcuts.map { current($0.id) ?? $0 } }

    private func saved(_ id: ShortcutSpec.ID) -> ShortcutSpec? { shortcuts.first { $0.id == id } }

    func current(_ id: ShortcutSpec.ID?) -> ShortcutSpec? {
        guard let id else { return nil }
        if newClone?.id == id { return newClone }
        return drafts.first { $0.id == id } ?? saved(id)
    }

    func update(_ spec: ShortcutSpec) {
        if newClone?.id == spec.id { newClone = spec; return }
        guard let old = saved(spec.id) else { return }
        var list = drafts.filter { $0.id != spec.id }
        if spec != old { list.append(spec) }
        drafts = list
    }

    func hasChanges(_ id: ShortcutSpec.ID) -> Bool { drafts.contains { $0.id == id } }

    /// The clone's bundle, if it is still where it was built.
    func bundle(_ id: ShortcutSpec.ID) -> URL? {
        guard let spec = saved(id), let url = shortcuts.ownedBundle(of: spec), ShortcutBuilder.isDollyShortcut(url) else { return nil }
        return url
    }

    func startNew(kind: ShortcutKind, target: String, baseName: String, systemMode: Bool = false) {
        var spec = shortcuts.newClone(kind: kind, target: target, baseName: baseName)
        if systemMode { spec.launchMode = .system }
        newClone = spec
        selection = spec.id
    }

    func duplicate(_ id: ShortcutSpec.ID) {
        guard var copy = current(id) else { return }
        let app = copy.kind == .app ? AppInspector.inspect(copy.targetPath) : nil
        let base = app?.displayName ?? URL(fileURLWithPath: copy.targetPath).deletingPathExtension().lastPathComponent
        let fresh = shortcuts.newClone(kind: copy.kind, target: copy.targetPath, baseName: base)
        copy.id = fresh.id
        copy.name = fresh.name
        copy.label.text = fresh.label.text
        copy.builtPath = nil
        copy.dataPath = ""
        newClone = copy
        selection = copy.id
    }

    /// Drops unapplied edits, or the clone that was never created.
    func discard(_ id: ShortcutSpec.ID) {
        if newClone?.id == id { newClone = nil; selection = nil } else { drafts.removeAll { $0.id == id } }
    }

    // MARK: Bundles

    /// Looks for updated originals; brings closed clones up to date if the user chose that.
    func refreshOutdated() {
        var list = shortcuts.outdatedClones()
        if Preferences.shared.updatesClones {
            list.removeAll { clone in
                clone.isSettled() && RunningClone.find(clone.bundle) == nil && (try? Watcher.rebuild(clone, in: shortcuts)) != nil
            }
        }
        outdated = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    /// Applies the edits. If the clone is open, asks first, closes it and opens it again.
    func applyRestarting(_ id: ShortcutSpec.ID) async throws {
        guard busy == nil else { return }
        guard let bundle = bundle(id), let app = RunningClone.find(bundle) else { return try apply(id) }
        let name = app.localizedName ?? bundle.deletingPathExtension().lastPathComponent
        guard Alerts.ask(L("Перезапустить «%@»?", name), L("Клон сейчас открыт. Dolly закроет его, обновит и откроет снова."),
                         buttons: [L("Перезапустить"), L("Отменить")]) == 0 else { return }
        busy = id
        defer { busy = nil }
        try await AppDelegate.finishing {
            try await RunningClone.replace(bundle) {
                try apply(id)
                return self.bundle(id) ?? bundle
            }
        }
    }

    /// Builds the bundle from the current edits. On failure the old bundle and the edits stay as they were.
    private func apply(_ id: ShortcutSpec.ID) throws {
        guard var spec = current(id) else { throw BuildError.missingTarget(L("клон удалён из списка")) }
        guard let launcher = ShortcutBuilder.locateLauncher() else { throw BuildError.launcherMissing }
        // Pin the default data folder on first build, so renaming later does not orphan the data.
        if spec.dataPath.isEmpty, spec.kind == .app { spec.dataPath = shortcuts.dataPath(for: spec) }
        let previous = saved(id).flatMap { shortcuts.ownedBundle(of: $0) }
        spec.builtPath = try ShortcutBuilder(launcherURL: launcher).build(spec, replacing: previous).path
        if let i = shortcuts.firstIndex(where: { $0.id == id }) {
            shortcuts[i] = spec
            drafts.removeAll { $0.id == id }
        } else {
            shortcuts.insert(spec, at: 0)
            newClone = nil
        }
        refreshOutdated()
    }

    /// Removes the clone from the list and moves its bundle to the Trash. Its data folder stays.
    func delete(_ id: ShortcutSpec.ID) {
        if newClone?.id == id { return discard(id) }
        if let url = bundle(id) { NSWorkspace.shared.recycle([url]) }
        shortcuts.removeAll { $0.id == id }
        drafts.removeAll { $0.id == id }
        if selection == id { selection = shortcuts.first?.id }
    }
}
