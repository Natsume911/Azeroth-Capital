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
        let script = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/update-mac.sh").path
        return "bash \"\(script)\""
    }
}
