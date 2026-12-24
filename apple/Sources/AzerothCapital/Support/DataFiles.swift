import Foundation

/// The files of the app's data when the engine cannot open them (a damaged
/// database): the copies kept beside it are still good, and Settings, where
/// they are put back, cannot open without the data. Foundation only, as
/// Rules.swift (scripts/test_app_rules.py runs it).
enum DataFiles {
    /// A copy of the data: `capital-1790000000-daily-v31.sqlite` in the
    /// `backups` folder, as the engine names them.
    struct Copy: Equatable {
        let url: URL
        let at: Date
    }

    /// The newest copy of the database at `db`, without those in `skipping`
    /// (put back already, and not read either).
    static func newestCopy(of db: URL, skipping: Set<URL> = []) -> Copy? {
        let folder = db.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        let start = db.deletingPathExtension().lastPathComponent + "-"
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file -> Copy? in
            let name = file.lastPathComponent
            guard name.hasPrefix(start), file.pathExtension == "sqlite", !skipping.contains(file),
                  let stamp = name.dropFirst(start.count).split(separator: "-").first, let at = TimeInterval(String(stamp)),
                  isDatabase(file) else { return nil }
            return Copy(url: file, at: Date(timeIntervalSince1970: at))
        }.max { $0.at < $1.at }
    }

    /// Whether the file starts as a database does.
    private static func isDatabase(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 15)) ?? Data()
        return head == Data("SQLite format 3".utf8)
    }

    /// Sets the database at `db` aside, beside it and with its journal files
    /// (nothing is deleted), and puts `copy` in its place; without one the
    /// app starts with empty data.
    static func replace(_ db: URL, with copy: URL?, now: Date) throws {
        let fm = FileManager.default
        let aside = db.deletingPathExtension().path + "-damaged-\(Int(now.timeIntervalSince1970)).sqlite"
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: db.path + suffix) {
            try fm.moveItem(atPath: db.path + suffix, toPath: aside + suffix)
        }
        if let copy { try fm.copyItem(at: copy, to: db) }
    }
}
