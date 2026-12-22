import DollyCore
import DollyShared
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = Preferences.shared
    @State private var isWatching = Watcher.service?.isInstalled ?? false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Picker(L("Язык"), selection: $settings.language) {
                    Text(L("Как в системе")).tag("")
                    Divider()
                    ForEach(Language.all, id: \.code) { Text($0.name).tag($0.code) }
                }
            }
            Section(L("Клоны")) {
                Toggle(L("Следить за обновлениями в фоне"), isOn: Binding(get: { isWatching }, set: watch))
                    .disabled(Watcher.service == nil)
                caption(Watcher.service == nil ? L("Сначала перенесите Dolly в папку «Программы».")
                        : L("Раз в час и при входе в систему Dolly ненадолго запускается и проверяет, не обновились ли оригиналы. Раз в день ищет новую версию самой Dolly."))
                Toggle(L("Обновлять клоны автоматически"), isOn: $settings.updatesClones)
                caption(L("Открытые клоны не трогает: они обновятся при следующем запуске."))
                if let error { Text(error).foregroundStyle(.red) }
            }
            Section("Dolly \(SelfUpdate.version)") {
                Toggle(L("Проверять новые версии Dolly"), isOn: $settings.checksForUpdates)
                HStack {
                    Button(L("Проверить сейчас")) { Task { await SelfUpdate.check(manual: true) } }
                    Button(L("Что нового")) { SelfUpdate.showChanges() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .navigationTitle(L("Настройки"))
        .onAppear { isWatching = Watcher.service?.isInstalled ?? false }
    }

    private func watch(_ on: Bool) {
        error = nil
        do {
            if on { try Watcher.service?.install() } else { try Watcher.service?.remove() }
            Preferences.shared.askedAboutWatcher = true
        } catch {
            self.error = L("macOS не дала включить фоновую проверку.")
        }
        isWatching = Watcher.service?.isInstalled ?? false
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }
}
