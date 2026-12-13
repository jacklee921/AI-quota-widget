# Antigravity Quota Widget

一款轻量、零依赖的跨平台（**Windows** 与 **macOS**）桌面悬浮窗小工具，通过后台调用官方 `agy usage --json` 命令实时展示 Google Antigravity 各模型剩余额度百分比与重置倒计时。

## 功能特性
- **收起态悬浮胶囊**：始终置顶、可自由拖拽的深色半透明圆角胶囊，实时展示 Gemini `5h` 与 `周` 剩余额度（如 `5h 80% · 周 58%`），并用颜色区分健康状态（`>=50%` 绿色、`20%–49%` 黄色、`<20%` 红色）。
- **展开态详情卡片**：鼠标悬停即可预览，点击可固定展开；展示全部分组（`Gemini Models`、`Claude & GPT Models` 等）的平滑进度条、本地时间重置倒计时以及精确重置时间提示（Tooltip），靠近屏幕边缘时自动向内侧展开。
- **官方数据源**：静默在后台执行 `agy usage --json`，不抓包、不探测未公开接口、不读取隐私凭证。
- **托盘 / 菜单栏与持久化配置**：
  - **Windows**：自动记住窗口位置、透明度（`75% / 85% / 95%`）、刷新频率（`1 / 2 / 5 分钟`）和始终置顶状态（保存于 `%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json`），提供系统托盘图标与开机自动启动开关。
  - **macOS**：原生 AppKit 悬浮 `NSPanel` 与顶部菜单栏状态图标（`LSUIElement`，不占用 Dock 栏），配置保存于 `~/Library/Application Support/AntigravityQuotaWidget/settings.json`，支持通过 `~/Library/LaunchAgents/com.antigravity.quota-widget.plist` 开机自动启动，并在系统休眠唤醒后自动刷新。

## 环境要求

### macOS
- macOS 13.0 (Ventura) 及以上版本（支持 Apple Silicon 与 Intel 芯片）
- 已安装 [Google Antigravity CLI (`agy`)](https://antigravity.google/docs/getting-started) 并完成登录（`agy login`）：

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy login
```

- 从源码构建需要 Xcode Command Line Tools（`swiftc`，可通过 `xcode-select --install` 安装）

### Windows
- Windows 10 / 11（64 位）
- 已安装 [Google Antigravity CLI (`agy`)](https://antigravity.google/docs/getting-started) 并完成登录（`agy login`）
- [.NET 5 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/5.0)（或基于更新的 `.NET` Windows Desktop SDK 构建）

## 快速开始

### macOS
构建原生 `.app` 应用包：

```bash
./scripts/build-macos.sh
```

如需构建通用架构（`arm64` + `x86_64`）：

```bash
./scripts/build-macos.sh --universal
```

直接启动运行：

```bash
open dist/AntigravityQuotaWidget.app
```

安装到「应用程序」目录后启动（方便配合聚焦搜索或开机自启使用）：

```bash
cp -R dist/AntigravityQuotaWidget.app /Applications/
open /Applications/AntigravityQuotaWidget.app
```

启动后右键点击悬浮胶囊或点击顶部菜单栏图标，即可调整刷新频率、透明度、始终置顶、重置位置或开机自启。

如需在未连接 `agy` 时使用内置样例数据预览界面效果，可执行：

```bash
dist/AntigravityQuotaWidget.app/Contents/MacOS/AntigravityQuotaWidget --mock
```

### Windows
1. 从 [Releases](../../releases) 页面下载 `AntigravityQuotaWidget.exe`（以及可选的 `AntigravityQuotaWidget.ico`）。
2. 双击 `AntigravityQuotaWidget.exe` 启动。
3. 右键点击悬浮胶囊或系统托盘图标，即可配置刷新频率、透明度、始终置顶或开机自动启动。

## 从源码构建与测试

### macOS
运行单元测试：

```bash
./scripts/test-macos.sh
```

打包生成 `dist/AntigravityQuotaWidget.app`：

```bash
./scripts/build-macos.sh
```

### Windows
运行单元测试：

```powershell
dotnet run --project tests\QuotaParserTests\QuotaParserTests.csproj
```

发布单文件可执行程序：

```powershell
dotnet publish src\AntigravityQuotaWidget\AntigravityQuotaWidget.csproj -c Release -r win-x64 --no-self-contained -p:PublishSingleFile=true -o dist
```
