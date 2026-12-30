import Foundation
import Observation

@MainActor
@Observable
final class LanguageManager {
    static let shared = LanguageManager()
    static let storageKey = "app.language"

    private let defaults: UserDefaults
    private let preferredLanguages: () -> [String]

    var selection: AppLanguage {
        didSet { defaults.set(selection.rawValue, forKey: Self.storageKey) }
    }

    init(defaults: UserDefaults = .standard, preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.defaults = defaults
        self.preferredLanguages = preferredLanguages
        let raw = defaults.string(forKey: Self.storageKey)
        self.selection = raw.flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    var resolvedCode: String { selection.resolvedCode(preferredLanguages: preferredLanguages()) }
    var locale: Locale { Locale(identifier: resolvedCode) }

    /// Bundle for the resolved language (for `String(localized:bundle:)` outside SwiftUI).
    var localizedBundle: Bundle {
        guard let path = Bundle.main.path(forResource: resolvedCode, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }

    func localized(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: localizedBundle)
    }
}
