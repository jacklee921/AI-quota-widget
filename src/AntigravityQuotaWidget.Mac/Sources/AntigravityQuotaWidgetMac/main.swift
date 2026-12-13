import AppKit
import Foundation

private let sampleMockPayload = """
{"conversation_id":"","status":"SUCCESS","command":{"name":"usage","data":{"description":"Mock sample payload for local preview","groups":[{"name":"Gemini Models","description":"Gemini model family","buckets":[{"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"Resets every 5 hours","window":"5h","remaining_fraction":0.80,"reset_time":"2026-12-14T05:30:00Z"},{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"Resets weekly","window":"weekly","remaining_fraction":0.58,"reset_time":"2026-12-18T12:00:00Z"}]},{"name":"Claude and GPT models","description":"Third-party model family","buckets":[{"id":"3p-5h","name":"Five Hour Limit Remaining","description":"Resets every 5 hours","window":"5h","remaining_fraction":0.42,"reset_time":"2026-12-14T04:15:00Z"},{"id":"3p-weekly","name":"Weekly Limit Remaining","description":"Resets weekly","window":"weekly","remaining_fraction":0.91,"reset_time":"2026-12-20T08:00:00Z"}]}]}}}
"""

var mockPayload: String?
let args = CommandLine.arguments
if args.contains("--mock") || ProcessInfo.processInfo.environment["ANTIGRAVITY_MOCK"] == "1" {
    mockPayload = sampleMockPayload
} else if let idx = args.firstIndex(of: "--mock-json"), idx + 1 < args.count {
    let path = args[idx + 1]
    mockPayload = try? String(contentsOfFile: path, encoding: .utf8)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate(mockPayload: mockPayload)
    app.delegate = delegate
    app.run()
}
