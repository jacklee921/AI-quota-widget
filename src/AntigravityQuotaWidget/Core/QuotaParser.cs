using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;

namespace AntigravityQuotaWidget.Core
{
    public static class QuotaParser
    {
        public static QuotaParseResult Parse(string rawOutput, DateTimeOffset? fetchedAtUtc = null)
        {
            if (string.IsNullOrWhiteSpace(rawOutput))
            {
                return QuotaParseResult.Fail("未收到 agy usage 输出");
            }

            string jsonPayload = ExtractJsonPayload(rawOutput);
            if (string.IsNullOrWhiteSpace(jsonPayload))
            {
                return QuotaParseResult.Fail("输出中未找到有效 JSON 数据");
            }

            try
            {
                using var doc = JsonDocument.Parse(jsonPayload);
                var root = doc.RootElement;

                if (root.ValueKind != JsonValueKind.Object)
                {
                    return QuotaParseResult.Fail("JSON 根节点格式不正确");
                }

                if (root.TryGetProperty("status", out var statusEl) &&
                    statusEl.ValueKind == JsonValueKind.String)
                {
                    var status = statusEl.GetString();
                    if (!string.Equals(status, "SUCCESS", StringComparison.OrdinalIgnoreCase))
                    {
                        var errText = TryGetString(root, "error")
                            ?? TryGetString(root, "response")
                            ?? $"命令返回状态：{status}";
                        return QuotaParseResult.Fail(errText);
                    }
                }

                if (!root.TryGetProperty("command", out var cmdEl) ||
                    cmdEl.ValueKind != JsonValueKind.Object ||
                    !cmdEl.TryGetProperty("data", out var dataEl) ||
                    dataEl.ValueKind != JsonValueKind.Object)
                {
                    return QuotaParseResult.Fail("缺少 command.data 额度字段");
                }

                if (!dataEl.TryGetProperty("groups", out var groupsEl) ||
                    groupsEl.ValueKind != JsonValueKind.Array)
                {
                    return QuotaParseResult.Fail("缺少额度分组数据");
                }

                var groups = new List<QuotaGroup>();
                foreach (var groupEl in groupsEl.EnumerateArray())
                {
                    if (groupEl.ValueKind != JsonValueKind.Object)
                    {
                        continue;
                    }

                    var buckets = new List<QuotaBucket>();
                    if (groupEl.TryGetProperty("buckets", out var bucketsEl) &&
                        bucketsEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var bucketEl in bucketsEl.EnumerateArray())
                        {
                            if (bucketEl.ValueKind != JsonValueKind.Object)
                            {
                                continue;
                            }

                            double fraction = 0.0;
                            if (bucketEl.TryGetProperty("remaining_fraction", out var fracEl) &&
                                fracEl.ValueKind == JsonValueKind.Number &&
                                fracEl.TryGetDouble(out var parsedFraction))
                            {
                                fraction = Math.Clamp(parsedFraction, 0.0, 1.0);
                            }

                            DateTimeOffset? resetTimeUtc = null;
                            var resetRaw = TryGetString(bucketEl, "reset_time");
                            if (!string.IsNullOrWhiteSpace(resetRaw) &&
                                DateTimeOffset.TryParse(
                                    resetRaw,
                                    CultureInfo.InvariantCulture,
                                    DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal,
                                    out var parsedReset))
                            {
                                resetTimeUtc = parsedReset;
                            }

                            buckets.Add(new QuotaBucket
                            {
                                Id = TryGetString(bucketEl, "id") ?? string.Empty,
                                Name = TryGetString(bucketEl, "name") ?? string.Empty,
                                Description = TryGetString(bucketEl, "description") ?? string.Empty,
                                Window = TryGetString(bucketEl, "window") ?? string.Empty,
                                RemainingFraction = fraction,
                                ResetTimeUtc = resetTimeUtc
                            });
                        }
                    }

                    // Order 5h window ahead of weekly window for quick scanning.
                    var orderedBuckets = buckets
                        .OrderBy(b => GetWindowSortOrder(b.Window))
                        .ToList();

                    groups.Add(new QuotaGroup
                    {
                        Name = TryGetString(groupEl, "name") ?? "Unknown",
                        Description = TryGetString(groupEl, "description") ?? string.Empty,
                        Buckets = orderedBuckets
                    });
                }

                if (groups.Count == 0)
                {
                    return QuotaParseResult.Fail("当前账号暂无可用额度分组");
                }

                return QuotaParseResult.Ok(new QuotaSnapshot
                {
                    FetchedAtUtc = fetchedAtUtc ?? DateTimeOffset.UtcNow,
                    Description = TryGetString(dataEl, "description") ?? string.Empty,
                    Groups = groups
                });
            }
            catch (JsonException ex)
            {
                return QuotaParseResult.Fail($"JSON 解析失败：{ex.Message}");
            }
        }

