import Foundation

public actor AgyUsageClient {
    private static let defaultTimeoutSeconds: TimeInterval = 25.0
    private var isFetching = false
    private let mockPayloadOverride: String?

    public init(mockPayloadOverride: String? = nil) {
        self.mockPayloadOverride = mockPayloadOverride
    }

    public func fetch() async -> QuotaParseResult? {
        if isFetching {
            return nil
        }
        isFetching = true
        defer { isFetching = false }

        if let mockPayloadOverride {
            return QuotaParser.parse(mockPayloadOverride, fetchedAtUtc: Date())
        }

        guard let agyPath = Self.resolveAgyExecutable() else {
            return .fail("未找到 agy 命令，请确认已安装 Antigravity CLI 并执行 agy login")
        }

        return await runAgyUsage(executablePath: agyPath, timeout: Self.defaultTimeoutSeconds)
    }

    public static func resolveAgyExecutable() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment

        if let override = env["ANTIGRAVITY_AGY_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           fm.isExecutableFile(atPath: override) {
            return override
        }

        let home = fm.homeDirectoryForCurrentUser.path
        let wellKnownCandidates = [
            "\(home)/.local/bin/agy",
            "\(home)/.gemini/antigravity/bin/agy",
            "\(home)/Library/Application Support/Antigravity/bin/agy",
            "\(home)/Library/Application Support/agy/bin/agy",
            "\(home)/.agy/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]

        for candidate in wellKnownCandidates {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent("agy").path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        // GUI apps launched from Finder have a minimal PATH; query login zsh as a fallback.
        if let shellResolved = resolveViaLoginShell(), fm.isExecutableFile(atPath: shellResolved) {
            return shellResolved
        }

        return nil
    }

    public static func enrichedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "\(home)/.local/bin",
            "\(home)/.gemini/antigravity/bin",
            "\(home)/Library/Application Support/Antigravity/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        let existing = (env["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        var merged: [String] = []
        var seen = Set<String>()
        for entry in existing + extraPaths {
            if !entry.isEmpty && !seen.contains(entry) {
                seen.insert(entry)
                merged.append(entry)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    private static func resolveViaLoginShell() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "command -v agy 2>/dev/null || true"]
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(3.0)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !output.isEmpty,
              output.hasPrefix("/") else {
            return nil
        }
        return output
    }

    private func runAgyUsage(executablePath: String, timeout: TimeInterval) async -> QuotaParseResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = ["usage", "--json"]
                process.environment = Self.enrichedEnvironment()

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                let state = ProcessCompletionState()

                let stdoutDataBox = DataBox()
                let stderrDataBox = DataBox()
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stdoutDataBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrDataBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                let timeoutTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timeoutTimer.schedule(deadline: .now() + timeout)
                timeoutTimer.setEventHandler {
                    let alreadyDone = state.markTimedOutIfNotCompleted()
                    if !alreadyDone && process.isRunning {
                        process.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                }

                process.terminationHandler = { proc in
                    timeoutTimer.cancel()
                    readGroup.wait()

                    guard let timedOut = state.completeIfFirst() else {
                        return
                    }

                    if timedOut {
                        continuation.resume(returning: .fail("查询超时，请检查网络连接"))
                        return
                    }

                    let stdout = String(data: stdoutDataBox.get(), encoding: .utf8) ?? ""
                    let stderr = String(data: stderrDataBox.get(), encoding: .utf8) ?? ""
                    let parsed = QuotaParser.parse(stdout, fetchedAtUtc: Date())
                    if parsed.success {
                        continuation.resume(returning: parsed)
                        return
                    }

                    if proc.terminationStatus != 0 {
                        let cleanStderr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanStdout = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                        var detail = !cleanStderr.isEmpty
                            ? cleanStderr
                            : (!cleanStdout.isEmpty ? cleanStdout : "退出码 \(proc.terminationStatus)")
                        if detail.count > 140 {
                            detail = String(detail.prefix(140)) + "..."
                        }
                        continuation.resume(returning: .fail("agy 执行失败：\(detail)"))
                        return
                    }

                    continuation.resume(returning: parsed)
                }

                do {
                    try process.run()
                    timeoutTimer.resume()
                } catch {
                    timeoutTimer.cancel()
                    try? stdoutPipe.fileHandleForReading.close()
                    try? stderrPipe.fileHandleForReading.close()
                    if state.completeIfFirst() != nil {
                        continuation.resume(returning: .fail("未找到或无法执行 agy：\(error.localizedDescription)"))
                    }
                }
            }
        }
    }
}

private final class ProcessCompletionState: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false
    private var didTimeout = false

    func markTimedOutIfNotCompleted() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if !didResume {
            didTimeout = true
        }
        return didResume
    }

    func completeIfFirst() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        if didResume {
            return nil
        }
        didResume = true
        return didTimeout
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        let copy = data
        lock.unlock()
        return copy
    }
}
