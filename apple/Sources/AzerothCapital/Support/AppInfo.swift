import AppKit
import Foundation
import Security

/// Version of this build and how to update it.
enum AppInfo {
    private static func info(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    static var version: String { info("CFBundleShortVersionString") ?? "dev" }
    /// The CI run that built the app (or the local commit count).
    static var build: String { info("CFBundleVersion") ?? "0" }
    static var commit: String? { info("AzerothCapitalCommit").flatMap { $0.isEmpty || $0 == "__COMMIT__" ? nil : $0 } }

    /// What the bundled addon's self-test reports as its build
    /// ("<build>-<commit>"); nil in development builds.
    static var addonBuild: String? { commit.map { "\(build)-\($0)" } }

    /// Where to say what works and what does not: the site's feedback page
    /// (it posts to the project's Discord) and the Discord itself.
    static let discordURL = URL(string: "https://discord.gg/Mbw7CKqhy")!

    /// The feedback page in the app's language, told this version:
    /// ".../feedback/?v=0.17.0&p=mac".
    static var feedbackURL: URL {
        // The website speaks Italian and English: every other language reads the English page.
        let base = ["it": "https://azerothcapital.com/it/feedback/"][Lang.current] ?? "https://azerothcapital.com/feedback/"
        var c = URLComponents(string: base)!
        c.queryItems = [URLQueryItem(name: "v", value: version), URLQueryItem(name: "p", value: "mac")]
        return c.url ?? URL(string: base)!
    }

    /// This build's processor: the Mac app is built for Apple silicon and,
    /// separately, for Intel.
    static var isIntelBuild: Bool {
        #if arch(x86_64)
        return true
        #else
        return false
        #endif
    }

    /// An Intel build running on Apple silicon (Rosetta): the Apple silicon
    /// build is the one to install.
    static var translated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    /// The release's disk image for this Mac: `AzerothCapital-<v>-intel.dmg`
    /// on an Intel Mac, `AzerothCapital-<v>.dmg` on Apple silicon. Nil when
    /// the release has none for it (releases before 0.14.3 had no Intel
    /// build).
    static func diskImage(in files: [String]) -> String? {
        let intel = isIntelBuild && !translated
        return files.first { name in
            name.hasSuffix(".dmg") && name.hasSuffix("-intel.dmg") == intel
        }
    }

    /// The disk image of `version` for this Mac, as `diskImage(in:)` picks
    /// it in a release: what going back to that version installs.
    static func diskImageName(version: String) -> String {
        "AzerothCapital-\(version)\(isIntelBuild && !translated ? "-intel" : "").dmg"
    }

    /// The system, for the diagnostics: "macOS 14.5 (Build 23F79) (arm64)".
    static var platformLine: String {
        let arch = isIntelBuild ? (translated ? "x86_64 on Apple silicon" : "x86_64") : "arm64"
        return "macOS \(ProcessInfo.processInfo.operatingSystemVersionString) (\(arch))"
    }

    static var versionLine: String {
        var line = "\(version) (build \(build))"
        if let commit { line += " · \(commit)" }
        return line
    }

    /// Signed with a Developer ID (a release built with the project's
    /// certificate, notarized by Apple): macOS opens a disk image the app
    /// downloads without "Open Anyway". Ad hoc and local signatures (test
    /// builds, `update-mac.sh`'s own) have no team.
    static let developerSigned: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return false }
        return (dict[kSecCodeInfoTeamIdentifier as String] as? String)?.isEmpty == false
    }()

    /// The bundled update script, run from Terminal: the sandboxed app
    /// cannot replace itself.
    static var updateCommand: String {
        updateCommand(for: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/update-mac.sh").path)
    }

    /// The same script for the latest test build (`--ci`).
    static var testBuildCommand: String { updateCommand + " --ci" }

    /// Puts the update command on the clipboard.
    static func copyUpdateCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(updateCommand, forType: .string)
    }

    /// The command for a script at `path`, safe to paste whatever the folder
    /// is called: in single quotes the shell expands nothing (`$(…)`,
    /// backticks, `\`), and a quote in the path is closed, escaped and
    /// reopened.
    static func updateCommand(for path: String) -> String {
        "bash '" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
