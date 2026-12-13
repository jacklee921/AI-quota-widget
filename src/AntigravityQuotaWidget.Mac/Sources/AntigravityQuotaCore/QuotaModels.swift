import Foundation

public enum QuotaHealthLevel: String, Sendable, Equatable {
    case unknown
    case good
    case warning
    case critical
}

public struct QuotaBucket: Sendable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let window: String
    public let remainingFraction: Double
    public let resetTimeUtc: Date?

    public init(
        id: String = "",
        name: String = "",
        description: String = "",
        window: String = "",
        remainingFraction: Double,
        resetTimeUtc: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.window = window
        self.remainingFraction = QuotaParser.clamp(remainingFraction, min: 0.0, max: 1.0)
        self.resetTimeUtc = resetTimeUtc
    }

    public var remainingPercent: Int {
        let clamped = QuotaParser.clamp(remainingFraction, min: 0.0, max: 1.0)
        return Int((clamped * 100.0).rounded(.toNearestOrAwayFromZero))
    }

    public var healthLevel: QuotaHealthLevel {
        QuotaParser.getHealthLevel(remainingFraction)
    }

    public var displayLabel: String {
        switch window.lowercased() {
        case "5h":
            return "5 小时额度"
        case "weekly":
            return "周额度"
        default:
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? window : name
        }
    }
}

public struct QuotaGroup: Sendable, Equatable {
    public let name: String
    public let description: String
    public let buckets: [QuotaBucket]

    public init(name: String, description: String = "", buckets: [QuotaBucket] = []) {
        self.name = name
        self.description = description
        self.buckets = buckets
    }

    public func findBucket(window: String) -> QuotaBucket? {
        buckets.first { $0.window.caseInsensitiveCompare(window) == .orderedSame }
    }
}

public struct QuotaSnapshot: Sendable, Equatable {
    public let fetchedAtUtc: Date
    public let description: String
    public let groups: [QuotaGroup]

    public init(fetchedAtUtc: Date, description: String = "", groups: [QuotaGroup]) {
        self.fetchedAtUtc = fetchedAtUtc
        self.description = description
        self.groups = groups
    }

    public func getGeminiGroup() -> QuotaGroup? {
        groups.first { $0.name.range(of: "gemini", options: .caseInsensitive) != nil } ?? groups.first
    }

    public var geminiFiveHour: QuotaBucket? {
        getGeminiGroup()?.findBucket(window: "5h")
    }

    public var geminiWeekly: QuotaBucket? {
        getGeminiGroup()?.findBucket(window: "weekly")
    }

    public var overallGeminiHealth: QuotaHealthLevel {
        let fiveH = geminiFiveHour
        let weekly = geminiWeekly
        if fiveH == nil && weekly == nil {
            return .unknown
        }

        var minFraction = 1.0
        if let fiveH {
            minFraction = min(minFraction, fiveH.remainingFraction)
        }
        if let weekly {
            minFraction = min(minFraction, weekly.remainingFraction)
        }
        return QuotaParser.getHealthLevel(minFraction)
    }
}

public struct QuotaParseResult: Sendable, Equatable {
    public let success: Bool
    public let snapshot: QuotaSnapshot?
    public let errorMessage: String?

    public static func ok(_ snapshot: QuotaSnapshot) -> QuotaParseResult {
        QuotaParseResult(success: true, snapshot: snapshot, errorMessage: nil)
    }

    public static func fail(_ error: String) -> QuotaParseResult {
        QuotaParseResult(success: false, snapshot: nil, errorMessage: error)
    }
}
