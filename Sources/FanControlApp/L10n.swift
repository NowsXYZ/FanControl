import Foundation

/// App language: follows the system unless overridden in the menu (Language / 语言).
enum L10n {
    enum Choice: String { case system, zh, en }
    private static let key = "language"

    static var choice: Choice {
        get { Choice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key); applyToSystemMenus() }
    }

    /// AppKit localizes the menu items it adds itself (Dictation, Emoji & Symbols, Full Screen...)
    /// from AppleLanguages. Keep that in step with our own choice; takes effect at process start,
    /// so call before NSApplication is created (the dashboard process is relaunched on change).
    static func applyToSystemMenus() {
        let d = UserDefaults.standard
        switch choice {
        case .system: d.removeObject(forKey: "AppleLanguages")
        case .zh: d.set(["zh-Hans"], forKey: "AppleLanguages")
        case .en: d.set(["en"], forKey: "AppleLanguages")
        }
    }

    static var isChinese: Bool {
        switch choice {
        case .zh: return true
        case .en: return false
        case .system:
            // The system's languages, not ours (AppleLanguages in our domain mirrors the choice).
            let global = UserDefaults(suiteName: UserDefaults.globalDomain)?.stringArray(forKey: "AppleLanguages")
            return (global ?? Locale.preferredLanguages).first?.hasPrefix("zh") ?? false
        }
    }

    /// Code passed to the dashboard (?lang=).
    static var code: String { isChinese ? "zh" : "en" }
}

/// Pick the string for the current language.
func tr(_ zh: String, _ en: String) -> String { L10n.isChinese ? zh : en }
