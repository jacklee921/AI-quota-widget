import Foundation
@testable import AntigravityQuotaCore

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw NSError(domain: "QuotaParserMacTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

@MainActor
private func runTest(_ name: String, _ block: () throws -> Void) {
    do {
        try block()
        passed += 1
        print("[PASS] \(name)")
    } catch {
        failed += 1
        print("[FAIL] \(name): \(error.localizedDescription)")
    }
}

runTest("Parse valid agy usage JSON and order buckets") {
    let sample = """
    {"conversation_id":"","status":"SUCCESS","command":{"name":"usage","data":{"description":"Quota desc","groups":[{"name":"Gemini Models","description":"Gemini group","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"4d","window":"weekly","remaining_fraction":0.581384,"reset_time":"2026-12-17T21:08:23Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"15m","window":"5h","remaining_fraction":0.80282,"reset_time":"2026-12-13T16:47:47Z"}]},{"name":"Claude and GPT models","description":"3p group","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-18T07:56:40Z"},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1}]}]}}}
    """

    let now = ISO8601DateFormatter().date(from: "2026-12-13T16:32:00Z")!
    let result = QuotaParser.parse(sample, fetchedAtUtc: now)

    try check(result.success, "Expected parse success")
    guard let snapshot = result.snapshot else {
        try check(false, "Expected snapshot")
        return
    }
    try check(snapshot.groups.count == 2, "Expected 2 groups, got \(snapshot.groups.count)")

    let gemini = snapshot.getGeminiGroup()
    try check(gemini?.name == "Gemini Models", "Expected Gemini group")
    try check(gemini?.buckets[0].window == "5h", "Expected 5h bucket ordered first")
    try check(gemini?.buckets[1].window == "weekly", "Expected weekly bucket ordered second")
    try check(snapshot.geminiFiveHour?.remainingPercent == 80, "Expected Gemini 5h 80%")
    try check(snapshot.geminiWeekly?.remainingPercent == 58, "Expected Gemini weekly 58%")
    try check(snapshot.overallGeminiHealth == .good, "Expected Good overall health")

    let claude = snapshot.groups[1]
    try check(claude.buckets[0].window == "5h" && claude.buckets[0].remainingPercent == 100, "Expected Claude 5h 100%")
    try check(claude.buckets[0].resetTimeUtc == nil, "Expected nil reset_time when full")
}

runTest("Parse payload wrapped with extra log lines") {
    let noisy = """
    Warning: telemetry disabled
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.35,"reset_time":"2026-12-13T18:00:00.123Z"}]}]}}}
    Done.
    """
    let result = QuotaParser.parse(noisy)
    try check(result.success, "Expected noisy payload to parse")
    try check(result.snapshot?.geminiFiveHour?.remainingPercent == 35, "Expected 35%")
    try check(result.snapshot?.overallGeminiHealth == .warning, "Expected Warning health")
    try check(result.snapshot?.geminiFiveHour?.resetTimeUtc != nil, "Expected fractional ISO8601 reset_time to parse")
}

runTest("Handle error status cleanly") {
    let err = "{\"status\":\"ERROR\",\"error\":\"Not authenticated\"}"
    let result = QuotaParser.parse(err)
    try check(!result.success, "Expected failure for ERROR status")
    try check(result.errorMessage?.contains("Not authenticated") == true, "Expected error detail")
}

runTest("Handle malformed JSON gracefully") {
    let result = QuotaParser.parse("{not-valid-json")
    try check(!result.success, "Expected failure for invalid JSON")
}

runTest("Format countdown across days, hours, minutes, full, and expired") {
    let now = ISO8601DateFormatter().date(from: "2026-12-13T16:30:00Z")!

    try check(
        QuotaParser.formatCountdown(resetTimeUtc: nil, nowUtc: now, remainingFraction: 1.0) == "已满",
        "Expected 已满 when full and no reset time"
    )
    try check(
        QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval(-60), nowUtc: now, remainingFraction: 0.5) == "即将重置",
        "Expected 即将重置 when reset time already passed"
    )
    try check(
        QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval(15 * 60), nowUtc: now, remainingFraction: 0.8) == "15分钟后重置",
        "Expected 15分钟后重置"
    )
    try check(
        QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval((2 * 60 + 10) * 60), nowUtc: now, remainingFraction: 0.5) == "2小时10分后重置",
        "Expected 2小时10分后重置"
    )
    try check(
        QuotaParser.formatCountdown(resetTimeUtc: now.addingTimeInterval((4 * 24 + 4) * 3600), nowUtc: now, remainingFraction: 0.58) == "4天4小时后重置",
        "Expected 4天4小时后重置"
    )
}

