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

final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

final class DetailCardView: NSView {
    var onRefresh: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onClose: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    private let backgroundLayer = CALayer()
    private let headerDotView = NSView()
    private let titleLabel = NSTextField(labelWithString: "Antigravity 额度")
    private let updatedAtLabel = NSTextField(labelWithString: "正在查询额度...")

    private let refreshButton = HoverIconButton(symbolName: "arrow.clockwise", fallbackText: "↻", tooltip: "立即刷新")
    private let pinButton = HoverIconButton(symbolName: "pin", fallbackText: "📌", tooltip: "固定展开")
    private let closeButton = HoverIconButton(symbolName: "xmark", fallbackText: "✕", tooltip: "收起")

    private let bodyStack = NSStackView()
    private let groupsStack = NSStackView()
    private let loadingContainer = NSView()
    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = FirstClickButton(title: "重试", target: nil, action: nil)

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

        backgroundLayer.backgroundColor = Theme.cardBackground.cgColor
        backgroundLayer.borderColor = Theme.outerBorder.cgColor
        backgroundLayer.borderWidth = 1.0
        backgroundLayer.cornerRadius = Theme.cardCornerRadius
        backgroundLayer.shadowColor = NSColor.black.cgColor
        backgroundLayer.shadowOpacity = 0.52
        backgroundLayer.shadowOffset = CGSize(width: 0, height: -4)
        backgroundLayer.shadowRadius = 12.0
        layer?.addSublayer(backgroundLayer)

