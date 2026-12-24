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

    /// Whether a folder was chosen, reachable now or not.
    static var chosenBefore: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// Resolves the remembered folder, if any. Nil too when its disk is not
    /// connected; asked over and over then, so it never puts up a window nor
    /// tries to mount a disk.
    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) else {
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

    /// Whether the game's folder and its saves can be read now: a disk
    /// unplugged or a permission taken back looks like a game that has
    /// never saved.
    static func canRead(_ url: URL) -> Bool {
        withAccess(url) { folder in
            let fm = FileManager.default
            guard (try? fm.contentsOfDirectory(atPath: folder.path)) != nil else { return false }
            let saves = folder.appendingPathComponent("WTF").path
            return !fm.fileExists(atPath: saves) || (try? fm.contentsOfDirectory(atPath: saves)) != nil
        }
    }

    /// Asks the user to choose the game's folder: `_forever_`, or the World
    /// of Warcraft folder that holds it. The choice is not remembered here:
    /// the caller checks it first, so a wrong pick never replaces a good
    /// folder.
    @MainActor
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Scegli", "Choose")
        panel.message = L(
            "Scegli la cartella World of Warcraft, di solito in Applicazioni (o _forever_ al suo interno). L'app ci scrive solo il suo addon.",
            "Choose the World of Warcraft folder, usually in Applications (or _forever_ inside it). The app writes only its addon there."
        )
        let defaultURL = URL(fileURLWithPath: "/Applications/World of Warcraft")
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
        saveText(text, suggestedName: suggestedName, type: .commaSeparatedText) != nil
    }

    /// The same for any kind of text; where it went (nil: cancelled or not
    /// written).
    @MainActor
    static func saveText(_ text: String, suggestedName: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// The addon bundled inside the app.
    static var bundledAddon: URL? {
        let url = Bundle.main.resourceURL?.appendingPathComponent("Addon/AzerothCapital", isDirectory: true)
        guard let url, FileManager.default.fileExists(atPath: url.appendingPathComponent("AzerothCapital.toc").path) else { return nil }
        return url
    }
}

/// The World of Warcraft folder itself (the one with `.build.info` and
/// `Data`), read only: the Maps page draws the real map of a zone from the
/// game's own files there. Chosen with the game's folder (`AppModel
/// .chooseGameFolder`) or, when only `_forever_` was, from the Maps page;
/// remembered as a read-only security-scoped bookmark of its own.
enum GameRoot {
    private static let bookmarkKey = "wowRootBookmark"

    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { GameFolder.withAccess(url) { remember($0) } }
        return url
    }

    static func remember(_ url: URL) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    /// A real installation: its build list and its storage.
    static func looksRight(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent(".build.info").path) && fm.fileExists(atPath: url.appendingPathComponent("Data").path)
    }

    enum Choice {
        case chosen(URL), cancelled, wrong
    }

    /// Asks for the World of Warcraft folder; remembered only when it is one.
    /// `forever`: the game's `_forever_` folder already known, whose parent
    /// is the folder asked for: the panel opens on it, one click chooses it.
    @MainActor
    static func choose(near forever: URL? = nil) -> Choice {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Scegli", "Choose")
        panel.message = L(
            "Seleziona la cartella World of Warcraft (quella che contiene _forever_ e Data, di solito in Applicazioni). L'app legge da lì le immagini delle mappe, senza modificare nulla.",
            "Select the World of Warcraft folder (the one holding _forever_ and Data, usually in Applications). The app reads the map images from there and changes nothing."
        )
        let defaultURL = forever?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/Applications/World of Warcraft")
        if FileManager.default.fileExists(atPath: defaultURL.path) { panel.directoryURL = defaultURL }
        guard panel.runModal() == .OK, let url = panel.url else { return .cancelled }
        guard GameFolder.withAccess(url, { looksRight($0) }) else { return .wrong }
        remember(url)
        return .chosen(url)
    }

    /// Where the maps drawn are kept (the app's own cache folder).
    static var cache: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Maps", isDirectory: true)
    }
}
