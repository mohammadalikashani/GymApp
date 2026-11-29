import Foundation
import Observation
import GymDomain
import GymCore

enum AppearanceMode: String, CaseIterable {
    case dark, light, system
}

/// User preferences, persisted in UserDefaults. Changing `language` switches the whole UI instantly.
@Observable
@MainActor
final class AppSettings {
    private let defaults: UserDefaults

    var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: "language"); rebuildCalendar() } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var autoStartRest: Bool { didSet { defaults.set(autoStartRest, forKey: "autoStartRest") } }
    var restRangePolicy: RestRangePolicy { didSet { defaults.set(restRangePolicy.rawValue, forKey: "restRangePolicy") } }
    var fallbackRestSeconds: Int { didSet { defaults.set(fallbackRestSeconds, forKey: "fallbackRestSeconds") } }
    var restPresets: [Int] { didSet { defaults.set(restPresets, forKey: "restPresets") } }
    var restEndNotifications: Bool { didSet { defaults.set(restEndNotifications, forKey: "restEndNotifications") } }
    var showSuggestions: Bool { didSet { defaults.set(showSuggestions, forKey: "showSuggestions") } }
    var saveWorkoutsToHealth: Bool { didSet { defaults.set(saveWorkoutsToHealth, forKey: "saveWorkoutsToHealth") } }
    var restSound: Bool { didSet { defaults.set(restSound, forKey: "restSound") } }

    private(set) var calendar: AppCalendar

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let lang = defaults.string(forKey: "language").flatMap(AppLanguage.init(rawValue:))
            ?? (Locale.preferredLanguages.first?.hasPrefix("fa") == true ? .persian : .english)
        language = lang
        appearance = defaults.string(forKey: "appearance").flatMap(AppearanceMode.init(rawValue:)) ?? .dark
        autoStartRest = defaults.object(forKey: "autoStartRest") as? Bool ?? true
        restRangePolicy = defaults.string(forKey: "restRangePolicy").flatMap(RestRangePolicy.init(rawValue:)) ?? .maximum
        fallbackRestSeconds = defaults.object(forKey: "fallbackRestSeconds") as? Int ?? 60
        restPresets = defaults.array(forKey: "restPresets") as? [Int] ?? [30, 45, 60, 90, 120]
        restEndNotifications = defaults.object(forKey: "restEndNotifications") as? Bool ?? true
        showSuggestions = defaults.object(forKey: "showSuggestions") as? Bool ?? true
        saveWorkoutsToHealth = defaults.object(forKey: "saveWorkoutsToHealth") as? Bool ?? true
        restSound = defaults.object(forKey: "restSound") as? Bool ?? true
        calendar = AppCalendar(language: lang)
    }

    private func rebuildCalendar() { calendar = AppCalendar(language: language) }

    var workoutPreferences: WorkoutPreferences {
        WorkoutPreferences(autoStartRest: autoStartRest, restRangePolicy: restRangePolicy, fallbackRestSeconds: fallbackRestSeconds)
    }

    var locale: Locale { calendar.locale }
    var isRTL: Bool { language.isRightToLeft }

    /// Localised UI string. Keys are the English text; Persian lives in fa.lproj/Localizable.strings.
    func t(_ key: String) -> String { L10n.string(key, language) }

    /// Localised format string with arguments, e.g. t("Set %@ of %@", n, total).
    func t(_ key: String, _ args: String...) -> String {
        String(format: L10n.string(key, language), arguments: args.map { $0 as CVarArg })
    }

    func num(_ n: Int) -> String { calendar.number(n) }
    func dec(_ d: Double) -> String { calendar.decimal(d) }
}

/// In-app language lookup, independent of the device language.
enum L10n {
    private static let bundles: [AppLanguage: Bundle] = {
        var out: [AppLanguage: Bundle] = [:]
        for lang in AppLanguage.allCases {
            if let path = Bundle.main.path(forResource: lang.rawValue, ofType: "lproj"), let b = Bundle(path: path) {
                out[lang] = b
            }
        }
        return out
    }()

    static func string(_ key: String, _ language: AppLanguage) -> String {
        guard let bundle = bundles[language] else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
