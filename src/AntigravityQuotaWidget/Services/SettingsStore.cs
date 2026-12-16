using System;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace AntigravityQuotaWidget.Services
{
    public sealed class WidgetSettings
    {
        public double? PillLeft { get; set; }
        public double? PillTop { get; set; }
        public bool AlwaysOnTop { get; set; } = true;
        public double Opacity { get; set; } = 0.85;
        public int RefreshIntervalSeconds { get; set; } = 120;
    }

    public static class SettingsStore
    {
        private const string AppName = "AntigravityQuotaWidget";
        private const string RunRegistryKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true
        };

        private static string SettingsDirectory =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), AppName);

        private static string SettingsFilePath =>
            Path.Combine(SettingsDirectory, "settings.json");

        public static WidgetSettings Load()
        {
            try
            {
                if (!File.Exists(SettingsFilePath))
                {
                    return new WidgetSettings();
                }

                string json = File.ReadAllText(SettingsFilePath);
                var settings = JsonSerializer.Deserialize<WidgetSettings>(json);
                if (settings == null)
                {
                    return new WidgetSettings();
                }

                settings.Opacity = Math.Clamp(settings.Opacity, 0.5, 1.0);
                if (settings.RefreshIntervalSeconds is not (60 or 120 or 300))
                {
                    settings.RefreshIntervalSeconds = 120;
                }
                return settings;
            }
            catch
            {
                return new WidgetSettings();
            }
        }

        public static void Save(WidgetSettings settings)
        {
            try
            {
                Directory.CreateDirectory(SettingsDirectory);
                string json = JsonSerializer.Serialize(settings, JsonOptions);
                File.WriteAllText(SettingsFilePath, json);
            }
            catch
            {
                // Non-fatal: ignore storage errors.
            }
        }

        public static bool IsAutoStartEnabled()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegistryKey, writable: false);
                var value = key?.GetValue(AppName) as string;
                return !string.IsNullOrWhiteSpace(value);
            }
            catch
            {
                return false;
            }
        }

        internal static void UpdateLegacyAutoStartPath()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegistryKey, writable: true);
                if (key?.GetValue(AppName) is not string command ||
                    !string.Equals(Path.GetFileName(command.Trim().Trim('"')), $"{AppName}.exe", StringComparison.OrdinalIgnoreCase))
                {
                    return;
                }

                using var process = Process.GetCurrentProcess();
                var executablePath = process.MainModule?.FileName;
                if (executablePath != null &&
                    string.Equals(Path.GetFileName(executablePath), "AI-quota-widget.exe", StringComparison.OrdinalIgnoreCase))
                {
                    key.SetValue(AppName, $"\"{executablePath}\"");
                }
            }
            catch
            {
                // The existing entry can still be updated through the tray menu.
            }
        }

        public static bool SetAutoStart(bool enabled)
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegistryKey, writable: true);
                if (key == null)
                {
                    return false;
                }

                if (enabled)
                {
                    string? exePath = Process.GetCurrentProcess().MainModule?.FileName;
                    if (string.IsNullOrWhiteSpace(exePath))
                    {
                        return false;
                    }
                    key.SetValue(AppName, $"\"{exePath}\"");
                }
                else
                {
                    key.DeleteValue(AppName, throwOnMissingValue: false);
                }

                return true;
            }
            catch
            {
                return false;
            }
        }
    }
}
