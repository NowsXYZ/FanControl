import Foundation

/// App language: follows the system unless overridden in the menu (Language / 语言).
enum L10n {
    enum Choice: String { case system, zh, en }
    private static let key = "language"

    static var choice: Choice {
        get { Choice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    static var isChinese: Bool {
        switch choice {
        case .zh: return true
        case .en: return false
        case .system: return Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        }
    }

    /// Code passed to the dashboard (?lang=).
    static var code: String { isChinese ? "zh" : "en" }
}

/// Pick the string for the current language.
func tr(_ zh: String, _ en: String) -> String { L10n.isChinese ? zh : en }
