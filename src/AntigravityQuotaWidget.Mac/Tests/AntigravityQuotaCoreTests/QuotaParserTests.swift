import XCTest
@testable import AntigravityQuotaCore

final class QuotaParserTests: XCTestCase {
    func testCodexRepliesSkipNotificationsAndRetainBufferedLines() throws {
        let pipe = Pipe()
        let stream = """
        {"method":"account/updated","params":{}}
        {"id":1,"result":{"userAgent":"test"}}
        {"id":2,"method":"unrelated","params":{}}
        {"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"windowDurationMins":300,"usedPercent":80,"resetsAt":1800000000}}}}
        """
        try pipe.fileHandleForWriting.write(contentsOf: Data((stream + "\n").utf8))
        try pipe.fileHandleForWriting.close()
        var reader = CodexReplyReader(output: pipe.fileHandleForReading)
        let initialized = try reader.result(id: 1)
        XCTAssertEqual(initialized["userAgent"] as? String, "test")
        let parsed = CodexQuotaParser.parse(result: try reader.result(id: 2))
        let group = try XCTUnwrap(parsed.snapshot?.groups.first)
        XCTAssertEqual(group.name, "ChatGPT Plus · Codex")
        XCTAssertEqual(group.findBucket(window: "5h")?.remainingPercent, 20)
        XCTAssertEqual(group.findBucket(window: "5h")?.healthLevel, .warning)
        XCTAssertEqual(group.findBucket(window: "5h")?.resetTimeUtc, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertNil(group.findBucket(window: "weekly"))
    }

    func testCodexDeadlineAndErrorResponses() throws {
        let pipe = Pipe()
        var expired = CodexReplyReader(output: pipe.fileHandleForReading, deadline: .now())
        XCTAssertThrowsError(try expired.result(id: 1)) { error in
            guard case CodexReplyReader.Failure.timeout = error else { return XCTFail("Expected timeout") }
        }
        let failure = #"{"id":2,"error":{"message":"sensitive text"}}"#
        try pipe.fileHandleForWriting.write(contentsOf: Data((failure + "\n").utf8))
        try pipe.fileHandleForWriting.close()
        var reader = CodexReplyReader(output: pipe.fileHandleForReading)
        XCTAssertThrowsError(try reader.result(id: 2)) { error in
            XCTAssertFalse(String(describing: error).contains("sensitive text"))
        }
    }

    func testCodexUnknownDurationsAndOtherMetersAreNotUsed() {
        let short = ["windowDurationMins": 15, "usedPercent": 10]
        let valid = ["windowDurationMins": 300, "usedPercent": 90]
        let other: [String: Any] = ["limitId": "codex_other", "primary": valid]
        XCTAssertFalse(CodexQuotaParser.parse(result: ["rateLimits": ["primary": short]]).success)
        XCTAssertFalse(CodexQuotaParser.parse(result: ["rateLimits": other]).success)
        XCTAssertFalse(CodexQuotaParser.parse(result: ["rateLimitsByLimitId": ["codex_other": other]]).success)
    }

    func testParseValidPayload() {
        let sample = """
        {"conversation_id":"","status":"SUCCESS","command":{"name":"usage","data":{"description":"Quota desc","groups":[{"name":"Gemini Models","description":"Gemini group","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"4d","window":"weekly","remaining_fraction":0.581384,"reset_time":"2026-12-17T21:08:23Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"15m","window":"5h","remaining_fraction":0.80282,"reset_time":"2026-12-13T16:47:47Z"}]},{"name":"Claude and GPT models","description":"3p group","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-18T07:56:40Z"},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1}]}]}}}
        """

        let now = Date(timeIntervalSince1970: 1797179520) // 2026-12-13T16:32:00Z
        let result = QuotaParser.parse(sample, fetchedAtUtc: now)

        XCTAssertTrue(result.success)
        let snapshot = try? XCTUnwrap(result.snapshot)
        XCTAssertEqual(snapshot?.groups.count, 2)

        let gemini = snapshot?.getGeminiGroup()
        XCTAssertEqual(gemini?.name, "Gemini Models")
        XCTAssertEqual(gemini?.buckets[0].window, "5h")
        XCTAssertEqual(gemini?.buckets[1].window, "weekly")
        XCTAssertEqual(snapshot?.geminiFiveHour?.remainingPercent, 80)
        XCTAssertEqual(snapshot?.geminiWeekly?.remainingPercent, 58)
        XCTAssertEqual(snapshot?.overallGeminiHealth, .good)

        let claude = snapshot?.groups[1]
        XCTAssertEqual(claude?.buckets[0].window, "5h")
        XCTAssertEqual(claude?.buckets[0].remainingPercent, 100)
        XCTAssertNil(claude?.buckets[0].resetTimeUtc)
    }

    func testParseWithSurroundingNoise() {
        let noisy = """
        Warning: telemetry disabled
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.35,"reset_time":"2026-12-13T18:00:00.123Z"}]}]}}}
        Done.
        """
        let result = QuotaParser.parse(noisy)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.snapshot?.geminiFiveHour?.remainingPercent, 35)
        XCTAssertEqual(result.snapshot?.overallGeminiHealth, .warning)
        XCTAssertNotNil(result.snapshot?.geminiFiveHour?.resetTimeUtc)
    }

