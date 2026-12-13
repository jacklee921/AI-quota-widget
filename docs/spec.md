# Antigravity Quota Floating Widget Design Spec

## Overview
A lightweight, zero-dependency cross-platform (Windows WPF + macOS AppKit) floating pill widget that polls the official `agy usage --json` CLI command in the background and displays real-time Antigravity model quota remaining percentages and reset countdowns.

## Core Requirements
- **Official Data Source**: Invokes `agy usage --json` silently (`CreateNoWindow = true` on Windows; background `Process` with enriched `PATH` and login-shell lookup on macOS), never probing undocumented endpoints or scraping credentials.
- **Collapsed Pill Mode**: Always-on-top, draggable, translucent dark rounded pill showing Gemini 5h and Weekly remaining percentages (e.g. `5h 80% · 周 58%`) with color-coded health indicators (`>=50%` green, `20%–49%` amber, `<20%` red).
- **Expanded Detail Card**: Triggered by hover (auto-collapse on leave) or click (pinned toggle). Automatically expands upward/leftward near screen edges while keeping the pill anchored in place. Displays all model groups (`Gemini Models`, `Claude and GPT models`, and any future groups) with progress bars, remaining percentages, and local-time reset countdowns.
- **Convenience & Persistence**:
  - Remembers position, opacity, refresh interval (1/2/5 min), and always-on-top preference (`%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json` on Windows; `~/Library/Application Support/AntigravityQuotaWidget/settings.json` on macOS).
  - System tray (Windows) / Menu Bar `NSStatusItem` (macOS) with status color indicator and full context menu.
  - Optional launch-at-startup toggle (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run` on Windows; `~/Library/LaunchAgents/com.antigravity.quota-widget.plist` on macOS).
  - Single-instance guard (named Mutex on Windows; `flock` lockfile on macOS) and automatic refresh on system resume/wake from sleep.
- **Resilience**: Preserves last known good snapshot on transient errors, shows subtle status indicator and retry button in expanded view.

## Architecture

### Windows (`src/AntigravityQuotaWidget/`)
- `Core/`: Pure data models, JSON parser, countdown/percentage/status formatting (unit-tested in `tests/QuotaParserTests/`).
- `Services/`: `AgyUsageClient` and `SettingsStore`.
- `MainWindow.xaml(.cs)` & `UI/TrayIconFactory.cs`: Frameless translucent WPF window, hover/click/drag state machine, edge-aware expansion, tray icon & context menu.

### macOS (`src/AntigravityQuotaWidget.Mac/`)
- `Sources/AntigravityQuotaCore/`: Swift 6 `QuotaModels`, `QuotaParser`, `AgyUsageClient`, and `SettingsStore` (unit-tested in `tests/QuotaParserMacTests/`).
- `Sources/AntigravityQuotaWidgetMac/`: Native AppKit `FloatingWidgetPanel` (`NSPanel` with `.nonactivatingPanel` & `.canJoinAllSpaces`), `PillView`, `DetailCardView`, `AppDelegate`, and `TrayIconFactory`.
- `scripts/build-macos.sh` & `scripts/test-macos.sh`: Zero-dependency `swiftc` packaging and test scripts producing `dist/AntigravityQuotaWidget.app`.
