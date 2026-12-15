import CoreFoundation
import Foundation

public enum CodexQuotaParser {
    /// Parse only the result of account/rateLimits/read. Other metered buckets may
    /// have identically sized windows but do not describe the user's Codex quota.
    public static func parse(result: [String: Any], fetchedAtUtc: Date = Date()) -> QuotaParseResult {
        let byID = result["rateLimitsByLimitId"] as? [String: Any]
        let legacy = result["rateLimits"] as? [String: Any]
        guard let limits = (byID?["codex"] as? [String: Any]) ?? legacy,
              (limits["limitId"] as? String ?? "codex") == "codex" else {
            return .fail("未获取到 Codex 额度，请检查 ChatGPT 登录状态")
        }

        var buckets: [String: QuotaBucket] = [:]
        for field in ["primary", "secondary"] {
            guard let window = limits[field] as? [String: Any],
                  let minutes = number(window["windowDurationMins"]),
                  let used = number(window["usedPercent"]) else { continue }

            let key: String
            switch minutes {
            case 300: key = "5h"
            case 10_080: key = "weekly"
            default: continue
            }
            guard buckets[key] == nil else { continue }

            var reset: Date?
            if let seconds = number(window["resetsAt"]), seconds > 0, seconds < 253_402_300_800 {
                reset = Date(timeIntervalSince1970: seconds)
            }
            buckets[key] = QuotaBucket(
                id: "codex-\(key)",
                window: key,
                remainingFraction: (100 - used) / 100,
                resetTimeUtc: reset
            )
        }

        guard !buckets.isEmpty else {
            return .fail("Codex 暂未提供 5h 或 Week 额度")
        }
        let name: String
        switch (limits["planType"] as? String)?.lowercased() {
        case "plus": name = "ChatGPT Plus"
        case "pro": name = "ChatGPT Pro"
        case "free": name = "ChatGPT Free"
        default: name = "ChatGPT"
        }
        let group = QuotaGroup(
            name: "\(name) · Codex",
            buckets: ["5h", "weekly"].compactMap { buckets[$0] }
        )
        return .ok(QuotaSnapshot(fetchedAtUtc: fetchedAtUtc, groups: [group]))
    }

    // JSONSerialization bridges booleans to NSNumber as well as regular numbers.
    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
}