    func testParseErrorStatus() {
        let err = "{\"status\":\"ERROR\",\"error\":\"Not authenticated\"}"
        let result = QuotaParser.parse(err)
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.errorMessage?.contains("Not authenticated") ?? false)
    }

    func testParseInvalidJson() {
        let result = QuotaParser.parse("{not-valid-json")
        XCTAssertFalse(result.success)
    }

    func testFormatCountdown() {
        let now = ISO8601DateFormatter().date(from: "2026-12-13T16:30:00Z")!

        XCTAssertEqual(
            QuotaParser.formatCountdown(resetTimeUtc: nil, nowUtc: now, remainingFraction: 1.0),
            "已满"
        )
        XCTAssertEqual(
            QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval(-60), nowUtc: now, remainingFraction: 0.5),
            "即将重置"
        )
        XCTAssertEqual(
            QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval(15 * 60), nowUtc: now, remainingFraction: 0.8),
            "15分钟后重置"
        )
        XCTAssertEqual(
            QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval((2 * 60 + 10) * 60), nowUtc: now, remainingFraction: 0.5),
            "2小时10分后重置"
        )
        XCTAssertEqual(
            QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval((4 * 24 + 4) * 3600), nowUtc: now, remainingFraction: 0.58),
            "4天4小时后重置"
        )
    }

    func testFormatLocalResetTime() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
        let todayReset = ISO8601DateFormatter().date(from: "2026-12-13T18:45:00Z")!
        let tomorrowReset = ISO8601DateFormatter().date(from: "2026-12-14T08:05:00Z")!
        let laterReset = ISO8601DateFormatter().date(from: "2026-12-17T21:08:00Z")!

        XCTAssertEqual(QuotaParser.formatLocalResetTime(nil, nowUtc: now, timeZone: utc), "当前已满，无需等待重置")
        XCTAssertEqual(QuotaParser.formatLocalResetTime(todayReset, nowUtc: now, timeZone: utc), "今天 18:45")
        XCTAssertEqual(QuotaParser.formatLocalResetTime(tomorrowReset, nowUtc: now, timeZone: utc), "明天 08:05")
        XCTAssertEqual(QuotaParser.formatLocalResetTime(laterReset, nowUtc: now, timeZone: utc), "12-17 21:08")
    }

    func testHealthThresholds() {
        XCTAssertEqual(QuotaParser.getHealthLevel(0.80), .good)
        XCTAssertEqual(QuotaParser.getHealthLevel(0.50), .good)
        XCTAssertEqual(QuotaParser.getHealthLevel(0.49), .warning)
        XCTAssertEqual(QuotaParser.getHealthLevel(0.20), .warning)
        XCTAssertEqual(QuotaParser.getHealthLevel(0.19), .critical)
        XCTAssertEqual(QuotaParser.getHealthLevel(0.00), .critical)
    }
}
