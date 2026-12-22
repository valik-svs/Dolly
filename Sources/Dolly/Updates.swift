import AppKit
import DollyCore
import DollyShared

/// Clones that may be running: closes them before the bundle changes and opens them again.
@MainActor
enum RunningClone {
    static func find(_ bundle: URL) -> NSRunningApplication? {
        let path = bundle.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.resolvingSymlinksInPath().path == path && !$0.isTerminated }
    }

    /// Asks the clone to quit, as the Quit menu item does. Throws if it is still open after a while,
    /// for example because of an unsaved document.
    static func replace(_ bundle: URL, _ build: () throws -> URL) async throws {
        guard let app = find(bundle) else { _ = try build(); return }
        app.terminate()
        for _ in 0..<100 where !app.isTerminated { try await Task.sleep(for: .milliseconds(200)) }
        guard app.isTerminated else { throw Failure.stillOpen(app.localizedName ?? bundle.lastPathComponent) }
        try? await Task.sleep(for: .seconds(1)) // helper processes finish a little later
        let result = Result { try build() }
        _ = try? await NSWorkspace.shared.openApplication(at: (try? result.get()) ?? bundle, configuration: NSWorkspace.OpenConfiguration())
        _ = try result.get()
    }

    enum Failure: LocalizedError {
        case stillOpen(String)
        var errorDescription: String? {
            switch self { case .stillOpen(let name): return L("«%@» не закрывается. Закройте клон сами и попробуйте ещё раз.", name) }
        }
    }
}

/// New versions of Dolly itself.
@MainActor
enum SelfUpdate {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private static var isBusy = false

    /// `manual`: started from the menu or settings, so every outcome is reported.
    static func check(manual: Bool) async {
        guard !isBusy, Bundle.main.bundleURL.pathExtension == "app" else { return }
        isBusy = true
        defer { isBusy = false }
        let settings = Preferences.shared
        do {
            let release = try await DollyRelease.latest()
            settings.lastUpdateCheck = Date()
            guard DollyRelease.isNewer(release.version, than: version) else {
                if manual { Alerts.show(L("У вас последняя версия Dolly"), "Dolly \(version)") }
                return
            }
            if !manual, settings.skippedVersion == release.version { return }
            let changes = await release.changes(since: version, language: Language.current)
            switch Alerts.ask(L("Вышла Dolly %@", release.version), L("Сейчас установлена версия %@.", version), details: changes,
                              buttons: [L("Обновить"), L("Позже"), L("Пропустить эту версию")]) {
            case 0: await AppDelegate.finishing { await install(release) }
            case 2: settings.skippedVersion = release.version
            default: break
            }
        } catch {
            // Being offline is normal for a check nobody asked for.
            if manual { Alerts.show(L("Не удалось проверить обновления"), error.localizedDescription) }
        }
    }

    private static func install(_ release: DollyRelease) async {
        let app = Bundle.main.bundleURL
        do {
            try await release.install(over: app)
        } catch {
            if Alerts.ask(L("Dolly не обновлена"), error.localizedDescription, buttons: [L("Открыть страницу загрузки"), L("Отменить")]) == 0 {
                NSWorkspace.shared.open(release.page)
            }
            return
        }
        // Other copies of this app (the window or the background check) still run the old version.
        let mine = ProcessInfo.processInfo.processIdentifier
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other.processIdentifier != mine {
            other.terminate()
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // For a moment after the exit macOS still counts this copy as running, and opening the app fails with error -600.
        relaunch.arguments = ["-c", """
            while kill -0 \(mine) 2>/dev/null; do sleep 0.2; done
            for pause in 0.5 1 2 4; do sleep $pause; /usr/bin/open -n "$0" && exit; done
            """, app.path]
        try? relaunch.run()
        exit(0)
    }

    // MARK: What is new

    private static var changelog: [ChangelogEntry] {
        Bundle.main.url(forResource: "changelog", withExtension: "json").flatMap { try? ChangelogEntry.decode(Data(contentsOf: $0)) } ?? []
    }

    static func showChanges(since old: String? = nil) {
        let text = ChangelogEntry.text(changelog, after: old, upTo: version, language: Language.current)
        guard !text.isEmpty else { return }
        _ = Alerts.ask(L("Что нового в Dolly"), "", details: text, buttons: [L("Понятно")])
    }

    /// Once after every update. `hasClones` tells an update from versions that did not record theirs from a new install.
    static func showChangesAfterUpdate(hasClones: Bool) {
        let settings = Preferences.shared, old = settings.lastVersion ?? (hasClones ? "0.2.0" : nil)
        settings.lastVersion = version
        if let old, DollyRelease.isNewer(version, than: old) { showChanges(since: old) }
    }
}

/// The hourly background check: `Dolly --watch`, started by launchd.
@MainActor
enum Watcher {
    static var service: WatcherService? {
        // Not from a disk image or a bare build: launchd needs a path that stays.
        guard Bundle.main.bundleURL.pathExtension == "app", let executable = Bundle.main.executableURL,
              !executable.path.hasPrefix("/Volumes/"), !executable.path.contains("/AppTranslocation/") else { return nil }
        return WatcherService(executable: executable)
    }

