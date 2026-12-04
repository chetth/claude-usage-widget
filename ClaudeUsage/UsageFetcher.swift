import Foundation

/// Fetches plan usage by asking the locally installed Claude Code CLI.
///
/// The CLI is started in headless mode and sent a single `get_usage` control request. It reads
/// its own credentials and talks to Anthropic itself; this app never sees the OAuth token, and
/// no prompt is sent to a model, so a fetch consumes no plan usage.
struct UsageFetcher {

    enum FetchError: Error, LocalizedError {
        case cliNotFound
        case timedOut
        case cliFailed(status: Int32, stderr: String)

        var errorDescription: String? {
            switch self {
            case .cliNotFound:
                return "Claude Code CLI not found. Install it, or set its path with: defaults write \(Bundle.main.bundleIdentifier ?? "dev.local.ClaudeUsage") claudePath /path/to/claude"
            case .timedOut:
                return "Claude Code did not answer in time."
            case .cliFailed(let status, let stderr):
                let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return "Claude Code exited with status \(status)" + (detail.isEmpty ? "." : ": \(detail.suffix(200))")
            }
        }
    }

    static let pathDefaultsKey = "claudePath"
    var timeout: TimeInterval = 30

    func fetch() async throws -> UsageSnapshot {
        guard let cli = Self.locateCLI() else { throw FetchError.cliNotFound }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try run(cli: cli) })
            }
        }
    }

    static func locateCLI() -> URL? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        let candidates = [
            UserDefaults.standard.string(forKey: pathDefaultsKey),
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        return candidates
            .compactMap { $0 }
            .map { NSString(string: $0).expandingTildeInPath }
            .first { fileManager.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    private func run(cli: URL) throws -> UsageSnapshot {
        // An empty working directory of our own: no project settings, MCP config or CLAUDE.md apply.
        let workDirectory = SnapshotStore.shared.directory.appendingPathComponent("cli", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])

        let process = Process()
        process.executableURL = cli
        process.currentDirectoryURL = workDirectory
        process.arguments = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            // Keep each poll side-effect free: no user hooks or plugins, no MCP servers, no transcript.
            "--setting-sources", "",
            "--no-session-persistence",
            "--mcp-config", #"{"mcpServers":{}}"#,
            "--strict-mcp-config",
        ]
        var environment = ProcessInfo.processInfo.environment
        // Make sure the CLI uses the claude.ai login rather than an API key, and does not think it is nested.
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            environment.removeValue(forKey: key)
        }
        process.environment = environment

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()

        let requestID = UUID().uuidString
        try? stdin.fileHandleForWriting.write(contentsOf: UsageParser.requestLine(requestID: requestID))
        try? stdin.fileHandleForWriting.close()

        let timedOut = Flag()
        let watchdog = DispatchWorkItem {
            timedOut.set()
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        // Drain stderr concurrently so a chatty CLI cannot block on a full pipe.
        var errorData = Data()
        let errorDrained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            errorData = stderr.fileHandleForReading.readDataToEndOfFile()
            errorDrained.signal()
        }
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        errorDrained.wait()

        if timedOut.isSet { throw FetchError.timedOut }
        do {
            let payload = try UsageParser.payload(fromStreamOutput: output, requestID: requestID)
            return try UsageParser.snapshot(fromPayload: payload, fetchedAt: Date())
        } catch UsageParseError.noControlResponse where process.terminationStatus != 0 {
            throw FetchError.cliFailed(status: process.terminationStatus,
                                       stderr: String(decoding: errorData, as: UTF8.self))
        }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock(); defer { lock.unlock() }
        value = true
    }
}
