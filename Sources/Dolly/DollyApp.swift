import AppKit
import DollyShared
import DollyCore
import SwiftUI

/// Closing the window quits Dolly, but not in the middle of rebuilding a clone or updating Dolly itself.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var tasks = 0
    private static var isQuitting = false

    /// Work that has to finish before Dolly may quit.
    static func finishing<T>(_ work: () async throws -> T) async rethrows -> T {
        tasks += 1
        defer {
            tasks -= 1
            if tasks == 0, isQuitting { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return try await work()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.tasks > 0 else { return .terminateNow }
        Self.isQuitting = true
        return .terminateLater
    }
}

struct DollyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = ShortcutStore()
    @ObservedObject private var settings = Preferences.shared

    init() {
        // Needed when started as a bare executable (swift run) rather than from Dolly.app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Dolly") {
            ContentView()
                .id(settings.language) // redraws every text in the new language
                .environmentObject(store)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
                .task { await welcome() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refreshOutdated() }
        }
        .defaultSize(width: 900, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Новый клон")) { store.selection = nil }.keyboardShortcut("n")
            }
            CommandGroup(after: .appInfo) {
                Button(L("Проверить обновления…")) { Task { await SelfUpdate.check(manual: true) } }
                Button(L("Что нового")) { SelfUpdate.showChanges() }
            }
        }
        Settings { SettingsView() }
    }

    /// Everything Dolly has to say when it opens, one thing after another.
    @MainActor private func welcome() async {
        guard !Self.isWelcomed else { return } // a second window
        Self.isWelcomed = true
        SelfUpdate.showChangesAfterUpdate(hasClones: !store.shortcuts.isEmpty)
        if let service = Watcher.service {
            if service.isInstalled {
                try? service.install() // repairs the path if Dolly was moved
            } else if !settings.askedAboutWatcher, !store.shortcuts.isEmpty {
                settings.askedAboutWatcher = true
                if Alerts.ask(L("Следить за обновлениями в фоне?"),
                              L("Dolly будет раз в час проверять, не обновились ли оригиналы ваших клонов, и предложит обновить клоны. Это можно изменить в настройках."),
                              buttons: [L("Включить"), L("Не сейчас")]) == 0 {
                    do { try service.install() } catch { store.lastError = L("macOS не дала включить фоновую проверку.") }
                }
            }
        }
        if settings.checksForUpdates { await SelfUpdate.check(manual: false) }
    }
    @MainActor private static var isWelcomed = false
}

struct ContentView: View {
    @EnvironmentObject var store: ShortcutStore
    @State private var deleting: ShortcutSpec?

    var body: some View {
        NavigationSplitView {
            List(store.visible, selection: $store.selection) { spec in
                SidebarRow(spec: spec, note: note(spec)).tag(spec.id)
                    .contextMenu {
                        if spec.id != store.newClone?.id {
                            Button(L("Дублировать")) { store.duplicate(spec.id) }
                            Button(L("Собрать заново")) {
                                Task { do { try await store.applyRestarting(spec.id) } catch { store.lastError = error.localizedDescription } }
                            }
                            Divider()
                        }
                        Button(L("Удалить…")) { deleting = spec }
                    }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .safeAreaInset(edge: .bottom) {
                Button { store.selection = nil } label: { Text(L("Новый клон")).frame(maxWidth: .infinity) }
                    .controlSize(.large)
                    .padding(12)
            }
        } detail: {
            if let id = store.selection, let spec = store.current(id) {
                EditorView(spec: Binding(get: { store.current(id) ?? spec }, set: { store.update($0) }),
                           delete: { deleting = store.current(id) })
                    .id(id)
            } else {
                PickerView()
            }
        }
        .confirmationDialog(L("Удалить «%@»?", deleting?.name ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { spec in
            Button(L("Удалить"), role: .destructive) { store.delete(spec.id) }
        } message: { spec in
            Text(store.bundle(spec.id) == nil
                 ? L("Клон исчезнет из списка.")
                 : L("Клон переместится в Корзину. Оригинал и папка с данными клона останутся на месте."))
        }
        .alert(L("Ошибка"), isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("OK") { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
    }

    private func note(_ spec: ShortcutSpec) -> String {
        if store.newClone?.id == spec.id { return L("Ещё не создан") }
        if store.bundle(spec.id) == nil { return L("Не создан или перемещён") }
        if store.hasChanges(spec.id) { return L("Не обновлён") }
        if store.outdated[spec.id] != nil { return L("Оригинал обновился") }
        switch spec.kind {
        case .app: return spec.separatesData ? L("Отдельные данные") : L("Общие данные")
        case .file: return L("Файл или папка")
        case .command: return L("Команда")
        }
    }
}

extension ShortcutSpec {
    @MainActor private static var inspected: [String: AppInfo?] = [:]

    /// Whether the clone keeps its own data. Called for every sidebar row on every redraw, so apps are inspected once.
    @MainActor var separatesData: Bool {
        guard dataMode == .automatic else { return dataMode != .none }
        let app = Self.inspected[targetPath] ?? AppInspector.inspect(targetPath)
        Self.inspected[targetPath] = .some(app)
        return AppInspector.resolve(.automatic, for: app) != .none
    }
}

struct SidebarRow: View {
    let spec: ShortcutSpec
    let note: String
    @State private var icon: NSImage?

    private struct IconKey: Equatable { let target, custom: String; let label: IconLabel; let tint: RGBA? }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon ?? NSImage()).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(spec.name.isEmpty ? L("Без имени") : spec.name).lineLimit(2)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: IconKey(target: spec.targetPath, custom: spec.customIconPath, label: spec.label, tint: spec.tint), initial: true) {
            icon = IconRenderer.renderImage(spec, size: 64)
        }
    }
}
