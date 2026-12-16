import Foundation

public struct WidgetSettings: Codable, Sendable, Equatable {
    public var pillLeft: Double?
    public var pillTop: Double?
    public var alwaysOnTop: Bool
    public var opacity: Double
    public var refreshIntervalSeconds: Int

    public init(
        pillLeft: Double? = nil,
        pillTop: Double? = nil,
        alwaysOnTop: Bool = true,
        opacity: Double = 0.85,
        refreshIntervalSeconds: Int = 120
    ) {
        self.pillLeft = pillLeft
        self.pillTop = pillTop
        self.alwaysOnTop = alwaysOnTop
        self.opacity = opacity
        self.refreshIntervalSeconds = refreshIntervalSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pillLeft = try container.decodeIfPresent(Double.self, forKey: .pillLeft)
        pillTop = try container.decodeIfPresent(Double.self, forKey: .pillTop)
        alwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? true
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.85
        refreshIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 120
    }
}

public enum SettingsStore {
    public static let appName = "AntigravityQuotaWidget"
    public static let launchAgentLabel = "com.antigravity.quota-widget"

    public static var settingsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(appName, isDirectory: true)
    }

    public static var settingsFileURL: URL {
        settingsDirectory.appendingPathComponent("settings.json", isDirectory: false)
    }

    public static var lockFileURL: URL {
        settingsDirectory.appendingPathComponent(".instance.lock", isDirectory: false)
    }

    public static var launchAgentPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(launchAgentLabel).plist", isDirectory: false)
    }

    public static func load() -> WidgetSettings {
        do {
            guard FileManager.default.fileExists(atPath: settingsFileURL.path) else {
                return WidgetSettings()
            }
            let data = try Data(contentsOf: settingsFileURL)
            var settings = try JSONDecoder().decode(WidgetSettings.self, from: data)
            settings.opacity = QuotaParser.clamp(settings.opacity, min: 0.5, max: 1.0)
            if ![60, 120, 300].contains(settings.refreshIntervalSeconds) {
                settings.refreshIntervalSeconds = 120
            }
            return settings
        } catch {
            return WidgetSettings()
        }
    }

    public static func save(_ settings: WidgetSettings) {
        do {
            try FileManager.default.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: settingsFileURL, options: .atomic)
        } catch {
            // Non-fatal: ignore storage errors.
        }
    }

    public static func isAutoStartEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentPlistURL.path)
    }

    public static func updateLegacyAutoStartPath() {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let executablePath = Bundle.main.executablePath,
              URL(fileURLWithPath: executablePath).lastPathComponent == "AI-quota-widget" else { return }

        do {
            let url = launchAgentPlistURL
            let data = try Data(contentsOf: url)
            guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["Label"] as? String == launchAgentLabel,
                  var arguments = plist["ProgramArguments"] as? [String],
                  let legacyPath = arguments.first,
                  URL(fileURLWithPath: legacyPath).lastPathComponent == appName else { return }

            arguments[0] = executablePath
            plist["ProgramArguments"] = arguments
            let updated = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try updated.write(to: url, options: .atomic)
        } catch {
            // The existing entry can still be updated through the menu bar.
        }
    }

    @discardableResult
    public static func setAutoStart(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        let plistURL = launchAgentPlistURL

        if !enabled {
            do {
                if fm.fileExists(atPath: plistURL.path) {
                    try fm.removeItem(at: plistURL)
                }
                return true
            } catch {
                return false
            }
        }

        guard let executablePath = Bundle.main.executablePath, !executablePath.isEmpty else {
            return false
        }

        let launchAgentsDir = plistURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [executablePath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
