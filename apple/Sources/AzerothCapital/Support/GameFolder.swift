import AppKit
import Foundation
import UniformTypeIdentifiers

/// Access to the user's `_forever_` folder.
///
/// The app runs in the macOS sandbox: it can only touch folders the user
/// picked in an open panel. The choice is remembered as a security-scoped
/// bookmark, so the user selects the folder once.
enum GameFolder {
    private static let bookmarkKey = "wowFolderBookmark"

    /// Resolves the remembered folder, if any.
    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        // A stale bookmark can only be renewed while access is granted.
        if stale { withAccess(url) { remember($0) } }
        return url
    }

    static func remember(_ url: URL) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    /// Asks the user to choose the `_forever_` folder. The choice is not
    /// remembered here: the caller checks it first, so a wrong pick never
    /// replaces a good folder.
    @MainActor
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Scegli", "Choose")
        panel.message = L(
            "Seleziona la cartella _forever_ dentro World of Warcraft (di solito /Applicazioni/World of Warcraft/_forever_).",
            "Select the _forever_ folder inside World of Warcraft (usually /Applications/World of Warcraft/_forever_)."
        )
        let defaultURL = URL(fileURLWithPath: "/Applications/World of Warcraft/_forever_")
        if FileManager.default.fileExists(atPath: defaultURL.path) { panel.directoryURL = defaultURL }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// Runs `body` with access to the folder granted by the sandbox.
    static func withAccess<T>(_ url: URL, _ body: (URL) throws -> T) rethrows -> T {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        return try body(url)
    }

    /// Saves text the user chose to export (sandbox: through a save panel).
    @MainActor
    static func saveText(_ text: String, suggestedName: String) -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The addon bundled inside the app.
    static var bundledAddon: URL? {
        let url = Bundle.main.resourceURL?.appendingPathComponent("Addon/AzerothCapital", isDirectory: true)
        guard let url, FileManager.default.fileExists(atPath: url.appendingPathComponent("AzerothCapital.toc").path) else { return nil }
        return url
    }
}
