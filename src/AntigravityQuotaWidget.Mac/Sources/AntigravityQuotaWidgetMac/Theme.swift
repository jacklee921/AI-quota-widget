import AppKit
import AntigravityQuotaCore

enum Theme {
    static let shadowMargin: CGFloat = 14
    static let cardGap: CGFloat = 8
    static let pillWidth: CGFloat = 260
    static let pillHeight: CGFloat = 66
    static let pillCornerRadius: CGFloat = 15
    static let cardWidth: CGFloat = 360
    static let cardCornerRadius: CGFloat = 16
    static let dragThreshold: CGFloat = 4

    private static func rgb(_ value: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(value >> 16) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    static let pillHighlight = rgb(0x192B40)
    static let cardBackground = rgb(0x101827)
    static let outerBorder = NSColor(white: 1, alpha: 0.18)
    static let rule = NSColor(white: 1, alpha: 0.12)
    static let good = rgb(0x57E5BD)
    static let warning = rgb(0xFFC66B)
    static let critical = rgb(0xFF788C)
    static let muted = rgb(0x90A2BA)
    static let sky = rgb(0x71D6FF)
    static let textPrimary = rgb(0xF3F7FF)
    static let textSubtle = rgb(0xB0C2D9)

    static let groupCardBackground = NSColor(white: 1, alpha: 0.044)
    static let trackBackground = NSColor(white: 1, alpha: 0.12)
    static let iconHoverBackground = NSColor(white: 1, alpha: 0.15)
    static let pinActiveBackground = good.withAlphaComponent(0.16)
    static let errorText = rgb(0xFFADBA)

    static func healthColor(_ level: QuotaHealthLevel) -> NSColor {
        switch level {
        case .good: return good
        case .warning: return warning
        case .critical: return critical
        case .unknown: return muted
        }
    }

    @MainActor
    static func mark(for provider: QuotaFeed.Provider) -> NSImageView {
        let name = provider == .antigravity ? "sparkle" : "hexagon"
        let image = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image.contentTintColor = provider == .antigravity ? sky : good
        image.imageScaling = .scaleProportionallyUpOrDown
        return image
    }

    @MainActor
    static func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                      color: NSColor = textSubtle, digits: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = digits ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
                            : .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        return label
    }
}
