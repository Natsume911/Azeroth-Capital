import Foundation

/// The app speaks Italian or English, chosen in the settings. Strings are
/// written inline as pairs so every screen stays readable in both languages
/// and the same choice drives the engine's messages.
enum Lang {
    static var current: String = {
        Locale.preferredLanguages.first?.hasPrefix("it") == true ? "it" : "en"
    }()
}

/// `L("Mercato", "Market")`
@inline(__always)
func L(_ italian: String, _ english: String) -> String {
    Lang.current == "it" ? italian : english
}
