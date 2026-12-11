import AppKit
import Foundation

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

    static var versionLine: String {
        var line = "\(version) (build \(build))"
        if let commit { line += " · \(commit)" }
        return line
    }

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
