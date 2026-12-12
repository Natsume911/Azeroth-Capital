import Foundation
import CapitalCore

/// The app speaks Italian or English, chosen in the settings. Strings are
/// written inline as pairs so every screen stays readable in both languages
/// and the same choice drives the engine's messages.
enum Lang {
    /// The system's language: Italian for an Italian system, else English.
    static var system: String {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("it") == true ? "it" : "en"
    }

    static var current: String = system

    /// The language to speak with these settings: the system's until the
    /// welcome screen is done (the stored one is only the engine's default
    /// then), the one chosen after.
    static func of(_ s: AppSettings) -> String {
        s.termsAcknowledged ? s.language : system
    }
}

/// `L("Mercato", "Market")`
@inline(__always)
func L(_ italian: String, _ english: String) -> String {
    Lang.current == "it" ? italian : english
}
