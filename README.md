# Antigravity Quota Widget

A lightweight, zero-dependency Windows WPF floating pill widget that polls the official `agy usage --json` CLI and displays your real-time Google Antigravity model quota remaining percentages and reset countdowns.

## Features
- **Collapsed Floating Pill**: Always-on-top, draggable, translucent dark rounded pill showing Gemini `5h` and `Weekly` remaining percentages (`5h 80% · 周 58%`) with color-coded health indicators (`>=50%` green, `20%–49%` amber, `<20%` red).
- **Expanded Detail Card**: Hover to preview or click to pin open. Shows all model groups (`Gemini Models`, `Claude & GPT Models`) with smooth progress bars, local-time reset countdowns, and exact reset time tooltips. Automatically expands inward near screen edges.
- **Official Data Source**: Queries `agy usage --json` silently in the background (`CreateNoWindow = true`) — no scraping or undocumented endpoints.
- **System Tray & Persistence**: Remembers position, opacity (`75% / 85% / 95%`), refresh interval (`1 / 2 / 5 min`), and always-on-top state in `%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json`. Includes a system tray icon and optional Windows launch-at-startup toggle.

## Requirements
- Windows 10 / 11 (x64)
- [Google Antigravity CLI (`agy`)](https://antigravity.google/product/antigravity-cli/) installed and signed in (`agy login`)
- [.NET 5 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/5.0) (or build targeting a newer `.NET` Windows Desktop SDK)

## Quick Start
1. Download `AntigravityQuotaWidget.exe` (and optional `AntigravityQuotaWidget.ico`) from the [Releases](../../releases) page.
2. Double-click `AntigravityQuotaWidget.exe` to launch.
3. Right-click the pill or the system tray icon to configure refresh interval, opacity, always-on-top, or launch-at-startup.

## Build & Test from Source
Run unit tests:

```powershell
dotnet run --project tests\QuotaParserTests\QuotaParserTests.csproj
```

Publish a single-file executable:

```powershell
dotnet publish src\AntigravityQuotaWidget\AntigravityQuotaWidget.csproj -c Release -r win-x64 --no-self-contained -p:PublishSingleFile=true -o dist
```
