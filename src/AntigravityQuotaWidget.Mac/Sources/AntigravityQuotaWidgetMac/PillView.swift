import AppKit
import AntigravityQuotaCore

private final class QuotaSummaryRow: NSView {
    private let icon: NSImageView
    private let title = Theme.label("", size: 12.5, weight: .semibold, color: Theme.textPrimary)
    private let fiveTitle = Theme.label("5h", size: 11.5, weight: .medium)
    private let weekTitle = Theme.label("Week", size: 11.5, weight: .medium)
    private let fiveValue = Theme.label("—", size: 13.5, weight: .semibold, digits: true)
    private let weekValue = Theme.label("—", size: 13.5, weight: .semibold, digits: true)
    private let divider = CALayer()

    init(_ provider: QuotaFeed.Provider) {
        icon = Theme.mark(for: provider)
        super.init(frame: .zero)
        wantsLayer = true
        title.stringValue = provider == .antigravity ? "Gemini" : "GPT"
        fiveTitle.lineBreakMode = .byClipping
        weekTitle.lineBreakMode = .byClipping
        fiveValue.alignment = .right
        weekValue.alignment = .right
        for view in [icon, title, fiveTitle, fiveValue, weekTitle, weekValue] as [NSView] {
            addSubview(view)
        }
        divider.backgroundColor = Theme.rule.cgColor
        layer?.addSublayer(divider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        // Keep both rows aligned even when a percentage changes from one to three digits.
        func place(_ label: NSTextField, x: CGFloat, width: CGFloat) {
            let height = ceil(label.intrinsicContentSize.height)
            label.frame = NSRect(x: x, y: floor(bounds.midY - height / 2), width: width, height: height)
        }
        let fiveTitleWidth = ceil(fiveTitle.intrinsicContentSize.width) + 2
        let weekTitleWidth = ceil(weekTitle.intrinsicContentSize.width) + 2
        let valueWidth: CGFloat = 44
        let inset: CGFloat = 11
        let labelGap: CGFloat = 4
        let dividerGap: CGFloat = 7
        let weekValueX = bounds.width - inset - valueWidth
        let weekTitleX = weekValueX - labelGap - weekTitleWidth
        let dividerX = weekTitleX - dividerGap - 1
        let fiveValueX = dividerX - dividerGap - valueWidth
        let fiveTitleX = fiveValueX - labelGap - fiveTitleWidth
        let titleX: CGFloat = 32

        icon.frame = NSRect(x: inset, y: bounds.midY - 8, width: 16, height: 16)
        place(title, x: titleX, width: fiveTitleX - titleX - 5)
        place(fiveTitle, x: fiveTitleX, width: fiveTitleWidth)
        place(fiveValue, x: fiveValueX, width: valueWidth)
        divider.frame = NSRect(x: dividerX, y: bounds.midY - 7, width: 1, height: 14)
        place(weekTitle, x: weekTitleX, width: weekTitleWidth)
        place(weekValue, x: weekValueX, width: valueWidth)
    }

    func update(_ feed: QuotaFeed) {
        title.textColor = feed.error == nil ? Theme.textPrimary : Theme.warning
        for (label, bucket) in [(fiveValue, feed.fiveHour), (weekValue, feed.weekly)] {
            label.stringValue = bucket.map { "\($0.remainingPercent)%" } ?? "—"
            label.textColor = feed.error == nil ? Theme.healthColor(bucket?.healthLevel ?? .unknown) : Theme.muted
        }
        needsLayout = true
    }
}

final class PillView: NSView {
    var onMouseEnteredPill: (() -> Void)?
    var onMouseDownPill: ((NSEvent) -> Void)?
    var onMouseDraggedPill: ((NSEvent) -> Void)?
    var onMouseUpPill: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    private let background = CAGradientLayer()
    private let separator = CALayer()
    private let antigravityRow = QuotaSummaryRow(.antigravity)
    private let codexRow = QuotaSummaryRow(.codex)
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        background.colors = [Theme.pillHighlight.cgColor, Theme.cardBackground.cgColor]
        background.startPoint = CGPoint(x: 0, y: 1)
        background.endPoint = CGPoint(x: 0.85, y: 0)
        background.borderColor = Theme.outerBorder.cgColor
        background.borderWidth = 1
        background.cornerRadius = Theme.pillCornerRadius
        background.shadowColor = NSColor.black.cgColor
        background.shadowOpacity = 0.38
        background.shadowOffset = CGSize(width: 0, height: -3)
        background.shadowRadius = 8
        layer?.addSublayer(background)

        separator.backgroundColor = Theme.rule.cgColor
        layer?.addSublayer(separator)
        addSubview(antigravityRow)
        addSubview(codexRow)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        background.frame = bounds
        separator.frame = NSRect(x: 13, y: bounds.midY, width: bounds.width - 26, height: 1)
        antigravityRow.frame = NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 30)
        codexRow.frame = NSRect(x: 0, y: 3, width: bounds.width, height: 30)
    }

    func preferredSize() -> NSSize {
        NSSize(width: Theme.pillWidth, height: Theme.pillHeight)
    }

    func update(antigravity: QuotaFeed, codex: QuotaFeed) {
        antigravityRow.update(antigravity)
        codexRow.update(codex)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea, existing.rect == bounds {
            return
        }
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEnteredPill?()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDownPill?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseDraggedPill?(event)
    }

    override func mouseUp(with event: NSEvent) {
        onMouseUpPill?(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?(event)
    }
}
