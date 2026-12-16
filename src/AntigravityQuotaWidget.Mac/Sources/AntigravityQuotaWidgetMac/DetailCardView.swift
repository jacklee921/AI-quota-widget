import AppKit
import AntigravityQuotaCore

final class HoverIconButton: NSButton {
    var onAction: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var isToggledActive = false {
        didSet { updateAppearance() }
    }

    init(symbolName: String?, fallbackText: String, tooltip: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        title = ""
        toolTip = tooltip
        wantsLayer = true
        layer?.cornerRadius = 6

        if let symbolName,
           let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            image = img.withSymbolConfiguration(config)
            imagePosition = .imageOnly
            contentTintColor = NSColor(srgbRed: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        } else {
            title = fallbackText
            font = NSFont.systemFont(ofSize: 12, weight: .medium)
            contentTintColor = NSColor(srgbRed: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        }

        target = self
        action = #selector(handleClick)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleClick() {
        onAction?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    func updateSymbol(_ symbolName: String, fallbackText: String) {
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip) {
            let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            image = img.withSymbolConfiguration(config)
            title = ""
        } else {
            image = nil
            title = fallbackText
        }
    }

    private func updateAppearance() {
        if isHovered && isEnabled {
            layer?.backgroundColor = Theme.iconHoverBackground.cgColor
            contentTintColor = .white
        } else if isToggledActive {
            layer?.backgroundColor = Theme.pinActiveBackground.cgColor
            contentTintColor = Theme.good
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = NSColor(srgbRed: 203/255, green: 213/255, blue: 225/255, alpha: 1.0)
        }
    }
}

private final class QuotaDocument: NSView {
    override var isFlipped: Bool { true }
}

final class DetailCardView: NSView {
    var onRefresh: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onClose: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var isMock = false

    private let backgroundLayer = CALayer()
    private let cadence = Theme.label("", size: 10.5, color: Theme.muted)
    private let refreshButton = HoverIconButton(symbolName: "arrow.clockwise", fallbackText: "↻", tooltip: "立即刷新")
    private let pinButton = HoverIconButton(symbolName: "pin", fallbackText: "📌", tooltip: "固定展开")
    private let closeButton = HoverIconButton(symbolName: "xmark", fallbackText: "✕", tooltip: "收起")

    private let scroll = NSScrollView()
    private let document = QuotaDocument()
    private let groups = NSStackView()
    private let sideInset: CGFloat = 14
    private let headerHeight: CGFloat = 44
    private let bottomInset: CGFloat = 14

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        backgroundLayer.backgroundColor = Theme.cardBackground.cgColor
        backgroundLayer.borderColor = Theme.outerBorder.cgColor
        backgroundLayer.borderWidth = 1
        backgroundLayer.cornerRadius = Theme.cardCornerRadius
        backgroundLayer.shadowColor = NSColor.black.cgColor
        backgroundLayer.shadowOpacity = 0.42
        backgroundLayer.shadowOffset = CGSize(width: 0, height: -4)
        backgroundLayer.shadowRadius = 10
        layer?.addSublayer(backgroundLayer)

        refreshButton.onAction = { [weak self] in self?.onRefresh?() }
        pinButton.onAction = { [weak self] in self?.onTogglePin?() }
        closeButton.onAction = { [weak self] in self?.onClose?() }

