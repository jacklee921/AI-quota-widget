import AppKit
import Foundation

private func sampleMockPayload() -> String {
    let now = Date()
    let formatter = ISO8601DateFormatter()
    func reset(inHours hours: Double) -> String {
        formatter.string(from: now.addingTimeInterval(hours * 3_600))
    }
    return """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"window":"5h","remaining_fraction":0.80,"reset_time":"\(reset(inHours: 3.5))"},
        {"window":"weekly","remaining_fraction":0.58,"reset_time":"\(reset(inHours: 91))"}
      ]},
      {"name":"Claude and GPT models","buckets":[
        {"window":"5h","remaining_fraction":0.42,"reset_time":"\(reset(inHours: 2.25))"},
        {"window":"weekly","remaining_fraction":0.91,"reset_time":"\(reset(inHours: 132))"}
      ]}
    ]}}}
    """
}

var mockPayload: String?
let args = CommandLine.arguments
if args.contains("--mock") || ProcessInfo.processInfo.environment["ANTIGRAVITY_MOCK"] == "1" {
    mockPayload = sampleMockPayload()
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
