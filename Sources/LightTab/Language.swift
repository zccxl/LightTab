import Foundation

enum Language: String, CaseIterable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    private static let key = "LightTab.language"
    static var selection = Language(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system {
        didSet { UserDefaults.standard.set(selection.rawValue, forKey: key) }
    }

    private static let preferred = Bundle.preferredLocalizations(
        from: [english.rawValue, chinese.rawValue], forPreferences: Locale.preferredLanguages
    ).first

    static var current: Language {
        let selected = selection
        if selected != .system { return selected }
        return preferred == chinese.rawValue ? .chinese : .english
    }

    var title: String {
        switch self {
        case .system: return L10n.text("language.system")
        case .chinese: return "简体中文"
        case .english: return "English"
        }
    }
}

enum L10n {
    // SwiftPM puts resources in a module bundle. The standalone app and tests
    // keep the same .lproj directories in their own resource directory.
    private static func strings(_ language: Language) -> Bundle {
        #if SWIFT_PACKAGE
        let resources = Bundle.module
        #else
        let resources = Bundle.main
        #endif
        let folder = resources.resourceURL!.appendingPathComponent(language.rawValue + ".lproj")
        return Bundle(url: folder) ?? resources
    }

    private static let english = strings(.english)
    private static let chinese = strings(.chinese)

    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let bundle = Language.current == .chinese ? chinese : english
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? format : String(format: format, arguments: arguments)
    }
}
