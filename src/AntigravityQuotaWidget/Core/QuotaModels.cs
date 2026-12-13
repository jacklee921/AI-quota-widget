using System;
using System.Collections.Generic;
using System.Linq;

namespace AntigravityQuotaWidget.Core
{
    public enum QuotaHealthLevel
    {
        Unknown,
        Good,
        Warning,
        Critical
    }

    public sealed class QuotaBucket
    {
        public string Id { get; init; } = string.Empty;
        public string Name { get; init; } = string.Empty;
        public string Description { get; init; } = string.Empty;
        public string Window { get; init; } = string.Empty;
        public double RemainingFraction { get; init; }
        public DateTimeOffset? ResetTimeUtc { get; init; }

        public int RemainingPercent =>
            (int)Math.Round(Math.Clamp(RemainingFraction, 0.0, 1.0) * 100.0, MidpointRounding.AwayFromZero);

        public QuotaHealthLevel HealthLevel => QuotaParser.GetHealthLevel(RemainingFraction);

        public string DisplayLabel => Window.ToLowerInvariant() switch
        {
            "5h" => "5 小时额度",
            "weekly" => "周额度",
            _ => string.IsNullOrWhiteSpace(Name) ? Window : Name
        };
    }

    public sealed class QuotaGroup
    {
        public string Name { get; init; } = string.Empty;
        public string Description { get; init; } = string.Empty;
        public IReadOnlyList<QuotaBucket> Buckets { get; init; } = Array.Empty<QuotaBucket>();

        public QuotaBucket? FindBucketByWindow(string window) =>
            Buckets.FirstOrDefault(b => string.Equals(b.Window, window, StringComparison.OrdinalIgnoreCase));
    }

    public sealed class QuotaSnapshot
    {
        public DateTimeOffset FetchedAtUtc { get; init; }
        public string Description { get; init; } = string.Empty;
        public IReadOnlyList<QuotaGroup> Groups { get; init; } = Array.Empty<QuotaGroup>();

        public QuotaGroup? GetGeminiGroup() =>
            Groups.FirstOrDefault(g => g.Name.Contains("Gemini", StringComparison.OrdinalIgnoreCase))
            ?? Groups.FirstOrDefault();

        public QuotaBucket? GeminiFiveHour => GetGeminiGroup()?.FindBucketByWindow("5h");
        public QuotaBucket? GeminiWeekly => GetGeminiGroup()?.FindBucketByWindow("weekly");

        public QuotaHealthLevel OverallGeminiHealth
        {
            get
            {
                var fiveH = GeminiFiveHour;
                var weekly = GeminiWeekly;
                if (fiveH == null && weekly == null)
                {
                    return QuotaHealthLevel.Unknown;
                }

                double minFraction = 1.0;
                if (fiveH != null) minFraction = Math.Min(minFraction, fiveH.RemainingFraction);
                if (weekly != null) minFraction = Math.Min(minFraction, weekly.RemainingFraction);
                return QuotaParser.GetHealthLevel(minFraction);
            }
        }
    }

    public sealed class QuotaParseResult
    {
        public bool Success { get; init; }
        public QuotaSnapshot? Snapshot { get; init; }
        public string? ErrorMessage { get; init; }

        public static QuotaParseResult Ok(QuotaSnapshot snapshot) =>
            new() { Success = true, Snapshot = snapshot };

        public static QuotaParseResult Fail(string error) =>
            new() { Success = false, ErrorMessage = error };
    }
}
