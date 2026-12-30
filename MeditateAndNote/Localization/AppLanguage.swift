import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, uk, ru

    var id: String { rawValue }

    /// Language code actually used when this selection is active.
    func resolvedCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        switch self {
        case .en: return "en"
        case .uk: return "uk"
        case .ru: return "ru"
        case .system:
            for preferred in preferredLanguages {
                let code = preferred.lowercased()
                if code.hasPrefix("uk") { return "uk" }
                if code.hasPrefix("ru") { return "ru" }
                if code.hasPrefix("en") { return "en" }
            }
            return "en"
        }
    }

    /// Native display name; `system` is localized by the caller/catalog.
    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .en: return "English"
        case .uk: return "Українська"
        case .ru: return "Русский"
        }
    }
}
