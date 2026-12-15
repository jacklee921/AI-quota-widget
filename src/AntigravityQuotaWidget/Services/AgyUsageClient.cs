using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using AntigravityQuotaWidget.Core;

namespace AntigravityQuotaWidget.Services
{
    public sealed class AgyUsageClient
    {
        private static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(25);
        private readonly SemaphoreSlim _fetchGate = new(1, 1);

        public async Task<QuotaParseResult?> FetchAsync(CancellationToken cancellationToken = default)
        {
            if (!await _fetchGate.WaitAsync(0, cancellationToken).ConfigureAwait(false))
            {
                // A fetch is already in flight; skip overlapping trigger.
                return null;
            }

            try
            {
                string agyPath = ResolveAgyExecutable();
                var psi = new ProcessStartInfo
                {
                    FileName = agyPath,
                    Arguments = "usage --json",
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    StandardOutputEncoding = Encoding.UTF8,
                    StandardErrorEncoding = Encoding.UTF8
                };
                // Prevent agy.exe from spawning a detached --bg-updater -> --version child process without CREATE_NO_WINDOW.
                psi.Environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true";

                using var process = new Process { StartInfo = psi };
                try
                {
                    if (!process.Start())
                    {
                        return QuotaParseResult.Fail("无法启动 agy 命令");
                    }
                }
                catch (Exception ex)
                {
                    return QuotaParseResult.Fail($"未找到或无法执行 agy：{ex.Message}");
                }

                var stdoutTask = process.StandardOutput.ReadToEndAsync();
                var stderrTask = process.StandardError.ReadToEndAsync();

                using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                timeoutCts.CancelAfter(DefaultTimeout);

                try
                {
                    await process.WaitForExitAsync(timeoutCts.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    TryKillProcess(process);
                    if (cancellationToken.IsCancellationRequested)
                    {
                        throw;
                    }
                    return QuotaParseResult.Fail("查询超时，请检查网络连接");
                }

                string stdout = await stdoutTask.ConfigureAwait(false);
                string stderr = await stderrTask.ConfigureAwait(false);

                var parsed = QuotaParser.Parse(stdout, DateTimeOffset.UtcNow);
                if (parsed.Success)
                {
                    return parsed;
                }

                if (process.ExitCode != 0)
                {
                    string detail = !string.IsNullOrWhiteSpace(stderr)
                        ? stderr.Trim()
                        : (!string.IsNullOrWhiteSpace(stdout) ? stdout.Trim() : $"退出码 {process.ExitCode}");
                    if (detail.Length > 140)
                    {
                        detail = detail.Substring(0, 140) + "...";
                    }
                    return QuotaParseResult.Fail($"agy 执行失败：{detail}");
                }

                return parsed;
            }
            finally
            {
                _fetchGate.Release();
            }
        }

        public static string ResolveAgyExecutable()
        {
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrWhiteSpace(localAppData))
            {
                string defaultPath = Path.Combine(localAppData, "agy", "bin", "agy.exe");
                if (File.Exists(defaultPath))
                {
                    return defaultPath;
                }
            }

            string? pathEnv = Environment.GetEnvironmentVariable("PATH");
            if (!string.IsNullOrWhiteSpace(pathEnv))
            {
                foreach (string dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
                {
                    try
                    {
                        string candidate = Path.Combine(dir.Trim(), "agy.exe");
                        if (File.Exists(candidate))
                        {
                            return candidate;
                        }
                    }
                    catch
                    {
                        // Ignore malformed PATH entries.
                    }
                }
            }

            return "agy";
        }

        private static void TryKillProcess(Process process)
        {
            try
            {
                if (!process.HasExited)
                {
                    process.Kill(entireProcessTree: true);
                }
            }
            catch
            {
                // Ignore race conditions on exit.
            }
        }
    }
}