runTest("Format local reset times for today, tomorrow, future, and full") {
    let utc = TimeZone(secondsFromGMT: 0)!
    let now = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
    let todayReset = ISO8601DateFormatter().date(from: "2026-12-13T18:45:00Z")!
    let tomorrowReset = ISO8601DateFormatter().date(from: "2026-12-14T08:05:00Z")!
    let laterReset = ISO8601DateFormatter().date(from: "2026-12-17T21:08:00Z")!

    try check(QuotaParser.formatLocalResetTime(nil, nowUtc: now, timeZone: utc) == "当前已满，无需等待重置", "Expected full reset text")
    try check(QuotaParser.formatLocalResetTime(todayReset, nowUtc: now, timeZone: utc) == "今天 18:45", "Expected today text")
    try check(QuotaParser.formatLocalResetTime(tomorrowReset, nowUtc: now, timeZone: utc) == "明天 08:05", "Expected tomorrow text")
    try check(QuotaParser.formatLocalResetTime(laterReset, nowUtc: now, timeZone: utc) == "12-17 21:08", "Expected MM-dd HH:mm text")
}

runTest("Evaluate health levels at boundary thresholds") {
    try check(QuotaParser.getHealthLevel(0.80) == .good, "0.80 -> Good")
    try check(QuotaParser.getHealthLevel(0.50) == .good, "0.50 -> Good")
    try check(QuotaParser.getHealthLevel(0.49) == .warning, "0.49 -> Warning")
    try check(QuotaParser.getHealthLevel(0.20) == .warning, "0.20 -> Warning")
    try check(QuotaParser.getHealthLevel(0.19) == .critical, "0.19 -> Critical")
    try check(QuotaParser.getHealthLevel(0.00) == .critical, "0.00 -> Critical")
}

runTest("Group display name formatting") {
    try check(QuotaParser.formatGroupDisplayName("Claude and GPT models") == "Claude & GPT Models", "Expected Claude group rename")
    try check(QuotaParser.formatGroupDisplayName("Gemini Models") == "Gemini Models", "Expected Gemini group unchanged")
}

runTest("Read a short Codex reply and time out on a partial line without EOF") {
    let pipe = Pipe()
    let writer = pipe.fileHandleForWriting
    let start = DispatchTime.now()
    // Bound the test even if a blocking read waits for the server to exit.
    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(2)) {
        try? writer.close()
    }
    try writer.write(contentsOf: Data("{\"id\":1,\"result\":{}}\n{\"id\":2".utf8))
    var reader = CodexReplyReader(output: pipe.fileHandleForReading, deadline: .now() + .milliseconds(250))
    _ = try reader.result(id: 1)
    do {
        _ = try reader.result(id: 2)
        try check(false, "Expected timeout for an unfinished reply")
    } catch CodexReplyReader.Failure.timeout {
        try check(DispatchTime.now() < start + .seconds(2), "Reader waited for EOF instead of enforcing its deadline")
    }
}

runTest("Prefer the Codex meter and identify windows by their duration") {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let limits: [String: Any] = [
        "limitId": "codex",
        "planType": "plus",
        "primary": ["windowDurationMins": 10080, "usedPercent": 60],
        "secondary": ["windowDurationMins": 300, "usedPercent": 18, "resetsAt": 1_790_003_600]
    ]
    let result = CodexQuotaParser.parse(result: [
        "rateLimits": ["primary": ["windowDurationMins": 300, "usedPercent": 99]],
        "rateLimitsByLimitId": ["codex": limits]
    ], fetchedAtUtc: now)
    let group = result.snapshot?.groups.first
    try check(result.snapshot?.fetchedAtUtc == now, "Expected original refresh timestamp")
    try check(group?.name == "ChatGPT Plus · Codex", "Expected Plus plan")
    try check(group?.buckets.map(\.window) == ["5h", "weekly"], "Expected sorted windows")
    try check(group?.findBucket(window: "5h")?.remainingPercent == 82, "Expected 82% remaining")
    try check(group?.findBucket(window: "weekly")?.remainingPercent == 40, "Expected 40% remaining")
    try check(group?.findBucket(window: "5h")?.resetTimeUtc == now.addingTimeInterval(3_600), "Expected Unix seconds")
    try check(group?.findBucket(window: "weekly")?.resetTimeUtc == nil, "Expected missing reset time")
}

