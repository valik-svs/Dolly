import DollyCore
import DollyShared
import Foundation

/// User settings, shared between the app and its background check.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    @Published var updatesClones: Bool { didSet { defaults.set(updatesClones, forKey: "updatesClones") } }
    @Published var checksForUpdates: Bool { didSet { defaults.set(checksForUpdates, forKey: "checksForUpdates") } }
    /// Language code; empty = like the system.
    @Published var language: String {
        didSet {
            defaults.set(language, forKey: "language")
            // Menus made by macOS follow this after a restart.
            if language.isEmpty { defaults.removeObject(forKey: "AppleLanguages") } else { defaults.set([language], forKey: "AppleLanguages") }
            Language.apply(language)
        }
    }

    private init() {
        defaults.register(defaults: ["checksForUpdates": true])
        updatesClones = defaults.bool(forKey: "updatesClones")
        checksForUpdates = defaults.bool(forKey: "checksForUpdates")
        language = defaults.string(forKey: "language") ?? ""
        Language.apply(language)
    }

    // MARK: Notes between runs

    var lastVersion: String? {
        get { defaults.string(forKey: "lastVersion") }
        set { defaults.set(newValue, forKey: "lastVersion") }
    }
    var lastUpdateCheck: Date? {
        get { defaults.object(forKey: "lastUpdateCheck") as? Date }
        set { defaults.set(newValue, forKey: "lastUpdateCheck") }
    }
    var skippedVersion: String? {
        get { defaults.string(forKey: "skippedVersion") }
        set { defaults.set(newValue, forKey: "skippedVersion") }
    }
    var askedAboutWatcher: Bool {
        get { defaults.bool(forKey: "askedAboutWatcher") }
        set { defaults.set(newValue, forKey: "askedAboutWatcher") }
    }
    /// Clone ID -> version of the original the user already answered "later" to.
    var postponed: [String: String] {
        get { defaults.dictionary(forKey: "postponedClones") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "postponedClones") }
    }
}

/// Languages of the interface. To add one: a file in Resources/Localizations, a line here,
/// the code in Info.plist and texts in changelog.json.
enum Language {
    static let all: [(code: String, name: String)] = [
        ("ru", "Русский"), ("en", "English"), ("zh-Hans", "简体中文"), ("ja", "日本語"), ("pt-BR", "Português (Brasil)"), ("es", "Español"),
    ]
    @MainActor private(set) static var current = "ru"

    /// The best match for the preferred languages of the system; English if there is none.
    static func match(_ preferred: [String]) -> String {
        for wanted in preferred {
            let base = wanted.prefix { $0 != "-" }
            if let found = all.first(where: { $0.code == wanted }) ?? all.first(where: { $0.code.prefix { $0 != "-" } == base }) { return found.code }
        }
        return "en"
    }

    @MainActor static func apply(_ code: String) {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
        current = all.contains { $0.code == code } ? code : match(global ?? Locale.preferredLanguages)
        guard current != "ru", let url = Bundle.main.url(forResource: current, withExtension: "json", subdirectory: "Localizations"),
              let table = try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)) else {
            L10n.table = [:]
            return
        }
        L10n.table = table
    }
}
