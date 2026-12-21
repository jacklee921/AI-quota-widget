using System;
using System.IO;
using System.Text.Json;
using AntigravityQuotaWidget.Core;
using AntigravityQuotaWidget.Services;
using AntigravityQuotaWidget.UI;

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
            RunTest("Match ChatGPT Plus by limit ID, duration and Unix reset", TestCodexWindows);
            RunTest("Support older servers and partial Codex windows", TestCodexPartial);
            RunTest("Reject unrelated or malformed Codex limits", TestCodexInvalid);
            RunTest("Perform read-only Codex handshake and ignore notifications", TestCodexProtocol);
            RunTest("Hide Codex server error details", TestCodexError);

            RunTest("Keep provider refreshes, failure state and timestamps independent", TestProviderDisplay);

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

        private static void TestCodexWindows()
        {
            using var response = JsonDocument.Parse(@"{
                ""rateLimits"": {""primary"": {""windowDurationMins"": 300, ""usedPercent"": 100}},
                ""rateLimitsByLimitId"": {
                    ""other"": {""primary"": {""windowDurationMins"": 300, ""usedPercent"": 70}},
                    ""codex"": {
                        ""limitId"": ""codex"", ""planType"": ""plus"",
                        ""primary"": {""windowDurationMins"": 10080, ""usedPercent"": 42, ""resetsAt"": 1800000000},
                        ""secondary"": {""windowDurationMins"": 300, ""usedPercent"": 80, ""resetsAt"": 1799900000}
                    }
                }
            }");
            var now = DateTimeOffset.FromUnixTimeSeconds(1799899000);
            var snapshot = CodexQuotaParser.Parse(response.RootElement, now).Snapshot!;
            Assert(snapshot.FetchedAtUtc == now && snapshot.Groups.Count == 1, "Expected an independent Codex snapshot");
            var group = snapshot.Groups[0];
            Assert(group.Name == "ChatGPT Plus · Codex", "Expected Plus plan label");
            var fiveHour = group.Buckets[0];
            Assert(fiveHour.Window == "5h" && fiveHour.RemainingPercent == 20, "Expected 20% remaining");
            Assert(fiveHour.HealthLevel == QuotaHealthLevel.Warning, "20% should not round down into critical");
            Assert(fiveHour.ResetTimeUtc == now.AddSeconds(1000), "Expected reset from Unix seconds");
            var weekly = group.FindBucketByWindow("weekly")!;
            Assert(weekly.RemainingPercent == 58 && weekly.ResetTimeUtc?.ToUnixTimeSeconds() == 1800000000,
                "Expected 58% weekly and its own reset time");
        }

        private static void TestCodexPartial()
        {
            using var response = JsonDocument.Parse(@"{""rateLimits"":{
                ""primary"": {""windowDurationMins"":10080, ""usedPercent"":100, ""resetsAt"":9223372036854775807},
                ""secondary"": {""windowDurationMins"":15, ""usedPercent"":60}
            }}");
            var group = CodexQuotaParser.Parse(response.RootElement).Snapshot!.Groups[0];
            Assert(group.Name == "ChatGPT · Codex", "Do not invent a plan");
            Assert(group.Buckets.Count == 1 && group.Buckets[0].Window == "weekly", "15 minutes is not 5 hours");
            Assert(group.Buckets[0].RemainingPercent == 0 && group.Buckets[0].ResetTimeUtc == null,
                "Keep a real zero quota even if the reset time is invalid");
        }

        private static void TestCodexInvalid()
        {
            foreach (string payload in new[] {
                "null", "{}", @"{""rateLimits"":{""primary"":null}}",
                @"{""rateLimits"":{""primary"":{""windowDurationMins"":300}}}",
                @"{""rateLimits"":{""primary"":{""windowDurationMins"":300,""usedPercent"":""bad""}}}",
                @"{""rateLimits"":{""limitId"":""other"",""primary"":{""windowDurationMins"":300,""usedPercent"":40}}}"
            })
            {
                using var response = JsonDocument.Parse(payload);
                Assert(!CodexQuotaParser.Parse(response.RootElement).Success, "Unexpected quota from invalid data");
            }
        }

        private static void TestCodexProtocol()
        {
            using var output = new StringReader(@"startup message
{""method"":""account/updated"",""params"":{}}
{""id"":1,""result"":{}}
{""id"":2,""method"":""server/request""}
{""id"":3,""result"":{}}
{""id"":2,""result"":{""rateLimits"":{""planType"":""pro"",""primary"":{""windowDurationMins"":300,""usedPercent"":0}}}}");
            using var input = new StringWriter();
            var group = CodexUsageClient.ReadQuota(input, output).Snapshot!.Groups[0];
            Assert(group.Name == "ChatGPT Pro · Codex" && group.Buckets[0].RemainingPercent == 100, "Expected Pro at 100%");
            using var messages = new StringReader(input.ToString());
            foreach (string method in new[] { "initialize", "initialized", "account/rateLimits/read" })
            {
                using var request = JsonDocument.Parse(messages.ReadLine()!);
                Assert(request.RootElement.GetProperty("method").GetString() == method, $"Expected {method}");
            }
            Assert(messages.ReadLine() == null, "No additional requests expected");
        }

        private static void TestCodexError()
        {
            using var output = new StringReader(@"{""id"":1,""result"":{}}
{""id"":2,""error"":{""message"":""private diagnostics""}}");
            using var input = new StringWriter();
            var error = CodexUsageClient.ReadQuota(input, output);
            Assert(!error.Success && !error.ErrorMessage!.Contains("private"), "Do not echo private server errors");
        }

        private static void TestProviderDisplay()
        {
            var now = DateTimeOffset.UtcNow;
            var agy = new QuotaSource(codex: false);
            var chat = new QuotaSource(codex: true);
            var agyPayload = @"{""command"":{""data"":{""groups"":[
                {""name"":""Claude and GPT models"",""buckets"":[{""window"":""5h"",""remaining_fraction"":0.2}]},
                {""name"":""Gemini Models"",""buckets"":[{""window"":""5h"",""remaining_fraction"":0.8}]}
            ]}}}";
            agy.Apply(QuotaParser.Parse(agyPayload, now));
            using var response = JsonDocument.Parse(@"{""rateLimits"":{""planType"":""plus"",
                ""secondary"":{""windowDurationMins"":10080,""usedPercent"":100}}}");
            chat.Apply(CodexQuotaParser.Parse(response.RootElement, now));
            var initial = chat.ForDisplay(now);
            Assert(initial.Name == "ChatGPT Plus" && initial.Groups[0].Name.Contains("Codex"), "Wrong service label");
            Assert(initial.PillName == "GPT" && agy.ForDisplay(now).PillName == "Gemini",
                "Expected compact provider names in the floating pill");
            Assert(initial.FiveHour.Remaining == "—" && initial.Weekly.Remaining == "0%", "Unknown must differ from zero");
            Assert(initial.Weekly.Countdown == "暂无重置时间", "Missing reset does not imply full quota");

            var later = now.AddMinutes(10);
            chat.Apply(QuotaParseResult.Fail("offline"));
            agy.Apply(QuotaParser.Parse(agyPayload, later));
            var stale = chat.ForDisplay(later);
            var fresh = agy.ForDisplay(later);
            Assert(stale.IsStale && stale.Weekly.Remaining == "0%" &&
                stale.Updated.Contains(now.ToLocalTime().ToString("HH:mm:ss")), "Failure lost last successful data");
            Assert(!fresh.IsStale && fresh.FiveHour.Remaining == "80%" && fresh.Groups.Count == 2 &&
                fresh.Updated.Contains(later.ToLocalTime().ToString("HH:mm:ss")), "Antigravity was affected by Codex failure");

            chat.Apply(CodexQuotaParser.Parse(response.RootElement, later));
            Assert(!chat.ForDisplay(later).IsStale, "Successful retry must clear the warning");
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
