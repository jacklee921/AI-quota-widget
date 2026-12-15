using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AntigravityQuotaWidget.Core;

namespace AntigravityQuotaWidget.Services
{
    public sealed class CodexUsageClient
    {
        private readonly SemaphoreSlim _fetchGate = new(1, 1);

        public async Task<QuotaParseResult?> FetchAsync(CancellationToken cancellationToken = default)
        {
            if (!await _fetchGate.WaitAsync(0, cancellationToken).ConfigureAwait(false))
            {
                return null;
            }
            try
            {
                return await Task.Run(() => Fetch(cancellationToken), cancellationToken).ConfigureAwait(false);
            }
            finally
            {
                _fetchGate.Release();
            }
        }

        private static QuotaParseResult Fetch(CancellationToken cancellationToken)
        {
            string? executable = ResolveExecutable();
            if (executable == null)
            {
                return QuotaParseResult.Fail("未找到 Codex，请安装 Codex 或设置 CODEX_CLI_PATH");
            }

            var start = new ProcessStartInfo(executable, "app-server")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardInputEncoding = new UTF8Encoding(false),
                StandardOutputEncoding = Encoding.UTF8
            };

            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeout.CancelAfter(TimeSpan.FromSeconds(20));
            try
            {
                using var process = Process.Start(start);
                if (process == null)
                {
                    return QuotaParseResult.Fail("无法启动 Codex");
                }

                // .NET 5 ReadLine has no cancellation token. Killing only this private
                // stdio server closes its pipe and releases the background worker.
                using var registration = timeout.Token.Register(() => TryKill(process));
                try
                {
                    process.BeginErrorReadLine(); // Drain diagnostics without exposing account information.
                    var result = ReadQuota(process.StandardInput, process.StandardOutput);
                    process.StandardInput.Close();
                    process.WaitForExit(500);
                    return result;
                }
                finally
                {
                    TryKill(process);
                }
            }
            catch (Exception ex) when (ex is IOException or Win32Exception or InvalidOperationException or JsonException)
            {
                cancellationToken.ThrowIfCancellationRequested();
                return QuotaParseResult.Fail(timeout.IsCancellationRequested
                    ? "Codex 查询超时，请检查网络连接"
                    : "无法读取额度，请检查 Codex 版本及登录状态");
            }
        }

        internal static QuotaParseResult ReadQuota(TextWriter input, TextReader output)
        {
            input.WriteLine(JsonSerializer.Serialize(new
            {
                method = "initialize",
                id = 1,
                @params = new { clientInfo = new { name = "quota_widget", title = "Antigravity Quota Widget", version = "1.0.0" } }
            }));
            input.Flush();
            if (ReadResult(output, 1).ValueKind != JsonValueKind.Object)
            {
                return QuotaParseResult.Fail("Codex 初始化失败，请检查版本");
            }

            input.WriteLine("{\"method\":\"initialized\"}");
            input.WriteLine("{\"method\":\"account/rateLimits/read\",\"id\":2}");
            input.Flush();
            var result = ReadResult(output, 2);
            return result.ValueKind == JsonValueKind.Object
                ? CodexQuotaParser.Parse(result)
                : QuotaParseResult.Fail("无法读取额度，请检查网络及 Codex 的 ChatGPT 登录状态");
        }

        private static JsonElement ReadResult(TextReader output, int expectedId)
        {
            while (output.ReadLine() is string line)
            {
                if (!line.TrimStart().StartsWith("{", StringComparison.Ordinal)) continue;
                using var doc = JsonDocument.Parse(line);
                var message = doc.RootElement;
                if (message.TryGetProperty("method", out _) ||
                    !message.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.Number ||
                    !id.TryGetInt32(out int value) || value != expectedId)
                {
                    continue; // Notifications and server requests can interleave the responses.
                }

                return message.TryGetProperty("result", out var result) ? result.Clone() : default;
            }

            throw new EndOfStreamException();
        }

        private static void TryKill(Process process)
        {
            try
            {
                if (!process.HasExited) process.Kill(entireProcessTree: true);
            }
            catch (Exception ex) when (ex is InvalidOperationException or Win32Exception or AggregateException)
            {
                // A process may already have exited during shutdown.
            }
        }

        private static string? ResolveExecutable()
        {
            string? configured = Environment.GetEnvironmentVariable("CODEX_CLI_PATH")?.Trim().Trim('"');
            if (!string.IsNullOrEmpty(configured))
            {
                return Path.IsPathFullyQualified(configured) && File.Exists(configured) ? configured : null;
            }

            string bin = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "OpenAI", "Codex", "bin");
            if (Directory.Exists(bin))
            {
                try
                {
                    string? desktop = Directory.EnumerateDirectories(bin).Append(bin)
                        .Select(dir => Path.Combine(dir, "codex.exe"))
                        .Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                    if (desktop != null) return desktop;
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    // A desktop update may remove its old directory mid-search.
                }
            }

            string npm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm");
            string path = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
            foreach (string entry in path.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries).Append(npm))
            {
                string dir = entry.Trim().Trim('"');
                if (!Path.IsPathFullyQualified(dir)) continue;
                string native = Path.Combine(dir, "codex.exe");
                if (File.Exists(native)) return native;
                if (!File.Exists(Path.Combine(dir, "codex.cmd"))) continue;

                // Launch the actual npm binary, not a command shell or a script shim.
                bool arm = RuntimeInformation.OSArchitecture == Architecture.Arm64;
                string platform = arm ? "codex-win32-arm64" : "codex-win32-x64";
                string triple = arm ? "aarch64-pc-windows-msvc" : "x86_64-pc-windows-msvc";
                string packages = Path.Combine(dir, "node_modules", "@openai");
                string cli = Path.Combine(packages, "codex");
                foreach (string root in new[] { Path.Combine(cli, "node_modules", "@openai", platform), Path.Combine(packages, platform), cli })
                {
                    string vendor = Path.Combine(root, "vendor", triple);
                    foreach (string folder in new[] { "bin", "codex" })
                    {
                        string executable = Path.Combine(vendor, folder, "codex.exe");
                        if (File.Exists(executable)) return executable;
                    }
                }
            }
            return null;
        }
    }
}
