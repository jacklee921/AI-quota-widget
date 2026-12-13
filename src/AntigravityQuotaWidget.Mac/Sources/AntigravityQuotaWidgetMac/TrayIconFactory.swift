import AppKit
import AntigravityQuotaCore

enum TrayIconFactory {
    static func createStatusIcon(for health: QuotaHealthLevel) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let accent = Theme.healthColor(health)
        let bg = NSColor(srgbRed: 20/255, green: 24/255, blue: 34/255, alpha: 0.96)

        let image = NSImage(size: size, flipped: false) { rect in
            let outerRect = rect.insetBy(dx: 1.0, dy: 1.0)
            let bgPath = NSBezierPath(ovalIn: outerRect)
            bg.setFill()
            bgPath.fill()

            let ringRect = rect.insetBy(dx: 2.2, dy: 2.2)
            let ringPath = NSBezierPath(ovalIn: ringRect)
            ringPath.lineWidth = 1.8
            accent.setStroke()
            ringPath.stroke()

            let coreRect = rect.insetBy(dx: 5.5, dy: 5.5)
            let corePath = NSBezierPath(ovalIn: coreRect)
            accent.setFill()
            corePath.fill()

            return true
        }
        image.isTemplate = false
        return image
    }
}
