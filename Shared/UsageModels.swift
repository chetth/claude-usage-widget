import Foundation

/// How close a limit is to being exhausted. Drives colour only.
enum UsageSeverity: String, Codable, Comparable {
    case normal, warning, critical

    private var rank: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    static func < (lhs: UsageSeverity, rhs: UsageSeverity) -> Bool { lhs.rank < rhs.rank }

    static func forPercent(_ percent: Double) -> UsageSeverity {
        if percent >= 90 { return .critical }
        if percent >= 75 { return .warning }
        return .normal
    }
}

/// One plan limit window (5-hour session, weekly, weekly per model, ...).
struct UsageLimit: Codable, Equatable, Identifiable {
    enum Group: String, Codable {
        case session, weekly, other

        var sortOrder: Int {
            switch self {
            case .session: return 0
            case .weekly: return 1
            case .other: return 2
            }
        }
    }

    let id: String
    let title: String
    let group: Group
    /// Percent of the window consumed, as rounded by the server (matches /usage in Claude Code).
    let percent: Double
    let resetsAt: Date?
    let severity: UsageSeverity

    /// True once the window's reset time has passed: `percent` then describes the previous window.
    func hasReset(at date: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= date
    }

    var clampedFraction: Double { min(max(percent / 100, 0), 1) }
}

/// What the menu bar app writes to disk and the widget reads. Holds no credentials or identity.
struct UsageSnapshot: Codable, Equatable {
    let fetchedAt: Date
    let plan: String?
    let limits: [UsageLimit]

    var session: UsageLimit? { limits.first { $0.group == .session } }

    func isStale(at date: Date, after interval: TimeInterval = 30 * 60) -> Bool {
        date.timeIntervalSince(fetchedAt) > interval
    }

    var planDisplayName: String? {
        guard let plan, !plan.isEmpty else { return nil }
        return plan.prefix(1).uppercased() + plan.dropFirst()
    }

    /// Sample data for the widget gallery and placeholders.
    static let placeholder = UsageSnapshot(
        fetchedAt: Date(),
        plan: "team",
        limits: [
            UsageLimit(id: "session", title: "Session (5h)", group: .session, percent: 42,
                       resetsAt: Date().addingTimeInterval(2.5 * 3600), severity: .normal),
            UsageLimit(id: "weekly_all", title: "Weekly · All models", group: .weekly, percent: 18,
                       resetsAt: Date().addingTimeInterval(4 * 86400), severity: .normal),
        ]
    )
}
