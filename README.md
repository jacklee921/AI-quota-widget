# AI-quota-widget

**AI-quota-widget** 是一款适用于 Windows 和 macOS 的桌面悬浮窗，可同时查看 Antigravity 和 ChatGPT 的剩余额度。

第一行显示 Antigravity 的 Gemini 额度，第二行显示当前 ChatGPT 账号的 Codex 额度。`5h` 和 `Week` 两列分别显示 5 小时和每周额度的**剩余百分比**。

## 功能

- **双行悬浮窗**。拖动即可移动，点击固定展开，再次点击收起。绿色表示剩余至少 50%，黄色表示剩余 20% 到 50% 之间，红色表示低于 20%。
- **悬停详情**。查看 Antigravity 的 Gemini、Claude 与 GPT 等分组，以及 ChatGPT Plus 的 Codex 额度。每档都有进度条、重置倒计时与本地重置时间。标题旁显示上一次成功查询的时间。
- **独立刷新**。默认每两分钟并行查询一次，也可以手动刷新。一方暂时不可用时，保留该方上一次成功的数据并提示异常。未返回的时间窗口显示横线，实际耗尽显示 `0%`。
- **本地设置**。右键悬浮窗或使用系统托盘、菜单栏可调整刷新频率（1、2、5 分钟）、透明度（75%、85%、95%）、置顶、位置与开机启动。
  - Windows 设置保存在 `%LOCALAPPDATA%\AntigravityQuotaWidget\settings.json`。
  - macOS 设置保存在 `~/Library/Application Support/AntigravityQuotaWidget/settings.json`。开机启动使用 `~/Library/LaunchAgents/com.antigravity.quota-widget.plist`。

## 额度来源

| 悬浮窗 | 查询方式 | 登录要求 |
| --- | --- | --- |
| Antigravity | `agy usage --json` | 安装 [Antigravity CLI](https://antigravity.google/docs/getting-started) 后运行 `agy login` |
| ChatGPT Plus | 本机 [Codex App Server](https://developers.openai.com/codex/app-server/#rate-limits-chatgpt) 的 `account/rateLimits/read` | 通过 ChatGPT 账号登录 [Codex](https://developers.openai.com/codex/cli/)，仅使用 API Key 无法获得该套餐额度 |

第二行按 Codex 返回的套餐名称显示，反映该账号的 **Codex** 额度，不代表网页聊天中所有模型的消息上限。工具通过本机命令行读取数据，不直接读取登录凭据，也不发起模型请求。两种客户端均可独立使用。

程序会查找桌面应用附带的 Codex 和常用安装目录。自动查找失败时，可将 `CODEX_CLI_PATH` 设为 Codex 可执行文件的绝对路径（Windows 需指向 `codex.exe`），然后重新打开悬浮窗。macOS 也支持用 `ANTIGRAVITY_AGY_PATH` 指定 `agy`。

## 环境要求

### macOS
- macOS 13.0 (Ventura) 及以上版本（支持 Apple Silicon 与 Intel 芯片）
- 已安装 [Google Antigravity CLI (`agy`)](https://antigravity.google/docs/getting-started) 并完成登录（`agy login`）：

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy login
```

- 从源码构建需要支持 Swift 6 的 Xcode Command Line Tools（`swiftc`，可通过 `xcode-select --install` 安装）

### Windows
- Windows 10 / 11（64 位）
- 已安装 [Google Antigravity CLI (`agy`)](https://antigravity.google/docs/getting-started) 并完成登录（`agy login`）
- [.NET 5 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/5.0)（或基于更新的 `.NET` Windows Desktop SDK 构建）

## 快速开始

从源码构建时，先克隆仓库并进入项目目录。Windows 和 macOS 均可使用以下命令。

```sh
git clone https://github.com/jacklee921/AI-quota-widget.git
cd AI-quota-widget
```

> 仓库已更名为 `AI-quota-widget`。当前版本的可执行文件、应用包和配置目录仍沿用 `AntigravityQuotaWidget`，已有用户无需迁移设置。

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

若要离线预览两种服务的样例数据，可执行以下命令。

```bash
dist/AntigravityQuotaWidget.app/Contents/MacOS/AntigravityQuotaWidget --mock
```

### Windows
1. 使用下方发布命令构建 `dist\AntigravityQuotaWidget.exe`，或使用已构建的版本。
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