        public static QuotaHealthLevel GetHealthLevel(double remainingFraction)
        {
            double clamped = Math.Clamp(remainingFraction, 0.0, 1.0);
            if (clamped >= 0.50) return QuotaHealthLevel.Good;
            if (clamped >= 0.20) return QuotaHealthLevel.Warning;
            return QuotaHealthLevel.Critical;
        }

        public static string FormatCountdown(
            DateTimeOffset? resetTimeUtc,
            DateTimeOffset nowUtc,
            double remainingFraction)
        {
            if (!resetTimeUtc.HasValue)
            {
                return remainingFraction >= 0.999 ? "已满" : "--";
            }

            var delta = resetTimeUtc.Value - nowUtc;
            if (delta <= TimeSpan.Zero)
            {
                return "即将重置";
            }

            if (delta.TotalDays >= 1.0)
            {
                int days = (int)delta.TotalDays;
                int hours = delta.Hours;
                return hours > 0 ? $"{days}天{hours}小时后重置" : $"{days}天后重置";
            }

            if (delta.TotalHours >= 1.0)
            {
                int hours = (int)delta.TotalHours;
                int minutes = delta.Minutes;
                return minutes > 0 ? $"{hours}小时{minutes}分后重置" : $"{hours}小时后重置";
            }

            int mins = Math.Max(1, (int)Math.Ceiling(delta.TotalMinutes));
            return $"{mins}分钟后重置";
        }

        public static string FormatLocalResetTime(DateTimeOffset? resetTimeUtc, TimeZoneInfo? localTimeZone = null)
        {
            if (!resetTimeUtc.HasValue)
            {
                return "当前已满，无需等待重置";
            }

            var tz = localTimeZone ?? TimeZoneInfo.Local;
            var localReset = TimeZoneInfo.ConvertTime(resetTimeUtc.Value, tz);
            var localNow = TimeZoneInfo.ConvertTime(DateTimeOffset.UtcNow, tz);

            if (localReset.Date == localNow.Date)
            {
                return $"今天 {localReset:HH:mm}";
            }
            if (localReset.Date == localNow.Date.AddDays(1))
            {
                return $"明天 {localReset:HH:mm}";
            }

            return localReset.ToString("MM-dd HH:mm", CultureInfo.InvariantCulture);
        }

        private static int GetWindowSortOrder(string window) => window.ToLowerInvariant() switch
        {
            "5h" => 0,
            "weekly" => 1,
            _ => 2
        };

        private static string ExtractJsonPayload(string raw)
        {
            var trimmed = raw.Trim();
            if (trimmed.StartsWith("{") && trimmed.EndsWith("}"))
            {
                return trimmed;
            }

            int start = trimmed.IndexOf('{');
            int end = trimmed.LastIndexOf('}');
            if (start >= 0 && end > start)
            {
                return trimmed.Substring(start, end - start + 1);
            }

            return string.Empty;
        }

        private static string? TryGetString(JsonElement obj, string propertyName)
        {
            if (obj.TryGetProperty(propertyName, out var el) && el.ValueKind == JsonValueKind.String)
            {
                return el.GetString();
            }
            return null;
        }
    }
}
