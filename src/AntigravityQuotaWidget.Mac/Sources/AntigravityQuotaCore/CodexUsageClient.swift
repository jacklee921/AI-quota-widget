import Darwin
import Foundation

public actor CodexUsageClient {
    private var isFetching = false
    private let mock: Bool

    public init(mock: Bool = false) {
        self.mock = mock
    }

    public func fetch() async -> QuotaParseResult? {
        guard !isFetching else { return nil }
        isFetching = true
        defer { isFetching = false }

        if mock {
            let now = Date().timeIntervalSince1970
            return CodexQuotaParser.parse(result: ["rateLimits": [
                "planType": "plus",
                "primary": ["windowDurationMins": 300, "usedPercent": 26, "resetsAt": now + 7_800],
                "secondary": ["windowDurationMins": 10_080, "usedPercent": 62, "resetsAt": now + 230_400]
            ]])
        }

        // Return only the final outcome so transient failures do not mark the
        // previous snapshot as stale while the refresh is still in progress.
        var result = await Self.queryOnce()
        for _ in 0..<2 {
            guard !result.success else { break }
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return nil
            }
            result = await Self.queryOnce()
        }
        return result
    }

    private static func queryOnce() async -> QuotaParseResult {
        guard let executable = resolveExecutable() else {
            return .fail("未找到 Codex，请安装 Codex 或设置 CODEX_CLI_PATH")
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: Self.query(executable))
            }
        }
    }

    private static func resolveExecutable() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let home = fm.homeDirectoryForCurrentUser.path
        if let override = env["CODEX_CLI_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override.hasPrefix("/") && fm.isExecutableFile(atPath: override) ? override : nil
        }
        var paths: [String] = []
        // Finder launches omit Homebrew from PATH. Support both desktop bundle layouts.
        for root in ["/Applications", "\(home)/Applications"] {
            for app in ["ChatGPT", "Codex"] {
                let base = "\(root)/\(app).app/Contents/Resources"
                paths += [
                    "\(base)/codex-cli/bin/codex",
                    "\(base)/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                    "\(base)/codex"
                ]
            }
        }
        paths += [
            "\(home)/.local/bin/codex", "\(home)/.codex/packages/standalone/current/bin/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex"
        ]
        for dir in (env["PATH"] ?? "").split(separator: ":") where dir.hasPrefix("/") {
            paths.append("\(dir)/codex")
        }
        return paths.first { fm.isExecutableFile(atPath: $0) }
    }

    private static func query(_ executable: String) -> QuotaParseResult {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["app-server"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = AgyUsageClient.enrichedEnvironment()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let writer = input.fileHandleForWriting
        // A CLI exiting during initialization must not terminate the widget via SIGPIPE.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
        } catch {
            return .fail("无法启动 Codex，请检查安装路径")
        }
        defer {
            try? writer.close()
            try? output.fileHandleForReading.close()
            // Give the server a chance to shut down on EOF before stopping it.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                guard process.isRunning else { return }
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }

        func send(_ line: String) throws {
            try writer.write(contentsOf: Data((line + "\n").utf8))
        }
        var replies = CodexReplyReader(output: output.fileHandleForReading)
        do {
            try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quota_widget","title":"Antigravity Quota Widget","version":"1.0.0"}}}"#)
            _ = try replies.result(id: 1)
            try send(#"{"method":"initialized","params":{}}"#)
            try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
            return CodexQuotaParser.parse(result: try replies.result(id: 2))
        } catch CodexReplyReader.Failure.timeout {
            return .fail("Codex 查询超时，请检查网络连接")
        } catch {
            return .fail("Codex 查询失败，请检查网络并使用 ChatGPT 登录 Codex")
        }
    }
}

/// Both requests share one deadline. Keep partial JSON lines between reads and
/// ignore unrelated notifications. Neither raw output nor RPC errors reach the UI.
struct CodexReplyReader {
    enum Failure: Error { case timeout, invalidReply }

    let output: FileHandle
    private let deadline: DispatchTime
    private var buffer = Data()

    init(output: FileHandle, deadline: DispatchTime = .now() + .seconds(20)) {
        self.output = output
        self.deadline = deadline
    }

    mutating func result(id: Int) throws -> [String: Any] {
        var fd = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer.prefix(upTo: newline)
                buffer.removeSubrange(...newline)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      message["method"] == nil, message["id"] as? Int == id else { continue }
                guard let result = message["result"] as? [String: Any] else { throw Failure.invalidReply }
                return result
            }

            let now = DispatchTime.now()
            guard now < deadline else { throw Failure.timeout }
            let milliseconds = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
            let ready = poll(&fd, 1, Int32(milliseconds + 1))
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 { throw Failure.timeout }
            guard ready > 0 else { throw Failure.invalidReply }
            // FileHandle.read(upToCount:) can wait for a full buffer or EOF on macOS.
            // The server keeps stdout open while waiting for our next request.
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd.fd, $0.baseAddress, $0.count) }
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count > 0, buffer.count + count <= 1_048_576 else { throw Failure.invalidReply }
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }
}
