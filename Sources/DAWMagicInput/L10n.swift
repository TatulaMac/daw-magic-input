import Foundation
import Synchronization

/// All user-facing strings come from Localizable.xcstrings. Never put user-facing text
/// directly in the UI code.
///
/// The language can be chosen in the menu (owner, 2026-12-05: to review every new
/// feature in Czech and English side by side). Adding a language later = add its
/// translations to the String Catalog and its code to `languages`.
enum Localization {
    /// Languages the app is translated into (String Catalog codes).
    static let languages = ["en", "cs"]
    /// Stored choice: "system" or a language code.
    static let systemChoice = "system"

    private struct Current { var bundle: Bundle; var locale: Locale }
    private static let current = Mutex(Current(bundle: Bundle.module, locale: .autoupdatingCurrent))

    static var bundle: Bundle { current.withLock { $0.bundle } }
    /// For numbers, percentages etc., so they match the language.
    static var locale: Locale { current.withLock { $0.locale } }

    /// "system" follows macOS; otherwise strings come from that language's .lproj.
    static func use(_ choice: String) {
        guard choice != systemChoice, languages.contains(choice),
              let path = Bundle.module.path(forResource: choice, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            current.withLock { $0 = Current(bundle: Bundle.module, locale: .autoupdatingCurrent) }
            return
        }
        current.withLock { $0 = Current(bundle: bundle, locale: Locale(identifier: choice)) }
    }

    /// A language's own name ("English", "Čeština"), the same in every UI language.
    static func nativeName(_ code: String) -> String {
        let name = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Localization.bundle, locale: Localization.locale)
}
