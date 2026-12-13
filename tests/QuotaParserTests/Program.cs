using System;
using AntigravityQuotaWidget.Core;

namespace QuotaParserTests
{
    internal static class Program
    {
        private static int _passed;
        private static int _failed;

        private static int Main()
        {
            RunTest("Parse valid agy usage JSON and order buckets", TestParseValidPayload);
            RunTest("Parse payload wrapped with extra log lines", TestParseWithSurroundingNoise);
            RunTest("Handle error status cleanly", TestParseErrorStatus);
            RunTest("Handle malformed JSON gracefully", TestParseInvalidJson);
            RunTest("Format countdown across days, hours, minutes, full, and expired", TestFormatCountdown);
            RunTest("Evaluate health levels at boundary thresholds", TestHealthThresholds);

            Console.WriteLine();
            Console.WriteLine($"Tests completed: {_passed} passed, {_failed} failed.");
            return _failed == 0 ? 0 : 1;
        }

        private static void TestParseValidPayload()
        {
            const string sample = "{\"conversation_id\":\"\",\"status\":\"SUCCESS\",\"command\":{\"name\":\"usage\",\"data\":{\"description\":\"Quota desc\",\"groups\":[{\"name\":\"Gemini Models\",\"description\":\"Gemini group\",\"buckets\":[{\"id\":\"gemini-weekly\",\"name\":\"Weekly Limit Remaining\",\"description\":\"4d\",\"window\":\"weekly\",\"remaining_fraction\":0.581384,\"reset_time\":\"2026-12-17T21:08:23Z\"},{\"id\":\"gemini-5h\",\"name\":\"Five Hour Limit Remaining\",\"description\":\"15m\",\"window\":\"5h\",\"remaining_fraction\":0.80282,\"reset_time\":\"2026-12-13T16:47:47Z\"}]},{\"name\":\"Claude and GPT models\",\"description\":\"3p group\",\"buckets\":[{\"id\":\"3p-weekly\",\"name\":\"Weekly Limit Remaining\",\"window\":\"weekly\",\"remaining_fraction\":0.5,\"reset_time\":\"2026-12-18T07:56:40Z\"},{\"id\":\"3p-5h\",\"name\":\"Five Hour Limit Remaining\",\"window\":\"5h\",\"remaining_fraction\":1}]}]}}}";

            var now = new DateTimeOffset(2026, 12, 13, 16, 32, 0, TimeSpan.Zero);
            var result = QuotaParser.Parse(sample, now);

            Assert(result.Success, "Expected parse success");
            Assert(result.Snapshot != null, "Expected snapshot");
            Assert(result.Snapshot!.Groups.Count == 2, $"Expected 2 groups, got {result.Snapshot.Groups.Count}");

            var gemini = result.Snapshot.GetGeminiGroup();
            Assert(gemini != null && gemini.Name == "Gemini Models", "Expected Gemini group");
            Assert(gemini!.Buckets[0].Window == "5h", "Expected 5h bucket ordered first");
            Assert(gemini.Buckets[1].Window == "weekly", "Expected weekly bucket ordered second");
            Assert(result.Snapshot.GeminiFiveHour!.RemainingPercent == 80, "Expected Gemini 5h 80%");
            Assert(result.Snapshot.GeminiWeekly!.RemainingPercent == 58, "Expected Gemini weekly 58%");
            Assert(result.Snapshot.OverallGeminiHealth == QuotaHealthLevel.Good, "Expected Good overall health");

            var claude = result.Snapshot.Groups[1];
            Assert(claude.Buckets[0].Window == "5h" && claude.Buckets[0].RemainingPercent == 100, "Expected Claude 5h 100%");
            Assert(claude.Buckets[0].ResetTimeUtc == null, "Expected null reset_time when full");
        }

        private static void TestParseWithSurroundingNoise()
        {
            const string noisy = "Warning: telemetry disabled\n{\"status\":\"SUCCESS\",\"command\":{\"name\":\"usage\",\"data\":{\"groups\":[{\"name\":\"Gemini Models\",\"buckets\":[{\"window\":\"5h\",\"remaining_fraction\":0.35}]}]}}}\nDone.";
            var result = QuotaParser.Parse(noisy);
            Assert(result.Success, "Expected noisy payload to parse");
            Assert(result.Snapshot!.GeminiFiveHour!.RemainingPercent == 35, "Expected 35%");
            Assert(result.Snapshot.OverallGeminiHealth == QuotaHealthLevel.Warning, "Expected Warning health");
        }

        private static void TestParseErrorStatus()
        {
            const string err = "{\"status\":\"ERROR\",\"error\":\"Not authenticated\"}";
            var result = QuotaParser.Parse(err);
            Assert(!result.Success, "Expected failure for ERROR status");
            Assert(result.ErrorMessage!.Contains("Not authenticated"), "Expected error detail");
        }

        private static void TestParseInvalidJson()
        {
            var result = QuotaParser.Parse("{not-valid-json");
            Assert(!result.Success, "Expected failure for invalid JSON");
        }

        private static void TestFormatCountdown()
        {
            var now = new DateTimeOffset(2026, 12, 13, 16, 30, 0, TimeSpan.Zero);

            Assert(
                QuotaParser.FormatCountdown(null, now, 1.0) == "已满",
                "Expected 已满 when full and no reset time");
            Assert(
                QuotaParser.FormatCountdown(now.AddMinutes(-1), now, 0.5) == "即将重置",
                "Expected 即将重置 when reset time already passed");
            Assert(
                QuotaParser.FormatCountdown(now.AddMinutes(15), now, 0.8) == "15分钟后重置",
                "Expected 15分钟后重置");
            Assert(
                QuotaParser.FormatCountdown(now.AddHours(2).AddMinutes(10), now, 0.5) == "2小时10分后重置",
                "Expected 2小时10分后重置");
            Assert(
                QuotaParser.FormatCountdown(now.AddDays(4).AddHours(4), now, 0.58) == "4天4小时后重置",
                "Expected 4天4小时后重置");
        }

        private static void TestHealthThresholds()
        {
            Assert(QuotaParser.GetHealthLevel(0.80) == QuotaHealthLevel.Good, "0.80 -> Good");
            Assert(QuotaParser.GetHealthLevel(0.50) == QuotaHealthLevel.Good, "0.50 -> Good");
            Assert(QuotaParser.GetHealthLevel(0.49) == QuotaHealthLevel.Warning, "0.49 -> Warning");
            Assert(QuotaParser.GetHealthLevel(0.20) == QuotaHealthLevel.Warning, "0.20 -> Warning");
            Assert(QuotaParser.GetHealthLevel(0.19) == QuotaHealthLevel.Critical, "0.19 -> Critical");
            Assert(QuotaParser.GetHealthLevel(0.00) == QuotaHealthLevel.Critical, "0.00 -> Critical");
        }

        private static void RunTest(string name, Action test)
        {
            try
            {
                test();
                _passed++;
                Console.WriteLine($"[PASS] {name}");
            }
            catch (Exception ex)
            {
                _failed++;
                Console.WriteLine($"[FAIL] {name}: {ex.Message}");
            }
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition)
            {
                throw new InvalidOperationException(message);
            }
        }
    }
}
