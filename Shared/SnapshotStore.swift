import Foundation

/// Reads and writes the usage snapshot shared between the menu bar app (writer) and the widget (reader).
///
/// The widget extension is sandboxed and the app is signed without a team, so an App Group is not
/// available. Instead the file lives at a fixed path in the user's real home directory, and the
/// widget's entitlements grant read-only access to that one directory.
struct SnapshotStore {
    static let folderName = "ClaudeUsage"
    static let shared = SnapshotStore(directory: defaultDirectory)

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("usage.json") }

    /// `~/Library/Application Support/ClaudeUsage`, resolved against the real home directory:
    /// inside the widget's sandbox `NSHomeDirectory()` points at the container instead.
    static var defaultDirectory: URL {
        let home: URL
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            home = URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        } else {
            home = FileManager.default.homeDirectoryForCurrentUser
        }
        return home.appendingPathComponent("Library/Application Support/\(folderName)", isDirectory: true)
    }

    func load() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UsageSnapshot.self, from: data)
    }

    func save(_ snapshot: UsageSnapshot) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
