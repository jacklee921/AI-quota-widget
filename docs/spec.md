# Antigravity Quota Floating Widget Design Spec

## Overview
A lightweight, zero-dependency cross-platform (Windows WPF + macOS AppKit) floating pill widget that displays Antigravity and ChatGPT Codex quotas. Each provider owns a separate snapshot, timestamp and refresh status.

## Core Requirements
- **Antigravity** uses `agy usage --json`. The summary uses the Gemini group. The detail panel includes all returned groups, including Claude and GPT models.
- **ChatGPT** uses the local [Codex App Server](https://developers.openai.com/codex/app-server/#rate-limits-chatgpt) over stdio. Send `initialize`, `initialized`, then `account/rateLimits/read`. Select `rateLimitsByLimitId.codex` with a fallback to the legacy `rateLimits` response. Ignore other metered products. Map 300 and 10,080 minutes to the five-hour and weekly windows regardless of slot order, subtract `usedPercent` from 100, and interpret `resetsAt` as Unix seconds. Keep authentication inside the installed clients.
- **Collapsed view** shows two aligned rows in a draggable, translucent panel with a 5h column and a Week column. Remaining quotas use green (at least 50%), amber (20% to below 50%) or red (below 20%). Missing windows display a dash.
- **Detail view** opens on hover and pins on click. It shows the last successful fetch time, a progress bar, remaining percentage, reset countdown and local reset time for each available window. Position the card inward at screen edges and scroll long content.
- **Convenience & Persistence**:
  - Remembers position, opacity, refresh interval (1/2/5 min), and always-on-top preference (`%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json` on Windows; `~/Library/Application Support/AntigravityQuotaWidget/settings.json` on macOS).
  - System tray (Windows) / Menu Bar `NSStatusItem` (macOS) with status color indicator and full context menu.
  - Optional launch-at-startup toggle (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run` on Windows; `~/Library/LaunchAgents/com.antigravity.quota-widget.plist` on macOS).
  - Single-instance guard (named Mutex on Windows; `flock` lockfile on macOS) and automatic refresh on system resume/wake from sleep.
- **Resilience**: Preserves last known good snapshot on transient errors, shows subtle status indicator and a manual refresh action in the expanded view.

## Architecture

### Windows (`src/AntigravityQuotaWidget/`)
- `Core/`: Pure data models, JSON parser, countdown/percentage/status formatting (unit-tested in `tests/QuotaParserTests/`).
- `Services/`: `AgyUsageClient`, `CodexUsageClient` and `SettingsStore`.
- `MainWindow.xaml(.cs)`, `UI/QuotaDisplay.cs` and `UI/TrayIconFactory.cs`: Frameless translucent WPF window, hover/click/drag state machine, edge-aware expansion, tray icon & context menu.

### macOS (`src/AntigravityQuotaWidget.Mac/`)
- `Sources/AntigravityQuotaCore/`: Swift 6 `QuotaModels`, `QuotaParser`, `CodexQuotaParser`, `AgyUsageClient`, `CodexUsageClient` and `SettingsStore` (unit-tested in `tests/QuotaParserMacTests/`).
- `Sources/AntigravityQuotaWidgetMac/`: Native AppKit `FloatingWidgetPanel` (`NSPanel` with `.nonactivatingPanel` & `.canJoinAllSpaces`), `PillView`, `DetailCardView`, `AppDelegate`, and `TrayIconFactory`.
- `scripts/build-macos.sh` & `scripts/test-macos.sh`: Zero-dependency `swiftc` packaging and test scripts producing `dist/AntigravityQuotaWidget.app`.
