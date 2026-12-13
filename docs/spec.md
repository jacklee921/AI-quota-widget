# Antigravity Quota Floating Widget Design Spec

## Overview
A lightweight, zero-dependency Windows WPF floating pill widget that polls the official `agy usage --json` CLI command in the background and displays real-time Antigravity model quota remaining percentages and reset countdowns.

## Core Requirements
- **Official Data Source**: Invokes `agy usage --json` silently (`CreateNoWindow = true`), never probing undocumented endpoints or scraping credentials.
- **Collapsed Pill Mode**: Always-on-top, draggable, translucent dark rounded pill showing Gemini 5h and Weekly remaining percentages (e.g. `5h 80% · 周 58%`) with color-coded health indicators (`>=50%` green, `20%–49%` amber, `<20%` red).
- **Expanded Detail Card**: Triggered by hover (auto-collapse on leave) or click (pinned toggle). Automatically expands upward/leftward near screen edges while keeping the pill anchored in place. Displays all model groups (`Gemini Models`, `Claude and GPT models`, and any future groups) with progress bars, remaining percentages, and local-time reset countdowns.
- **Convenience & Persistence**:
  - Remembers position, opacity, refresh interval (1/2/5 min), and always-on-top preference in `%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json`.
  - System tray icon with status color indicator and full context menu.
  - Optional launch-at-startup toggle via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`.
  - Single-instance mutex guard and automatic refresh on system resume from sleep.
- **Resilience**: Preserves last known good snapshot on transient errors, shows subtle status indicator and retry button in expanded view.

## Architecture
- `src/AntigravityQuotaWidget/Core/`: Pure data models, JSON parser, countdown/percentage/status formatting (unit-tested independently).
- `src/AntigravityQuotaWidget/Services/`: `AgyUsageClient` (subprocess runner with timeout & path resolution) and `SettingsStore` (JSON settings + Windows startup registry helper).
- `src/AntigravityQuotaWidget/MainWindow.xaml(.cs)`: Frameless translucent WPF window, hover/click/drag state machine, edge-aware expansion, dynamic group rendering, tray icon & context menu.
- `tests/QuotaParserTests/`: Standalone test suite verifying parsing, formatting, missing reset times, error handling, and color thresholds.
