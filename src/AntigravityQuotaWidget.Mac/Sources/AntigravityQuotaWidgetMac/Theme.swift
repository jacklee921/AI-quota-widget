import AppKit
import AntigravityQuotaCore

enum Theme {
    static let shadowMargin: CGFloat = 14.0
    static let cardGap: CGFloat = 8.0
    static let pillHeight: CGFloat = 36.0
    static let pillCornerRadius: CGFloat = 18.0
    static let cardWidth: CGFloat = 340.0
    static let cardCornerRadius: CGFloat = 14.0
    static let dragThreshold: CGFloat = 4.0

    static let pillBackground = NSColor(srgbRed: 20/255, green: 24/255, blue: 34/255, alpha: 0.92)
    static let cardBackground = NSColor(srgbRed: 19/255, green: 23/255, blue: 34/255, alpha: 0.95)
    static let outerBorder = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18)

    static let good = NSColor(srgbRed: 52/255, green: 211/255, blue: 153/255, alpha: 1.0)
    static let warning = NSColor(srgbRed: 251/255, green: 191/255, blue: 36/255, alpha: 1.0)
    static let critical = NSColor(srgbRed: 248/255, green: 113/255, blue: 113/255, alpha: 1.0)
    static let muted = NSColor(srgbRed: 148/255, green: 163/255, blue: 184/255, alpha: 1.0)

    static let textPrimary = NSColor(srgbRed: 248/255, green: 250/255, blue: 252/255, alpha: 1.0)
    static let textBucketTitle = NSColor(srgbRed: 241/255, green: 245/255, blue: 249/255, alpha: 1.0)
    static let textPillValue = NSColor(srgbRed: 226/255, green: 232/255, blue: 240/255, alpha: 1.0)
    static let textSubtle = NSColor(srgbRed: 148/255, green: 163/255, blue: 184/255, alpha: 1.0)
    static let textDim = NSColor(srgbRed: 100/255, green: 116/255, blue: 139/255, alpha: 1.0)
    static let separatorDot = NSColor(srgbRed: 71/255, green: 85/255, blue: 105/255, alpha: 1.0)

    static let groupCardBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.07)
    static let groupCardBorder = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10)
    static let trackBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.13)
    static let loadingBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06)

    static let iconHoverBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.15)
    static let iconPressedBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24)
    static let pinActiveBackground = NSColor(srgbRed: 52/255, green: 211/255, blue: 153/255, alpha: 0.22)

    static let errorBackground = NSColor(srgbRed: 248/255, green: 113/255, blue: 113/255, alpha: 0.14)
    static let errorBorder = NSColor(srgbRed: 248/255, green: 113/255, blue: 113/255, alpha: 0.30)
    static let errorText = NSColor(srgbRed: 252/255, green: 165/255, blue: 165/255, alpha: 1.0)
    static let errorButtonBackground = NSColor(srgbRed: 248/255, green: 113/255, blue: 113/255, alpha: 0.24)

    static func healthColor(_ level: QuotaHealthLevel) -> NSColor {
        switch level {
        case .good: return good
        case .warning: return warning
        case .critical: return critical
        case .unknown: return muted
        }
    }
}
