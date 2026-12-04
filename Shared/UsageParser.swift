import Foundation

enum UsageParseError: Error, Equatable, LocalizedError {
    /// The CLI produced no control_response for our request.
    case noControlResponse
    /// The CLI answered the request with an error.
    case controlError(String)
    /// Plan limits do not apply to the current login (API key, Bedrock/Vertex, or not signed in).
    case limitsUnavailable

    var errorDescription: String? {
        switch self {
        case .noControlResponse:
            return "Claude Code returned no usage response. The installed version may not support get_usage."
        case .controlError(let message):
            return "Claude Code reported an error: \(message)"
        case .limitsUnavailable:
            return "Plan limits are not available. Sign in to Claude Code with a claude.ai plan (run `claude`, then /login)."
        }
    }
}

/// Builds the `get_usage` control request for the Claude Code CLI and parses its reply.
///
/// The reply format is not a documented contract, so every field is read defensively:
/// unknown or missing fields are skipped rather than treated as errors.
enum UsageParser {

    static func requestLine(requestID: String) -> Data {
        let request: [String: Any] = [
            "type": "control_request",
            "request_id": requestID,
            "request": ["subtype": "get_usage"],
        ]
        var data = (try? JSONSerialization.data(withJSONObject: request)) ?? Data()
        data.append(0x0A)
        return data
    }

    /// Finds the control_response for `requestID` in the CLI's newline-delimited JSON output.
    static func payload(fromStreamOutput output: Data, requestID: String) throws -> [String: Any] {
        for line in output.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["type"] as? String == "control_response",
                  let response = object["response"] as? [String: Any] else { continue }
            if let id = response["request_id"] as? String, id != requestID { continue }
            if response["subtype"] as? String == "success" {
                return response["response"] as? [String: Any] ?? [:]
            }
            throw UsageParseError.controlError(response["error"] as? String ?? "unknown error")
        }
        throw UsageParseError.noControlResponse
    }

    static func snapshot(fromPayload payload: [String: Any], fetchedAt: Date) throws -> UsageSnapshot {
        guard payload["rate_limits_available"] as? Bool != false,
              let rateLimits = payload["rate_limits"] as? [String: Any] else {
            throw UsageParseError.limitsUnavailable
        }

        var limits = normalizedLimits(rateLimits["limits"] as? [[String: Any]] ?? [])
        if limits.isEmpty {
            limits = windowLimits(rateLimits)
        }
        limits = limits.enumerated()
            .sorted { ($0.element.group.sortOrder, $0.offset) < ($1.element.group.sortOrder, $1.offset) }
            .map(\.element)

        return UsageSnapshot(fetchedAt: fetchedAt, plan: payload["subscription_type"] as? String, limits: limits)
    }

    // MARK: - Reply shapes

    /// Newer shape: `rate_limits.limits` is a list of already-normalized windows.
    private static func normalizedLimits(_ items: [[String: Any]]) -> [UsageLimit] {
        var seen: [String: Int] = [:]
        return items.compactMap { item in
            guard let kind = item["kind"] as? String,
                  let percent = number(item["percent"]) ?? number(item["percent_precise"]) else { return nil }
            let scope = item["scope"] as? [String: Any]
            let model = (scope?["model"] as? [String: Any])?["display_name"] as? String

            let title: String
            switch kind {
            case "session": title = "Session (5h)"
            case "weekly_all": title = "Weekly · All models"
            case "weekly_scoped": title = "Weekly · \(model ?? "Scoped")"
            default: title = [prettify(kind), model].compactMap { $0 }.joined(separator: " · ")
            }

            var id = [kind, model].compactMap { $0 }.joined(separator: ":")
            seen[id, default: 0] += 1
            if let count = seen[id], count > 1 { id += "#\(count)" }

            return UsageLimit(
                id: id,
                title: title,
                group: UsageLimit.Group(rawValue: item["group"] as? String ?? "") ?? .other,
                percent: percent,
                resetsAt: (item["resets_at"] as? String).flatMap(parseDate),
                severity: max(severity(named: item["severity"] as? String), .forPercent(percent))
            )
        }
    }

    /// Older shape: one object per window, keyed by window name.
    private static func windowLimits(_ rateLimits: [String: Any]) -> [UsageLimit] {
        let windows: [(key: String, title: String, group: UsageLimit.Group)] = [
            ("five_hour", "Session (5h)", .session),
            ("seven_day", "Weekly · All models", .weekly),
            ("seven_day_opus", "Weekly · Opus", .weekly),
            ("seven_day_sonnet", "Weekly · Sonnet", .weekly),
        ]
        return windows.compactMap { window in
            guard let object = rateLimits[window.key] as? [String: Any],
                  let percent = number(object["utilization"]) ?? number(object["utilization_precise"]) else { return nil }
            return UsageLimit(
                id: window.key,
                title: window.title,
                group: window.group,
                percent: percent,
                resetsAt: (object["resets_at"] as? String).flatMap(parseDate),
                severity: .forPercent(percent)
            )
        }
    }

    // MARK: - Field helpers

    /// Parses ISO 8601 timestamps with or without fractional seconds (the API sends microseconds).
    static func parseDate(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: string) { return date }

        // Fall back to dropping the fractional part entirely.
        let stripped = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return plain.date(from: stripped)
    }

    private static func number(_ value: Any?) -> Double? {
        // JSON booleans also bridge to NSNumber; they are never a valid percentage.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func severity(named name: String?) -> UsageSeverity {
        switch name?.lowercased() {
        case "warning", "warn", "elevated": return .warning
        case "critical", "danger", "error", "exceeded", "blocked": return .critical
        default: return .normal
        }
    }

    private static func prettify(_ kind: String) -> String {
        let words = kind.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
