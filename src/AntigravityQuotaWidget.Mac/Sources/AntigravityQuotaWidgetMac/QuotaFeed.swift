import Foundation
import AntigravityQuotaCore

/// A refresh of either provider can complete (or fail) without blocking the other.
@MainActor
final class QuotaFeed {
    enum Provider { case antigravity, codex }

    let provider: Provider
    private(set) var snapshot: QuotaSnapshot?
    private(set) var error: String?
    private(set) var isRefreshing = false

    init(_ provider: Provider) {
        self.provider = provider
    }

    func beginRefresh() {
        isRefreshing = true
    }

    func finishRefresh(_ result: QuotaParseResult?) {
        isRefreshing = false
        guard let result else { return }
        if result.success, let snapshot = result.snapshot {
            self.snapshot = snapshot
            error = nil
        } else {
            error = result.errorMessage ?? "获取额度失败"
        }
    }

    var mainGroup: QuotaGroup? {
        switch provider {
        case .antigravity: return snapshot?.getGeminiGroup()
        case .codex: return snapshot?.groups.first
        }
    }

    var title: String {
        switch provider {
        case .antigravity: return "Antigravity"
        case .codex: return mainGroup?.name ?? "ChatGPT · Codex"
        }
    }

    var shortTitle: String {
        title.replacingOccurrences(of: " · Codex", with: "")
    }

    var fiveHour: QuotaBucket? { mainGroup?.findBucket(window: "5h") }
    var weekly: QuotaBucket? { mainGroup?.findBucket(window: "weekly") }

    var menuSummary: String {
        let five = fiveHour.map { "\($0.remainingPercent)%" } ?? "—"
        let week = weekly.map { "\($0.remainingPercent)%" } ?? "—"
        let suffix = error == nil ? "" : (snapshot == nil ? " · 获取失败" : " · 上次数据")
        return "\(shortTitle)   5h \(five)   Week \(week)\(suffix)"
    }
}
