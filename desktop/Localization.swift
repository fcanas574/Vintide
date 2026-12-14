import Foundation

enum AppLanguage {
    static let key = "vintideLanguage"
    static let choices = ["en", "de", "es", "fr", "it", "pt-BR", "zh-Hans", "zh-Hant", "ja", "ko"]

    static func name(_ code: String) -> String {
        Locale(identifier: code).localizedString(forIdentifier: code) ?? code
    }

    static func locale(_ code: String) -> Locale {
        choices.contains(code) ? Locale(identifier: code) : .autoupdatingCurrent
    }

    static func bundle(_ code: String) -> Bundle {
        guard choices.contains(code), let url = Bundle.main.url(forResource: code, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return .main }
        return bundle
    }
}

// Views formatting strings here observe the SwiftUI locale so changing the
// language refreshes their text without recreating the view or its session.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let code = UserDefaults.standard.string(forKey: AppLanguage.key) ?? ""
    let format = AppLanguage.bundle(code).localizedString(forKey: key, value: nil, table: nil)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: AppLanguage.locale(code), arguments: arguments)
}
