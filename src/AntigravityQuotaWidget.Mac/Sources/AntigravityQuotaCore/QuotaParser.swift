import Foundation

public enum QuotaParser {
    public static func parse(_ rawOutput: String, fetchedAtUtc: Date = Date()) -> QuotaParseResult {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .fail("未收到 agy usage 输出")
        }

        let jsonPayload = extractJsonPayload(rawOutput)
        if jsonPayload.isEmpty {
            return .fail("输出中未找到有效 JSON 数据")
        }

        guard let data = jsonPayload.data(using: .utf8) else {
            return .fail("JSON 编码转换失败")
        }

        do {
            let decoded = try JSONSerialization.jsonObject(with: data, options: [])
            guard let root = decoded as? [String: Any] else {
                return .fail("JSON 根节点格式不正确")
            }

            if let status = root["status"] as? String {
                if status.caseInsensitiveCompare("SUCCESS") != .orderedSame {
                    let errText = (root["error"] as? String)
                        ?? (root["response"] as? String)
                        ?? "命令返回状态：\(status)"
                    return .fail(errText)
                }
            }

            guard let cmd = root["command"] as? [String: Any],
                  let dataObj = cmd["data"] as? [String: Any] else {
                return .fail("缺少 command.data 额度字段")
            }

            guard let rawGroups = dataObj["groups"] as? [Any] else {
                return .fail("缺少额度分组数据")
            }

            var groups: [QuotaGroup] = []
            for item in rawGroups {
                guard let groupObj = item as? [String: Any] else {
                    continue
                }

                var buckets: [QuotaBucket] = []
                if let rawBuckets = groupObj["buckets"] as? [Any] {
                    for bucketItem in rawBuckets {
                        guard let bucketObj = bucketItem as? [String: Any] else {
                            continue
                        }

                        var fraction = 0.0
                        if let num = bucketObj["remaining_fraction"] as? NSNumber {
                            fraction = clamp(num.doubleValue, min: 0.0, max: 1.0)
                        }

                        var resetTimeUtc: Date?
                        if let resetRaw = bucketObj["reset_time"] as? String {
                            let cleanReset = resetRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleanReset.isEmpty {
                                resetTimeUtc = parseIso8601Date(cleanReset)
                            }
                        }

                        buckets.append(QuotaBucket(
                            id: (bucketObj["id"] as? String) ?? "",
                            name: (bucketObj["name"] as? String) ?? "",
                            description: (bucketObj["description"] as? String) ?? "",
                            window: (bucketObj["window"] as? String) ?? "",
                            remainingFraction: fraction,
                            resetTimeUtc: resetTimeUtc
                        ))
                    }
                }

                // Order 5h window ahead of weekly window for quick scanning.
                let orderedBuckets = buckets.enumerated().sorted { lhs, rhs in
                    let orderL = windowSortOrder(lhs.element.window)
                    let orderR = windowSortOrder(rhs.element.window)
                    if orderL != orderR {
                        return orderL < orderR
                    }
                    return lhs.offset < rhs.offset
                }.map(\.element)

                groups.append(QuotaGroup(
                    name: (groupObj["name"] as? String) ?? "Unknown",
                    description: (groupObj["description"] as? String) ?? "",
                    buckets: orderedBuckets
                ))
            }

            if groups.isEmpty {
                return .fail("当前账号暂无可用额度分组")
            }

            let snapshot = QuotaSnapshot(
                fetchedAtUtc: fetchedAtUtc,
                description: (dataObj["description"] as? String) ?? "",
                groups: groups
            )
            return .ok(snapshot)
        } catch {
            return .fail("JSON 解析失败：\(error.localizedDescription)")
        }
    }

    public static func getHealthLevel(_ remainingFraction: Double) -> QuotaHealthLevel {
        let clamped = clamp(remainingFraction, min: 0.0, max: 1.0)
        if clamped >= 0.50 { return .good }
        if clamped >= 0.20 { return .warning }
        return .critical
    }

    public static func formatCountdown(
        resetTimeUtc: Date?,
        nowUtc: Date,
        remainingFraction: Double
    ) -> String {
        guard let resetTimeUtc else {
            return remainingFraction >= 0.999 ? "已满" : "--"
        }

        let delta = resetTimeUtc.timeIntervalSince(nowUtc)
        if delta <= 0 {
            return "即将重置"
        }

        let totalSeconds = Int(delta)
        let days = totalSeconds / 86_400
        if days >= 1 {
            let hours = (totalSeconds % 86_400) / 3_600
            return hours > 0 ? "\(days)天\(hours)小时后重置" : "\(days)天后重置"
        }

        let hours = totalSeconds / 3_600
        if hours >= 1 {
            let minutes = (totalSeconds % 3_600) / 60
            return minutes > 0 ? "\(hours)小时\(minutes)分后重置" : "\(hours)小时后重置"
        }

        let mins = max(1, Int(ceil(delta / 60.0)))
        return "\(mins)分钟后重置"
    }

    public static func formatLocalResetTime(
        _ resetTimeUtc: Date?,
        nowUtc: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        guard let resetTimeUtc else {
            return "当前已满，无需等待重置"
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = timeZone
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "HH:mm"

        if calendar.isDate(resetTimeUtc, inSameDayAs: nowUtc) {
            return "今天 \(timeFormatter.string(from: resetTimeUtc))"
        }

        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: nowUtc),
           calendar.isDate(resetTimeUtc, inSameDayAs: tomorrow) {
            return "明天 \(timeFormatter.string(from: resetTimeUtc))"
        }

        let dateTimeFormatter = DateFormatter()
        dateTimeFormatter.calendar = calendar
        dateTimeFormatter.timeZone = timeZone
        dateTimeFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateTimeFormatter.dateFormat = "MM-dd HH:mm"
        return dateTimeFormatter.string(from: resetTimeUtc)
    }

    public static func formatGroupDisplayName(_ rawName: String) -> String {
        if rawName.range(of: "claude", options: .caseInsensitive) != nil {
            return "Claude & GPT Models"
        }
        return rawName
    }

    public static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.min(Swift.max(value, minVal), maxVal)
    }

    private static func windowSortOrder(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    private static func extractJsonPayload(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
            return trimmed
        }

        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              end > start else {
            return ""
        }

        return String(trimmed[start...end])
    }

    private static func parseIso8601Date(_ raw: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}
