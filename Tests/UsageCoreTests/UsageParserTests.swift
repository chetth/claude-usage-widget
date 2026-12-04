import XCTest
@testable import UsageCore

final class UsageParserTests: XCTestCase {
    private let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func json(_ string: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any])
    }

    // MARK: - Stream output

    func testPayloadIsExtractedFromStreamOutput() throws {
        let output = """
        {"type":"system","subtype":"init","session_id":"abc"}
        not json at all
        {"type":"control_response","response":{"subtype":"success","request_id":"other","response":{"subscription_type":"pro"}}}
        {"type":"control_response","response":{"subtype":"success","request_id":"r1","response":{"subscription_type":"team"}}}
        """
        let payload = try UsageParser.payload(fromStreamOutput: Data(output.utf8), requestID: "r1")
        XCTAssertEqual(payload["subscription_type"] as? String, "team")
    }

    func testControlErrorIsSurfaced() {
        let output = #"{"type":"control_response","response":{"subtype":"error","request_id":"r1","error":"Unsupported control request subtype: get_usage"}}"#
        XCTAssertThrowsError(try UsageParser.payload(fromStreamOutput: Data(output.utf8), requestID: "r1")) { error in
            XCTAssertEqual(error as? UsageParseError, .controlError("Unsupported control request subtype: get_usage"))
        }
    }

    func testMissingResponseThrows() {
        let output = #"{"type":"system","subtype":"init"}"#
        XCTAssertThrowsError(try UsageParser.payload(fromStreamOutput: Data(output.utf8), requestID: "r1")) { error in
            XCTAssertEqual(error as? UsageParseError, .noControlResponse)
        }
    }

    func testRequestLineIsOneJSONLine() throws {
        let line = UsageParser.requestLine(requestID: "r1")
        XCTAssertEqual(line.last, 0x0A)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "control_request")
        XCTAssertEqual(object["request_id"] as? String, "r1")
        XCTAssertEqual((object["request"] as? [String: Any])?["subtype"] as? String, "get_usage")
    }

    // MARK: - Snapshot

    /// Shape observed from Claude Code 2.1.170 on a Team plan (values altered).
    func testNormalizedLimitsShape() throws {
        let payload = try json("""
        {
          "subscription_type": "team",
          "rate_limits_available": true,
          "rate_limits": {
            "five_hour": {"utilization": 7, "utilization_precise": 6.1, "resets_at": "2026-12-04T23:30:00.300537+00:00"},
            "seven_day": {"utilization": 34, "resets_at": "2026-12-05T00:00:00.300554+00:00"},
            "seven_day_opus": null,
            "limits": [
              {"kind": "weekly_scoped", "group": "weekly", "percent": 92, "severity": "normal",
               "resets_at": "2026-12-05T00:00:00.300692+00:00",
               "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}, "percent_precise": 91.7},
              {"kind": "session", "group": "session", "percent": 7, "severity": "normal",
               "resets_at": "2026-12-04T23:30:00.300537+00:00", "scope": null, "percent_precise": 6.1},
              {"kind": "weekly_all", "group": "weekly", "percent": 34, "severity": "warning",
               "resets_at": "2026-12-05T00:00:00.300554+00:00", "scope": null},
              {"kind": "mystery_window", "group": "something_new", "percent": 1, "resets_at": null}
            ]
          }
        }
        """)
        let snapshot = try UsageParser.snapshot(fromPayload: payload, fetchedAt: fetchedAt)

        XCTAssertEqual(snapshot.plan, "team")
        XCTAssertEqual(snapshot.planDisplayName, "Team")
        XCTAssertEqual(snapshot.fetchedAt, fetchedAt)
        // Session first, then weekly in server order, then unknown groups.
        XCTAssertEqual(snapshot.limits.map(\.id), ["session", "weekly_scoped:Fable", "weekly_all", "mystery_window"])
        XCTAssertEqual(snapshot.limits.map(\.title),
                       ["Session (5h)", "Weekly · Fable", "Weekly · All models", "Mystery window"])
        XCTAssertEqual(snapshot.limits.map(\.percent), [7, 92, 34, 1])
        XCTAssertEqual(snapshot.limits.map(\.group), [.session, .weekly, .weekly, .other])
        // Severity is the worse of the server's label and the percentage thresholds.
        XCTAssertEqual(snapshot.limits.map(\.severity), [.normal, .critical, .warning, .normal])
        XCTAssertEqual(snapshot.session?.resetsAt, UsageParser.parseDate("2026-12-04T23:30:00Z")?.addingTimeInterval(0.3))
        XCTAssertNil(snapshot.limits.last?.resetsAt)
    }

    func testFallsBackToWindowObjectsWhenLimitsListIsAbsent() throws {
        let payload = try json("""
        {
          "subscription_type": "max",
          "rate_limits_available": true,
          "rate_limits": {
            "five_hour": {"utilization": 80.4, "resets_at": "2026-01-01T05:00:00Z"},
            "seven_day": {"utilization": 12, "resets_at": "2026-01-07T00:00:00Z"},
            "seven_day_opus": {"utilization": 95, "resets_at": null},
            "seven_day_sonnet": null,
            "extra_usage": {"is_enabled": false}
          }
        }
        """)
        let snapshot = try UsageParser.snapshot(fromPayload: payload, fetchedAt: fetchedAt)

        XCTAssertEqual(snapshot.limits.map(\.id), ["five_hour", "seven_day", "seven_day_opus"])
        XCTAssertEqual(snapshot.limits.map(\.severity), [.warning, .normal, .critical])
        XCTAssertEqual(snapshot.limits[0].percent, 80.4)
        XCTAssertNil(snapshot.limits[2].resetsAt)
    }

    func testDuplicateKindsGetDistinctIDs() throws {
        let payload = try json("""
        {"rate_limits": {"limits": [
          {"kind": "weekly_scoped", "group": "weekly", "percent": 1},
          {"kind": "weekly_scoped", "group": "weekly", "percent": 2}
        ]}}
        """)
        let snapshot = try UsageParser.snapshot(fromPayload: payload, fetchedAt: fetchedAt)
        XCTAssertEqual(snapshot.limits.map(\.id), ["weekly_scoped", "weekly_scoped#2"])
        XCTAssertEqual(snapshot.limits.map(\.title), ["Weekly · Scoped", "Weekly · Scoped"])
    }

    func testEntriesWithoutAUsablePercentAreSkipped() throws {
        let payload = try json("""
        {"rate_limits": {"limits": [
          {"kind": "session", "group": "session", "percent": true},
          {"kind": "weekly_all", "group": "weekly", "percent": "34"},
          {"group": "weekly", "percent": 5}
        ], "five_hour": {"utilization": 9}}}
        """)
        let snapshot = try UsageParser.snapshot(fromPayload: payload, fetchedAt: fetchedAt)
        // Nothing usable in `limits`, so the window objects are used instead.
        XCTAssertEqual(snapshot.limits.map(\.id), ["five_hour"])
    }

    func testNoWindowsYieldsEmptySnapshotNotError() throws {
        let payload = try json(#"{"subscription_type":"team","rate_limits_available":true,"rate_limits":{"five_hour":null}}"#)
        XCTAssertEqual(try UsageParser.snapshot(fromPayload: payload, fetchedAt: fetchedAt).limits, [])
    }

    func testLimitsUnavailable() throws {
        for body in [
            #"{"subscription_type":null,"rate_limits_available":false,"rate_limits":null}"#,
            #"{"rate_limits_available":true,"rate_limits":null}"#,
            #"{}"#,
        ] {
            XCTAssertThrowsError(try UsageParser.snapshot(fromPayload: try json(body), fetchedAt: fetchedAt), body) { error in
                XCTAssertEqual(error as? UsageParseError, .limitsUnavailable)
            }
        }
    }

    // MARK: - Dates

    func testParseDateVariants() throws {
        let expected = Date(timeIntervalSince1970: 1_796_427_000) // 2026-12-04T23:30:00Z
        XCTAssertEqual(UsageParser.parseDate("2026-12-04T23:30:00Z"), expected)
        XCTAssertEqual(UsageParser.parseDate("2026-12-04T23:30:00+00:00"), expected)
        XCTAssertEqual(UsageParser.parseDate("2026-12-05T06:30:00+07:00"), expected)
        let micro = try XCTUnwrap(UsageParser.parseDate("2026-12-04T23:30:00.300537+00:00"))
        XCTAssertEqual(micro.timeIntervalSince(expected), 0.3, accuracy: 0.01)
        XCTAssertNil(UsageParser.parseDate("tomorrow"))
    }
}

