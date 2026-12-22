import AppKit
import DollyShared
import DollyCore
import SwiftUI
import UniformTypeIdentifiers

/// First step: what to clone.
struct PickerView: View {
    @EnvironmentObject var store: ShortcutStore
    @State private var apps: [InstalledApp]?
    @State private var query = ""
    @State private var isTargeted = false

    private var found: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return (apps ?? []).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.fileName.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Какое приложение клонировать?")).font(.title.bold())
                Text(L("Рядом с оригиналом появится второе, со своей иконкой и именем.")).foregroundStyle(.secondary)
            }
            TextField(L("Найти приложение"), text: $query)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            ScrollView {
                if apps == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if found.isEmpty {
                    Text(L("Ничего не нашлось. Перетащите приложение сюда или выберите его в Finder."))
                        .foregroundStyle(.secondary).padding(.vertical, 20)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                    ForEach(found) { app in
                        Button { start(app) } label: { AppCard(app: app) }.buttonStyle(.plain)
                    }
                }
                .padding(1)
            }
            HStack {
                Text(L("Или перетащите приложение, файл или скрипт сюда")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Выбрать в Finder…")) {
                    if let url = Panels.open(directories: true, files: true, directory: URL(fileURLWithPath: "/Applications")) { start(url) }
                }
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [4, 3])))
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            start(url)
            return true
        } isTargeted: { isTargeted = $0 }
        .navigationTitle(L("Новый клон"))
        .task { apps = await Task.detached { InstalledApp.all() }.value }
    }

    private func start(_ app: InstalledApp) {
        store.startNew(kind: .app, target: app.path, baseName: app.name, systemMode: app.ability == .launchOnly)
    }

    private func start(_ url: URL) {
        if let app = InstalledApp(url) { return start(app) }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
        let type = values?.contentType
        let runs = values?.isDirectory != true && FileManager.default.isExecutableFile(atPath: url.path)
            && (type?.conforms(to: .unixExecutable) == true || type?.conforms(to: .script) == true)
        store.startNew(kind: runs ? .command : .file, target: url.path, baseName: url.deletingPathExtension().lastPathComponent)
    }
}

private struct AppCard: View {
    let app: InstalledApp
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 48, height: 48)
            Text(app.name).fontWeight(.semibold).lineLimit(1)
            Text(app.ability.text).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.15)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }
}

struct InstalledApp: Identifiable, Sendable {
    enum Ability: Int, Sendable {
        case full, look, launchOnly
        var text: String {
            switch self {
            case .full: return L("Полностью отдельный клон")
            case .look: return L("Своё имя и иконка, данные общие")
            case .launchOnly: return L("Системное: только запуск")
            }
        }
    }

    let path: String, name: String, ability: Ability
    var id: String { path }
    var fileName: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    init?(_ url: URL) {
        guard let info = AppInspector.inspect(url.path) else { return nil }
        path = url.path
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        ability = info.isPlatformApp ? .launchOnly : info.engine == .native ? .look : .full
    }

    /// Apps in the usual folders and one level below; clones made by Dolly are left out.
    static func all() -> [InstalledApp] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        var result: [InstalledApp] = []
        func scan(_ dir: URL, nested: Bool) {
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                if url.pathExtension == "app" {
                    if !ShortcutBuilder.isDollyShortcut(url), url.path != Bundle.main.bundlePath, let app = InstalledApp(url) { result.append(app) }
                } else if nested, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    scan(url, nested: false)
                }
            }
        }
        for dir in [URL(fileURLWithPath: "/Applications"), home, URL(fileURLWithPath: "/System/Applications")] { scan(dir, nested: true) }
        return result.sorted {
            $0.ability != $1.ability ? $0.ability.rawValue < $1.ability.rawValue
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

enum Panels {
    @MainActor
    static func open(types: [UTType] = [], directories: Bool = false, files: Bool = false,
                     canCreate: Bool = false, directory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = files || !types.isEmpty
        panel.canCreateDirectories = canCreate
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if !types.isEmpty { panel.allowedContentTypes = types }
        if let directory { panel.directoryURL = directory }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