        let title = Theme.label("额度详情", size: 14, weight: .semibold, color: Theme.textPrimary)
        let header = row([title, cadence, NSView(), refreshButton, pinButton, closeButton], spacing: 3)
        header.setCustomSpacing(9, after: title)
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        groups.orientation = .vertical
        groups.alignment = .leading
        groups.spacing = 10
        groups.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(groups)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: sideInset),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -sideInset),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: headerHeight),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottomInset),
            groups.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            groups.topAnchor.constraint(equalTo: document.topAnchor),
            groups.widthAnchor.constraint(equalToConstant: Theme.cardWidth - sideInset * 2)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?(event)
    }

    func setPinned(_ pinned: Bool) {
        pinButton.isToggledActive = pinned
        pinButton.toolTip = pinned ? "取消固定（移出自动收起）" : "固定展开"
        pinButton.updateSymbol(pinned ? "pin.fill" : "pin", fallbackText: "📌")
    }

    func scrollToTop() {
        document.scroll(.zero)
    }

    func render(antigravity: QuotaFeed, codex: QuotaFeed, refreshIntervalSeconds: Int) {
        let refreshing = antigravity.isRefreshing || codex.isRefreshing
        refreshButton.isEnabled = !refreshing
        refreshButton.alphaValue = refreshing ? 0.45 : 1
        cadence.stringValue = isMock ? "示例数据" : (refreshing ? "刷新中…" : "每 \(refreshIntervalSeconds / 60) 分钟刷新")
        for view in groups.arrangedSubviews {
            groups.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let now = Date()
        for feed in [antigravity, codex] {
            let card = sourceCard(feed, now: now)
            groups.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: groups.widthAnchor).isActive = true
        }
        document.setFrameSize(NSSize(width: Theme.cardWidth - sideInset * 2, height: ceil(groups.fittingSize.height)))
    }

    func preferredSize(maxHeight: CGFloat) -> NSSize {
        let height = headerHeight + document.frame.height + bottomInset
        return NSSize(width: Theme.cardWidth, height: min(height, floor(maxHeight)))
    }

    private func row(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func sourceCard(_ feed: QuotaFeed, now: Date) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.groupCardBackground.cgColor
        card.layer?.cornerRadius = 10

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])

        func append(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let icon = Theme.mark(for: feed.provider)
        let title = Theme.label(feed.title, size: 13, weight: .semibold, color: Theme.textPrimary)
        let status = Theme.label("", size: 10.5, color: Theme.muted, digits: true)
        if let snapshot = feed.snapshot {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = Calendar.current.isDate(snapshot.fetchedAtUtc, inSameDayAs: now)
                ? "HH:mm:ss" : "MM-dd HH:mm"
            let last = formatter.string(from: snapshot.fetchedAtUtc)
            status.stringValue = feed.error == nil ? "更新于 \(last)" : "上次成功 \(last)"
        } else {
            status.stringValue = feed.isRefreshing ? "查询中…" : "获取失败"
        }
        if feed.error != nil { status.textColor = Theme.warning }
        append(row([icon, title, NSView(), status], spacing: 6))
        icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 14).isActive = true

        if let error = feed.error {
            let message = Theme.label(error, size: 11, color: Theme.errorText)
            message.toolTip = error
            message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let retry = HoverIconButton(symbolName: nil, fallbackText: "重试", tooltip: "重试")
            retry.onAction = { [weak self] in self?.onRefresh?() }
            retry.isEnabled = !feed.isRefreshing
            append(row([message, retry], spacing: 6))
        }

        for group in feed.snapshot?.groups ?? [] {
            if feed.provider == .antigravity {
                let title = Theme.label(QuotaParser.formatGroupDisplayName(group.name), size: 11.5, weight: .medium, color: Theme.sky)
                if !group.description.isEmpty { title.toolTip = group.description }
                append(title)
            }
            for bucket in group.buckets {
                append(bucketRow(bucket, now: now))
            }
        }
        return card
    }

    private func bucketRow(_ bucket: QuotaBucket, now: Date) -> NSView {
        let accent = Theme.healthColor(bucket.healthLevel)
        let resetText: String
        if let reset = bucket.resetTimeUtc {
            let countdown = QuotaParser.formatCountdown(
                resetTimeUtc: reset, nowUtc: now, remainingFraction: bucket.remainingFraction
            )
            let local = QuotaParser.formatLocalResetTime(reset, nowUtc: now)
            resetText = "\(local) · \(countdown)"
        } else {
            resetText = bucket.remainingFraction >= 0.999 ? "已满" : "暂无重置时间"
        }

        let name: String
        switch bucket.window.lowercased() {
        case "5h": name = "5h"
        case "weekly": name = "Week"
        default: name = bucket.displayLabel
        }
        let label = Theme.label(name, size: 11.5, weight: .medium)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        let time = Theme.label(resetText, size: 10.5, digits: true)
        time.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let value = Theme.label("\(bucket.remainingPercent)%", size: 12.5, weight: .semibold, color: accent, digits: true)
        value.alignment = .right
        let line = row([label, NSView(), time, value], spacing: 5)
        let track = NSView()
        track.wantsLayer = true
        track.layer?.backgroundColor = Theme.trackBackground.cgColor
        track.layer?.cornerRadius = 2
        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.backgroundColor = accent.cgColor
        fill.layer?.cornerRadius = 2
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)

        let stack = NSStackView(views: [line, track])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.toolTip = bucket.description.isEmpty ? resetText : "\(resetText)\n\(bucket.description)"
        NSLayoutConstraint.activate([
            value.widthAnchor.constraint(equalToConstant: 40),
            line.widthAnchor.constraint(equalTo: stack.widthAnchor),
            track.widthAnchor.constraint(equalTo: stack.widthAnchor),
            track.heightAnchor.constraint(equalToConstant: 4),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(bucket.remainingFraction))
        ])
        return stack
    }
}