final class UsageModelTests: XCTestCase {
    func testSeverityThresholds() {
        XCTAssertEqual(UsageSeverity.forPercent(0), .normal)
        XCTAssertEqual(UsageSeverity.forPercent(74.9), .normal)
        XCTAssertEqual(UsageSeverity.forPercent(75), .warning)
        XCTAssertEqual(UsageSeverity.forPercent(89.9), .warning)
        XCTAssertEqual(UsageSeverity.forPercent(90), .critical)
        XCTAssertEqual(UsageSeverity.forPercent(140), .critical)
        XCTAssertTrue(UsageSeverity.normal < .warning && UsageSeverity.warning < .critical)
    }

    func testResetAndClamping() {
        let reset = Date(timeIntervalSince1970: 1_000)
        let limit = UsageLimit(id: "s", title: "S", group: .session, percent: 130, resetsAt: reset, severity: .critical)
        XCTAssertFalse(limit.hasReset(at: reset.addingTimeInterval(-1)))
        XCTAssertTrue(limit.hasReset(at: reset))
        XCTAssertEqual(limit.clampedFraction, 1)

        let open = UsageLimit(id: "o", title: "O", group: .other, percent: -5, resetsAt: nil, severity: .normal)
        XCTAssertFalse(open.hasReset(at: .distantFuture))
        XCTAssertEqual(open.clampedFraction, 0)
    }

    func testStaleness() {
        let fetched = Date(timeIntervalSince1970: 10_000)
        let snapshot = UsageSnapshot(fetchedAt: fetched, plan: nil, limits: [])
        XCTAssertFalse(snapshot.isStale(at: fetched.addingTimeInterval(29 * 60)))
        XCTAssertTrue(snapshot.isStale(at: fetched.addingTimeInterval(31 * 60)))
        XCTAssertNil(snapshot.planDisplayName)
    }

    func testSnapshotStoreRoundTripAndPermissions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("usage-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SnapshotStore(directory: directory)
        XCTAssertNil(store.load())

        let snapshot = UsageSnapshot(
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000),
            plan: "team",
            limits: [UsageLimit(id: "session", title: "Session (5h)", group: .session, percent: 7,
                                resetsAt: Date(timeIntervalSince1970: 1_800_003_600), severity: .normal)]
        )
        try store.save(snapshot)
        XCTAssertEqual(store.load(), snapshot)

        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        try Data("{ not json".utf8).write(to: store.fileURL)
        XCTAssertNil(store.load())
    }
}
