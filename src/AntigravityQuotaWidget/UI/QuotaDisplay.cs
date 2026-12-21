using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using AntigravityQuotaWidget.Core;

namespace AntigravityQuotaWidget.UI
{
    // Each provider keeps its own last success. A failed refresh must not
    // advance the timestamp or turn missing data into a zero balance.
    internal sealed class QuotaSource
    {
        private readonly bool _codex;
        private QuotaSnapshot? _snapshot;
        private string? _error;

        public QuotaSource(bool codex) => _codex = codex;

        public void Apply(QuotaParseResult result)
        {
            if (result.Success && result.Snapshot != null)
            {
                _snapshot = result.Snapshot;
                _error = null;
            }
            else
            {
                _error = result.ErrorMessage ?? "暂时无法获取额度";
            }
        }

        public ProviderDisplay ForDisplay(DateTimeOffset now)
        {
            var groups = _snapshot?.Groups ?? Array.Empty<QuotaGroup>();
            var main = _codex ? groups.FirstOrDefault() : _snapshot?.GetGeminiGroup();
            var name = _codex ? main?.Name.Split(" · ")[0] ?? "ChatGPT Plus" : "Antigravity";
            var updated = _snapshot == null
                ? (_error == null ? "正在查询…" : "未连接")
                : $"{(_error == null ? "更新" : "上次成功")} {_snapshot.FetchedAtUtc.ToLocalTime():HH:mm:ss}";
            var descriptions = groups.Select(group =>
            {
                var label = _codex ? group.Name : $"Antigravity  ·  {ModelName(group.Name)}";
                var buckets = group.Buckets.Select(bucket => new BucketDisplay(bucket, now)).ToList();
                return new GroupDisplay(label, group.Description, buckets);
            }).ToList();

            if (descriptions.Count == 0)
                descriptions.Add(new GroupDisplay(_codex ? $"{name} · Codex" : name, "", Array.Empty<BucketDisplay>()));

            return new ProviderDisplay(name, _codex, updated, _error,
                new BucketDisplay(main?.FindBucketByWindow("5h"), now),
                new BucketDisplay(main?.FindBucketByWindow("weekly"), now), descriptions);
        }

        private static string ModelName(string name)
        {
            if (name.Equals("Gemini Models", StringComparison.OrdinalIgnoreCase)) return "Gemini";
            if (name.Equals("Claude and GPT models", StringComparison.OrdinalIgnoreCase)
                || name.Equals("Claude & GPT Models", StringComparison.OrdinalIgnoreCase))
                return "Claude & GPT";
            return name;
        }
    }

    internal record ProviderDisplay(string Name, bool IsCodex, string Updated, string? Error,
        BucketDisplay FiveHour, BucketDisplay Weekly, IReadOnlyList<GroupDisplay> Groups)
    {
        public string PillName => IsCodex ? "GPT" : "Gemini";
        public bool IsStale => Error != null;
        public QuotaHealthLevel Health => (QuotaHealthLevel)Math.Max((int)FiveHour.Health, (int)Weekly.Health);
    }

    internal record GroupDisplay(string Name, string Description, IReadOnlyList<BucketDisplay> Buckets);

    internal sealed class BucketDisplay
    {
        public string Window { get; }
        public string Remaining { get; }
        public string Countdown { get; }
        public string Reset { get; }
        public string Hint { get; }
        public QuotaHealthLevel Health { get; }
        public GridLength FillWidth { get; }
        public GridLength EmptyWidth { get; }

        public BucketDisplay(QuotaBucket? bucket, DateTimeOffset now)
        {
            Health = bucket?.HealthLevel ?? QuotaHealthLevel.Unknown;
            Remaining = bucket == null ? "—" : $"{bucket.RemainingPercent}%";
            Window = bucket?.Window.ToLowerInvariant() switch
            {
                "5h" => "5h",
                "weekly" => "Week",
                _ => bucket?.DisplayLabel ?? ""
            };

            var fraction = Math.Clamp(bucket?.RemainingFraction ?? 0, 0, 1);
            FillWidth = new GridLength(fraction, GridUnitType.Star);
            EmptyWidth = new GridLength(1 - fraction, GridUnitType.Star);
            var reset = bucket?.ResetTimeUtc;
            Countdown = reset.HasValue || fraction >= 0.999
                ? QuotaParser.FormatCountdown(reset, now, fraction)
                : "暂无重置时间";
            Reset = reset.HasValue ? QuotaParser.FormatLocalResetTime(reset) : "";
            Hint = reset.HasValue ? $"本地重置时间  {reset.Value.ToLocalTime():yyyy-MM-dd HH:mm:ss}" : Countdown;
        }
    }
}