        headerDotView.wantsLayer = true
        headerDotView.layer?.cornerRadius = 3.5
        headerDotView.layer?.backgroundColor = Theme.muted.cgColor
        headerDotView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            headerDotView.widthAnchor.constraint(equalToConstant: 7),
            headerDotView.heightAnchor.constraint(equalToConstant: 7)
        ])

        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary

        let titleRow = NSStackView(views: [headerDotView, titleLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 7

        updatedAtLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        updatedAtLabel.textColor = Theme.textDim

        let titleColumn = NSStackView(views: [titleRow, updatedAtLabel])
        titleColumn.orientation = .vertical
        titleColumn.alignment = .leading
        titleColumn.spacing = 2

        refreshButton.onAction = { [weak self] in self?.onRefresh?() }
        pinButton.onAction = { [weak self] in self?.onTogglePin?() }
        closeButton.onAction = { [weak self] in self?.onClose?() }

        let buttonRow = NSStackView(views: [refreshButton, pinButton, closeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 2

        let headerRow = NSStackView(views: [titleColumn, NSView(), buttonRow])
        headerRow.orientation = .horizontal
        headerRow.alignment = .top
        headerRow.distribution = .fill

        groupsStack.orientation = .vertical
        groupsStack.alignment = .leading
        groupsStack.spacing = 8

        setupLoadingPlaceholder()
        setupErrorBanner()

        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 10
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        bodyStack.addArrangedSubview(headerRow)
        bodyStack.addArrangedSubview(groupsStack)
        bodyStack.addArrangedSubview(loadingContainer)
        bodyStack.addArrangedSubview(errorBanner)

        addSubview(bodyStack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Theme.cardWidth),
            bodyStack.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),

            headerRow.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            groupsStack.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            loadingContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            errorBanner.widthAnchor.constraint(equalTo: bodyStack.widthAnchor)
        ])

        groupsStack.isHidden = true
        errorBanner.isHidden = true
    }

    private func setupLoadingPlaceholder() {
        loadingContainer.wantsLayer = true
        loadingContainer.layer?.backgroundColor = Theme.loadingBackground.cgColor
        loadingContainer.layer?.cornerRadius = 10

        let loadingLabel = NSTextField(labelWithString: "正在从 agy usage 获取实时额度...")
        loadingLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        loadingLabel.textColor = Theme.textSubtle
        loadingLabel.alignment = .center
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false

        loadingContainer.addSubview(loadingLabel)
        NSLayoutConstraint.activate([
            loadingLabel.centerXAnchor.constraint(equalTo: loadingContainer.centerXAnchor),
            loadingLabel.topAnchor.constraint(equalTo: loadingContainer.topAnchor, constant: 15),
            loadingLabel.bottomAnchor.constraint(equalTo: loadingContainer.bottomAnchor, constant: -15)
        ])
    }

    private func setupErrorBanner() {
        errorBanner.wantsLayer = true
        errorBanner.layer?.backgroundColor = Theme.errorBackground.cgColor
        errorBanner.layer?.borderColor = Theme.errorBorder.cgColor
        errorBanner.layer?.borderWidth = 1.0
        errorBanner.layer?.cornerRadius = 9

        errorLabel.font = NSFont.systemFont(ofSize: 11.0, weight: .regular)
        errorLabel.textColor = Theme.errorText
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.maximumNumberOfLines = 4
        errorLabel.preferredMaxLayoutWidth = Theme.cardWidth - 100
        errorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        retryButton.isBordered = false
        retryButton.wantsLayer = true
        retryButton.layer?.backgroundColor = Theme.errorButtonBackground.cgColor
        retryButton.layer?.cornerRadius = 5
        retryButton.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
        retryButton.contentTintColor = .white
        retryButton.target = self
        retryButton.action = #selector(handleRetryClick)
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            retryButton.widthAnchor.constraint(equalToConstant: 44),
            retryButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        let row = NSStackView(views: [errorLabel, retryButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        errorBanner.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -10)
        ])
    }

    @objc private func handleRetryClick() {
        onRefresh?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func layout() {
        super.layout()
        backgroundLayer.frame = bounds
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?(event)
    }

    func setRefreshing(_ refreshing: Bool, hasSnapshot: Bool) {
        refreshButton.isEnabled = !refreshing
        refreshButton.alphaValue = refreshing ? 0.45 : 1.0
        if refreshing && !hasSnapshot {
            updatedAtLabel.stringValue = "正在查询额度..."
        }
    }

    func setPinned(_ pinned: Bool) {
        pinButton.isToggledActive = pinned
        pinButton.toolTip = pinned ? "取消固定（移出自动收起）" : "固定展开"
        pinButton.updateSymbol(pinned ? "pin.fill" : "pin", fallbackText: "📌")
    }

    func render(snapshot: QuotaSnapshot, refreshIntervalSeconds: Int) {
        loadingContainer.isHidden = true
        groupsStack.isHidden = false

        headerDotView.layer?.backgroundColor = Theme.healthColor(snapshot.overallGeminiHealth).cgColor

        let localFormatter = DateFormatter()
        localFormatter.dateFormat = "HH:mm:ss"
        let timeStr = localFormatter.string(from: snapshot.fetchedAtUtc)
        updatedAtLabel.stringValue = "更新于 \(timeStr) · 每 \(refreshIntervalSeconds / 60) 分钟刷新"

        for subview in groupsStack.arrangedSubviews {
            groupsStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }

        let nowUtc = Date()
        for group in snapshot.groups {
            let groupCard = buildGroupCard(group, nowUtc: nowUtc)
            groupsStack.addArrangedSubview(groupCard)
            groupCard.widthAnchor.constraint(equalTo: groupsStack.widthAnchor).isActive = true
        }
    }

    func showError(_ message: String, hasSnapshot: Bool) {
        errorLabel.stringValue = message
        errorBanner.isHidden = false
        if !hasSnapshot {
            loadingContainer.isHidden = true
            updatedAtLabel.stringValue = "获取额度失败"
            headerDotView.layer?.backgroundColor = Theme.muted.cgColor
        }
    }

    func hideError() {
        errorBanner.isHidden = true
    }

    func preferredSize() -> NSSize {
        layoutSubtreeIfNeeded()
        let size = fittingSize
        return NSSize(width: Theme.cardWidth, height: ceil(size.height))
    }

    private func buildGroupCard(_ group: QuotaGroup, nowUtc: Date) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.groupCardBackground.cgColor
        card.layer?.borderColor = Theme.groupCardBorder.cgColor
        card.layer?.borderWidth = 1.0
        card.layer?.cornerRadius = 10
        if !group.description.isEmpty {
            card.toolTip = group.description
        }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: QuotaParser.formatGroupDisplayName(group.name))
        title.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        title.textColor = Theme.textBucketTitle
        stack.addArrangedSubview(title)

        for bucket in group.buckets {
            let row = buildBucketRow(bucket, nowUtc: nowUtc)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])

        return card
    }

    private func buildBucketRow(_ bucket: QuotaBucket, nowUtc: Date) -> NSView {
        let accent = Theme.healthColor(bucket.healthLevel)
        let countdown = QuotaParser.formatCountdown(
            resetTimeUtc: bucket.resetTimeUtc,
            nowUtc: nowUtc,
            remainingFraction: bucket.remainingFraction
        )
        let localReset = QuotaParser.formatLocalResetTime(bucket.resetTimeUtc, nowUtc: nowUtc)

        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 5
        container.toolTip = bucket.description.isEmpty
            ? "预计重置：\(localReset)"
            : "预计重置：\(localReset)\n\(bucket.description)"

        let nameLabel = NSTextField(labelWithString: bucket.displayLabel)
        nameLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        nameLabel.textColor = Theme.textSubtle

        let countdownLabel = NSTextField(labelWithString: countdown)
        countdownLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        countdownLabel.textColor = Theme.textSubtle

        let percentLabel = NSTextField(labelWithString: "\(bucket.remainingPercent)%")
        percentLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        percentLabel.textColor = accent

        let rightStack = NSStackView(views: [countdownLabel, percentLabel])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 6

        let headerRow = NSStackView(views: [nameLabel, NSView(), rightStack])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY

        let barTotalWidth: CGFloat = Theme.cardWidth - 28 - 24 // card padding (14*2) + group padding (12*2) = 288pt
        var fillWidth = (barTotalWidth * CGFloat(bucket.remainingFraction)).rounded()
        if bucket.remainingFraction > 0 && fillWidth < 4 {
            fillWidth = 4
        }

        let track = NSView()
        track.wantsLayer = true
        track.layer?.backgroundColor = Theme.trackBackground.cgColor
        track.layer?.cornerRadius = 3
        track.translatesAutoresizingMaskIntoConstraints = false

        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.backgroundColor = accent.cgColor
        fill.layer?.cornerRadius = 3
        fill.translatesAutoresizingMaskIntoConstraints = false

        track.addSubview(fill)
        NSLayoutConstraint.activate([
            track.widthAnchor.constraint(equalToConstant: barTotalWidth),
            track.heightAnchor.constraint(equalToConstant: 6),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalToConstant: fillWidth)
        ])

        container.addArrangedSubview(headerRow)
        container.addArrangedSubview(track)
        headerRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        return container
    }
}