runTest("Accept legacy Codex data without inventing a missing window") {
    let partial = CodexQuotaParser.parse(result: ["rateLimits": [
        "primary": ["windowDurationMins": 10080, "usedPercent": 102],
        "secondary": ["windowDurationMins": 300, "usedPercent": true] as [String: Any]
    ]])
    let group = partial.snapshot?.groups.first
    try check(group?.findBucket(window: "weekly")?.remainingPercent == 0, "Clamp excessive usage")
    try check(group?.findBucket(window: "5h") == nil, "Malformed values must not imply full quota")
    try check(group?.name == "ChatGPT · Codex", "Missing plan must not imply Plus")
    let other: [String: Any] = ["limitId": "other", "primary": ["windowDurationMins": 300, "usedPercent": 0]]
    try check(!CodexQuotaParser.parse(result: ["rateLimits": other]).success, "Ignore other meters")
    let unsupported = ["primary": ["windowDurationMins": 15, "usedPercent": 5]]
    try check(!CodexQuotaParser.parse(result: ["rateLimits": unsupported]).success, "Ignore unrecognized durations")
}

@MainActor
private func testCodexRetries() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let executable = directory.appendingPathComponent("codex")
    let counter = directory.appendingPathComponent("attempts")
    let script = #"""
    #!/bin/sh
    set -eu
    counter="${0%/*}/attempts"
    attempt=0
    if [ -f "$counter" ]; then read -r attempt < "$counter"; fi
    attempt=$((attempt + 1))
    printf '%s\n' "$attempt" > "$counter"
    read -r request
    printf '%s\n' '{"id":1,"result":{}}'
    read -r notification
    read -r request
    case "$attempt" in
        1) used=20 ;;
        4) used=30 ;;
        8) used=40 ;;
        *) printf '%s\n' '{"id":2,"error":{"code":-32603,"message":"temporary failure"}}'; exit 0 ;;
    esac
    printf '{"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":300,"usedPercent":%s}}}}\n' "$used"
    """#
    try script.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let previousOverride = ProcessInfo.processInfo.environment["CODEX_CLI_PATH"]
    setenv("CODEX_CLI_PATH", executable.path, 1)
    defer {
        if let previousOverride { setenv("CODEX_CLI_PATH", previousOverride, 1) }
        else { unsetenv("CODEX_CLI_PATH") }
    }

    func attemptCount() -> Int {
        let content = try? String(contentsOf: counter, encoding: .utf8)
        return Int(content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
    }

    func waitForAttempt(_ expected: Int) async throws {
        let deadline = DispatchTime.now() + .seconds(8)
        while attemptCount() < expected && DispatchTime.now() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try check(attemptCount() == expected, "Expected attempt \(expected)")
    }

    let client = CodexUsageClient()
    let feed = QuotaFeed(.codex)
    feed.beginRefresh()
    feed.finishRefresh(await client.fetch())
    try check(attemptCount() == 1 && feed.fiveHour?.remainingPercent == 80 && feed.error == nil,
              "Successful first attempt should return immediately")

    let recoveryStart = DispatchTime.now()
    feed.beginRefresh()
    let recovery = Task {
        feed.finishRefresh(await client.fetch())
    }
    try await waitForAttempt(2)
    try check(feed.isRefreshing && feed.error == nil && feed.fiveHour?.remainingPercent == 80,
              "First failure should preserve the previous successful display")
    let overlapping = await client.fetch()
    try check(overlapping == nil, "Overlapping refresh should not launch another query")
    try await waitForAttempt(3)
    try check(feed.isRefreshing && feed.error == nil && feed.fiveHour?.remainingPercent == 80,
              "Second failure should preserve the previous successful display")
    await recovery.value
    try check(DispatchTime.now() >= recoveryStart + .seconds(10), "Expected two five-second retry delays")
    try check(attemptCount() == 4 && !feed.isRefreshing && feed.error == nil && feed.fiveHour?.remainingPercent == 70,
              "Third attempt should recover and update the displayed quota")

    feed.beginRefresh()
    feed.finishRefresh(await client.fetch())
    try check(attemptCount() == 7 && !feed.isRefreshing && feed.error != nil && feed.fiveHour?.remainingPercent == 70,
              "Only three failed attempts should mark the previous snapshot stale")

    feed.beginRefresh()
    feed.finishRefresh(await client.fetch())
    try check(attemptCount() == 8 && feed.error == nil && feed.fiveHour?.remainingPercent == 60,
              "Next successful refresh should clear the error immediately")
}

do {
    try await testCodexRetries()
    passed += 1
    print("[PASS] Retry Codex failures, retain the previous quota and stop after three attempts")
} catch {
    failed += 1
    print("[FAIL] Retry Codex failures: \(error.localizedDescription)")
}

print("")
print("Tests completed: \(passed) passed, \(failed) failed.")
exit(failed == 0 ? 0 : 1)
