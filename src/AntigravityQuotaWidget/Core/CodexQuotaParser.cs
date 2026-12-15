using System;
using System.Collections.Generic;
using System.Text.Json;

namespace AntigravityQuotaWidget.Core
{
    public static class CodexQuotaParser
    {
        // Accept only the result of account/rateLimits/read, never a notification or a
        // different model's quota. Older app servers only return the single rateLimits view.
        public static QuotaParseResult Parse(JsonElement result, DateTimeOffset? fetchedAtUtc = null)
        {
            var limits = Property(Property(result, "rateLimitsByLimitId"), "codex");
            if (limits.ValueKind != JsonValueKind.Object)
            {
                limits = Property(result, "rateLimits");
            }

            var id = Property(limits, "limitId");
            if (id.ValueKind == JsonValueKind.String && id.GetString() != "codex")
            {
                return QuotaParseResult.Fail("当前账户未返回 Codex 额度");
            }

            // Window duration, not position, identifies a bucket. Some plans only
            // supply one duration or use the primary slot for a weekly quota.
            var buckets = new List<QuotaBucket>(2);
            foreach (string slot in new[] { "primary", "secondary" })
            {
                var data = Property(limits, slot);
                var duration = Property(data, "windowDurationMins");
                var usage = Property(data, "usedPercent");
                if (duration.ValueKind != JsonValueKind.Number || !duration.TryGetInt32(out int minutes) ||
                    usage.ValueKind != JsonValueKind.Number || !usage.TryGetDouble(out double used) || !double.IsFinite(used))
                {
                    continue;
                }

                string? window = minutes switch { 300 => "5h", 10080 => "weekly", _ => null };
                if (window == null || buckets.Exists(b => b.Window == window))
                {
                    continue;
                }

                DateTimeOffset? reset = null;
                var timestamp = Property(data, "resetsAt");
                if (timestamp.ValueKind == JsonValueKind.Number && timestamp.TryGetInt64(out long seconds) &&
                    seconds > 0 && seconds <= DateTimeOffset.MaxValue.ToUnixTimeSeconds())
                {
                    reset = DateTimeOffset.FromUnixTimeSeconds(seconds);
                }

                buckets.Add(new QuotaBucket
                {
                    Id = $"codex-{window}",
                    Window = window,
                    RemainingFraction = (100 - Math.Clamp(used, 0, 100)) / 100,
                    ResetTimeUtc = reset
                });
            }

            if (buckets.Count == 0)
            {
                return QuotaParseResult.Fail("Codex 未返回 5 小时或每周额度");
            }

            buckets.Sort((a, b) => string.CompareOrdinal(a.Window, b.Window));
            var plan = Property(limits, "planType");
            string name = (plan.ValueKind == JsonValueKind.String ? plan.GetString()?.ToLowerInvariant() : null) switch
            {
                "plus" => "ChatGPT Plus",
                "pro" => "ChatGPT Pro",
                "free" => "ChatGPT Free",
                _ => "ChatGPT"
            };
            return QuotaParseResult.Ok(new QuotaSnapshot
            {
                FetchedAtUtc = fetchedAtUtc ?? DateTimeOffset.UtcNow,
                Groups = new[] { new QuotaGroup { Name = $"{name} · Codex", Buckets = buckets } }
            });
        }

        private static JsonElement Property(JsonElement element, string key) =>
            element.ValueKind == JsonValueKind.Object && element.TryGetProperty(key, out var value) ? value : default;
    }
}
