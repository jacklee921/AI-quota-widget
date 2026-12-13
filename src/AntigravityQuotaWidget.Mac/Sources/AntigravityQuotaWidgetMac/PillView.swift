import AppKit
import AntigravityQuotaCore

final class PillView: NSView {
    var onMouseEnteredPill: (() -> Void)?
    var onMouseDownPill: ((NSEvent) -> Void)?
    var onMouseDraggedPill: ((NSEvent) -> Void)?
    var onMouseUpPill: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    private let backgroundLayer = CALayer()
    private let dotView = NSView()
    private let fiveHourTitleLabel = NSTextField(labelWithString: "5h")
    private let fiveHourValueLabel = NSTextField(labelWithString: "--%")
    private let separatorLabel = NSTextField(labelWithString: "·")
    private let weeklyTitleLabel = NSTextField(labelWithString: "周")
    private let weeklyValueLabel = NSTextField(labelWithString: "--%")
    private let chevronLabel = NSTextField(labelWithString: "▾")

    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        wantsLayer = true
        layer?.masksToBounds = false

        backgroundLayer.backgroundColor = Theme.pillBackground.cgColor
        backgroundLayer.borderColor = Theme.outerBorder.cgColor
        backgroundLayer.borderWidth = 1.0
        backgroundLayer.cornerRadius = Theme.pillCornerRadius
        backgroundLayer.shadowColor = NSColor.black.cgColor
        backgroundLayer.shadowOpacity = 0.45
        backgroundLayer.shadowOffset = CGSize(width: 0, height: -2)
        backgroundLayer.shadowRadius = 8.0
        layer?.addSublayer(backgroundLayer)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4.0
        dotView.layer?.backgroundColor = Theme.muted.cgColor
        dotView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dotView.widthAnchor.constraint(equalToConstant: 8),
            dotView.heightAnchor.constraint(equalToConstant: 8)
        ])

        fiveHourTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        fiveHourTitleLabel.textColor = Theme.textSubtle

        fiveHourValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .semibold)
        fiveHourValueLabel.textColor = Theme.textPillValue

        separatorLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        separatorLabel.textColor = Theme.separatorDot

        weeklyTitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        weeklyTitleLabel.textColor = Theme.textSubtle

        weeklyValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .semibold)
        weeklyValueLabel.textColor = Theme.textPillValue

        chevronLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        chevronLabel.textColor = Theme.textDim

        let stack = NSStackView(views: [
            dotView,
            fiveHourTitleLabel,
            fiveHourValueLabel,
            separatorLabel,
            weeklyTitleLabel,
            weeklyValueLabel,
            chevronLabel
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.setCustomSpacing(7, after: dotView)
        stack.setCustomSpacing(4, after: fiveHourTitleLabel)
        stack.setCustomSpacing(7, after: fiveHourValueLabel)
        stack.setCustomSpacing(7, after: separatorLabel)
        stack.setCustomSpacing(4, after: weeklyTitleLabel)
        stack.setCustomSpacing(7, after: weeklyValueLabel)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: Theme.pillHeight)
        ])
    }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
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
        bounds.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEnteredPill?()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDownPill?(event)

        guard let window else { return }
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { trackedEvent, stop in
            guard let trackedEvent else { return }
            switch trackedEvent.type {
            case .leftMouseDragged:
                self.onMouseDraggedPill?(trackedEvent)
            case .leftMouseUp:
                self.onMouseUpPill?(trackedEvent)
                stop.pointee = true
            default:
                break
            }
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?(event)
    }

    func preferredSize() -> NSSize {
        layoutSubtreeIfNeeded()
        let fitting = fittingSize
        return NSSize(width: max(ceil(fitting.width), 164), height: Theme.pillHeight)
    }

    func update(fiveHour: QuotaBucket?, weekly: QuotaBucket?, overallHealth: QuotaHealthLevel) {
        if let fiveHour {
            fiveHourValueLabel.stringValue = "\(fiveHour.remainingPercent)%"
            fiveHourValueLabel.textColor = Theme.healthColor(fiveHour.healthLevel)
        } else {
            fiveHourValueLabel.stringValue = "--%"
            fiveHourValueLabel.textColor = Theme.muted
        }

        if let weekly {
            weeklyValueLabel.stringValue = "\(weekly.remainingPercent)%"
            weeklyValueLabel.textColor = Theme.healthColor(weekly.healthLevel)
        } else {
            weeklyValueLabel.stringValue = "--%"
            weeklyValueLabel.textColor = Theme.muted
        }

        dotView.layer?.backgroundColor = Theme.healthColor(overallHealth).cgColor
    }

    func setStatusDotColor(_ color: NSColor) {
        dotView.layer?.backgroundColor = color.cgColor
    }

    func setChevron(isRefreshing: Bool, isExpanded: Bool) {
        if isRefreshing {
            chevronLabel.stringValue = "…"
        } else {
            chevronLabel.stringValue = isExpanded ? "▴" : "▾"
        }
    }
}