    static func run() async {
        let settings = Preferences.shared
        await updateClones()
        if settings.checksForUpdates, (settings.lastUpdateCheck ?? .distantPast).timeIntervalSinceNow < -24 * 3600 {
            await SelfUpdate.check(manual: false)
        }
    }

    private static func updateClones() async {
        let settings = Preferences.shared
        guard let shortcuts = try? ShortcutStore.read(ShortcutStore.listURL) else { return }
        let outdated = shortcuts.outdatedClones().filter { $0.isSettled() }
        settings.postponed = settings.postponed.filter { id, version in outdated.contains { $0.id.uuidString == id && $0.newVersion == version } }
        if settings.updatesClones {
            // An open clone is left alone: it updates itself the next time it starts.
            for clone in outdated where RunningClone.find(clone.bundle) == nil { _ = try? rebuild(clone, in: shortcuts) }
            return
        }
        let news = outdated.filter { settings.postponed[$0.id.uuidString] != $0.newVersion }
        guard !news.isEmpty else { return }
        let list = news.map { clone in
            "• \(clone.spec.name): \(clone.oldVersion) → \(clone.newVersion)" + (RunningClone.find(clone.bundle) == nil ? "" : " " + L("(сейчас открыт)"))
        }.joined(separator: "\n")
        let answer = Alerts.ask(L("Оригиналы ваших клонов обновились"), list + "\n\n" + L("Открытые клоны закроются и откроются снова."),
                                buttons: [L("Обновить"), L("Позже")], checkbox: L("Дальше обновлять автоматически"))
        if Alerts.isChecked { settings.updatesClones = true }
        guard answer == 0 else {
            for clone in news { settings.postponed[clone.id.uuidString] = clone.newVersion }
            return
        }
        var problems: [String] = []
        for clone in news {
            do {
                try await RunningClone.replace(clone.bundle) { try rebuild(clone, in: shortcuts) }
            } catch {
                problems.append("\(clone.spec.name): \(error.localizedDescription)")
            }
        }
        if !problems.isEmpty { Alerts.show(L("Не все клоны обновились"), problems.joined(separator: "\n")) }
    }

    /// The same settings, name and place: the saved list does not change.
    static func rebuild(_ clone: OutdatedClone, in shortcuts: [ShortcutSpec]) throws -> URL {
        guard let launcher = ShortcutBuilder.locateLauncher() else { throw BuildError.launcherMissing }
        return try ShortcutBuilder(launcherURL: launcher).build(clone.spec, replacing: clone.bundle)
    }
}

@MainActor
enum Alerts {
    private(set) static var isChecked = false

    static func show(_ title: String, _ text: String) { _ = ask(title, text, buttons: ["OK"]) }

    /// Returns the index of the pressed button.
    static func ask(_ title: String, _ text: String, details: String? = nil, buttons: [String], checkbox: String? = nil) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        for button in buttons { alert.addButton(withTitle: button) }
        if buttons.count > 1 { alert.buttons[1].keyEquivalent = "\u{1b}" }
        if let details {
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 380, height: 220)
            scroll.borderType = .noBorder
            if let view = scroll.documentView as? NSTextView {
                view.isEditable = false
                view.drawsBackground = false
                view.font = .systemFont(ofSize: 13)
                view.textColor = .labelColor
                view.string = details
            }
            scroll.drawsBackground = false
            alert.accessoryView = scroll
        }
        if let checkbox {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = checkbox
        }
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        isChecked = alert.suppressionButton?.state == .on
        return answer.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
