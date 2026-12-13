import AppKit
import AntigravityQuotaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let usageClient: AgyUsageClient
    private var settings: WidgetSettings

    private let panel = FloatingWidgetPanel()
    private let rootView = HitBridgeRootView()
    private let pillView = PillView()
    private let detailCardView = DetailCardView()

    private var statusItem: NSStatusItem?
    private var lockFileDescriptor: Int32 = -1

    private var pollTimer: Timer?
    private var countdownTimer: Timer?
    private var hoverExpandTimer: Timer?
    private var hoverCollapseTimer: Timer?
    private var wakeRefreshWorkItem: DispatchWorkItem?

    private var lastSnapshot: QuotaSnapshot?
    private var lastError: String?
    private var isRefreshing = false

    private var isExpanded = false
    private var isPinnedExpanded = false
    private var isMouseDownOnPill = false
    private var isDragging = false
    private var isContextMenuOpen = false
    private var isScreenChangePending = false
    private var lastAutoCollapseAt: Date = .distantPast

    private var dragStartMouseScreen: NSPoint = .zero
    private var windowStartOrigin: NSPoint = .zero

    // Stored in top-down primary-screen coordinates (matching SettingsStore).
    private var pillLeft: Double = 0
    private var pillTop: Double = 0

    init(mockPayload: String? = nil) {
        self.usageClient = AgyUsageClient(mockPayloadOverride: mockPayload)
        self.settings = SettingsStore.load()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !acquireSingleInstanceLock() {
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        setupPanelAndViews()
        setupStatusItem()
        applySettings()
        initializePosition()
        layoutForCollapsedState()

        panel.orderFrontRegardless()

        startTimers()
        registerSystemNotifications()

        Task { [weak self] in
            await self?.refreshQuota()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        countdownTimer?.invalidate()
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()
        wakeRefreshWorkItem?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        releaseSingleInstanceLock()
    }

    // MARK: - Setup

    private func setupPanelAndViews() {
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.clear.cgColor

        detailCardView.isHidden = true

        rootView.addSubview(pillView)
        rootView.addSubview(detailCardView)
        panel.contentView = rootView

        pillView.onMouseEnteredPill = { [weak self] in
            self?.handlePillMouseEntered()
        }
        pillView.onMouseDownPill = { [weak self] event in
            self?.handlePillMouseDown(event)
        }
        pillView.onMouseDraggedPill = { [weak self] event in
            self?.handlePillMouseDragged(event)
        }
        pillView.onMouseUpPill = { [weak self] event in
            self?.handlePillMouseUp(event)
        }
        pillView.onRightClick = { [weak self] event in
            self?.showContextMenu(with: event, in: self?.pillView)
        }

        detailCardView.onRefresh = { [weak self] in
            Task { [weak self] in
                await self?.refreshQuota()
            }
        }
        detailCardView.onTogglePin = { [weak self] in
            guard let self else { return }
            self.isPinnedExpanded.toggle()
            self.detailCardView.setPinned(self.isPinnedExpanded)
        }
        detailCardView.onClose = { [weak self] in
            self?.collapse()
        }
        detailCardView.onRightClick = { [weak self] event in
            self?.showContextMenu(with: event, in: self?.detailCardView)
        }

        rootView.onMouseEnteredRoot = { [weak self] in
            self?.hoverCollapseTimer?.invalidate()
        }
        rootView.onMouseExitedRoot = { [weak self] in
            self?.handleRootMouseExited()
        }
        rootView.onRightClick = { [weak self] event in
            self?.showContextMenu(with: event, in: self?.rootView)
        }

        panel.onEscapeKey = { [weak self] in
            guard let self, self.isExpanded else { return }
            self.collapse()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = TrayIconFactory.createStatusIcon(for: .unknown)
        item.button?.toolTip = "Antigravity Quota"

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    private func applySettings() {
        panel.level = settings.alwaysOnTop ? .floating : .normal
        panel.alphaValue = CGFloat(settings.opacity)
    }

    private func startTimers() {
        schedulePollTimer()

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isExpanded, let snapshot = self.lastSnapshot else { return }
                self.detailCardView.render(snapshot: snapshot, refreshIntervalSeconds: self.settings.refreshIntervalSeconds)
            }
        }
    }

    private func schedulePollTimer() {
        pollTimer?.invalidate()
        let interval = TimeInterval(settings.refreshIntervalSeconds)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshQuota()
            }
        }
    }

    private func registerSystemNotifications() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func handleSystemWake() {
        wakeRefreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshQuota()
            }
        }
        wakeRefreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    @objc private func handleScreenParametersChanged() {
        guard !isScreenChangePending else { return }
        isScreenChangePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isScreenChangePending = false
            self.clampPillToScreen()
            if self.isExpanded {
                self.repositionForCurrentExpansion()
            } else {
                self.layoutForCollapsedState()
            }
        }
    }

    // MARK: - Positioning & Layout

    private var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? 900.0
    }

    private func initializePosition() {
        if let savedLeft = settings.pillLeft, let savedTop = settings.pillTop {
            pillLeft = savedLeft
            pillTop = savedTop
        } else {
            setDefaultTopRightPosition()
        }
        clampPillToScreen()
    }

    private func setDefaultTopRightPosition() {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pillSize = pillView.preferredSize()
        let margin = Theme.shadowMargin

        let cocoaOriginX = vf.maxX - pillSize.width - margin - 16.0
        let cocoaTopY = vf.maxY - 12.0 + margin
        pillLeft = Double(cocoaOriginX)
        pillTop = Double(primaryScreenHeight - cocoaTopY)
    }

    private func resetPosition() {
        if isExpanded {
            collapse()
        }
        setDefaultTopRightPosition()
        clampPillToScreen()
        layoutForCollapsedState()
        saveSettings()
    }

    private func clampPillToScreen() {
        let pillSize = pillView.preferredSize()
        let margin = Theme.shadowMargin
        let pHeight = primaryScreenHeight

        let pillVisualMinX = CGFloat(pillLeft) + margin
        let pillVisualMaxY = pHeight - CGFloat(pillTop) - margin
        let center = NSPoint(
            x: pillVisualMinX + pillSize.width * 0.5,
            y: pillVisualMaxY - pillSize.height * 0.5
        )
        let vf = screenForPoint(center)?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var originX = CGFloat(pillLeft)
        var cocoaBottomY = pHeight - CGFloat(pillTop) - (pillSize.height + 2 * margin)

        let minLeft = vf.minX - margin
        let maxLeft = vf.maxX - pillSize.width - margin
        if maxLeft >= minLeft {
            originX = min(max(originX, minLeft), maxLeft)
        }

        let minBottom = vf.minY - margin
        let maxBottom = vf.maxY - pillSize.height - margin
        if maxBottom >= minBottom {
            cocoaBottomY = min(max(cocoaBottomY, minBottom), maxBottom)
        }

        let cocoaTopY = cocoaBottomY + pillSize.height + 2 * margin
        pillLeft = Double(originX)
        pillTop = Double(pHeight - cocoaTopY)
    }

    private func layoutForCollapsedState() {
        let pillSize = pillView.preferredSize()
        let margin = Theme.shadowMargin
        let winSize = NSSize(width: pillSize.width + 2 * margin, height: pillSize.height + 2 * margin)

        let originX = CGFloat(pillLeft)
        let cocoaTopY = primaryScreenHeight - CGFloat(pillTop)
        let originY = cocoaTopY - winSize.height

        pillView.frame = NSRect(x: margin, y: margin, width: pillSize.width, height: pillSize.height)
        let targetFrame = NSRect(origin: NSPoint(x: originX, y: originY), size: winSize)
        if !panel.frame.equalTo(targetFrame) {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func repositionForCurrentExpansion() {
        guard isExpanded else { return }

        let pillSize = pillView.preferredSize()
        let cardSize = detailCardView.preferredSize()
        let margin = Theme.shadowMargin
        let gap = Theme.cardGap
        let pHeight = primaryScreenHeight

        let pillVisualMinX = CGFloat(pillLeft) + margin
        let pillVisualMaxY = pHeight - CGFloat(pillTop) - margin
        let pillVisualMinY = pillVisualMaxY - pillSize.height

        let center = NSPoint(
            x: pillVisualMinX + pillSize.width * 0.5,
            y: pillVisualMinY + pillSize.height * 0.5
        )
        let vf = screenForPoint(center)?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let canExpandDown = (pillVisualMinY - gap - cardSize.height) >= vf.minY
        let canExpandUp = (pillVisualMaxY + gap + cardSize.height) <= vf.maxY
        let expandUp = !canExpandDown && canExpandUp
        let expandLeft = (pillVisualMinX + cardSize.width) > vf.maxX

        let contentWidth = max(pillSize.width, cardSize.width) + 2 * margin
        let contentHeight = pillSize.height + gap + cardSize.height + 2 * margin

        let pillY: CGFloat = expandUp ? margin : (margin + cardSize.height + gap)
        let cardY: CGFloat = expandUp ? (margin + pillSize.height + gap) : margin

        let pillX: CGFloat = expandLeft ? (contentWidth - margin - pillSize.width) : margin
        let cardX: CGFloat = expandLeft ? (contentWidth - margin - cardSize.width) : margin

        pillView.frame = NSRect(x: pillX, y: pillY, width: pillSize.width, height: pillSize.height)
        detailCardView.frame = NSRect(x: cardX, y: cardY, width: cardSize.width, height: cardSize.height)

        var targetX = pillVisualMinX - pillX
        var targetY = pillVisualMinY - pillY

        let minWinX = vf.minX - margin
        let maxWinX = vf.maxX - (contentWidth - margin)
        if maxWinX >= minWinX {
            targetX = min(max(targetX, minWinX), maxWinX)
        }

        let minWinY = vf.minY - margin
        let maxWinY = vf.maxY - (contentHeight - margin)
        if maxWinY >= minWinY {
            targetY = min(max(targetY, minWinY), maxWinY)
        }

        let targetFrame = NSRect(x: targetX, y: targetY, width: contentWidth, height: contentHeight)
        if !panel.frame.equalTo(targetFrame) {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func syncPillPositionFromVisual() {
        let pillScreenRect = panel.convertToScreen(pillView.frame)
        let margin = Theme.shadowMargin
        let originX = pillScreenRect.minX - margin
        let cocoaTopY = pillScreenRect.maxY + margin

        pillLeft = Double(originX)
        pillTop = Double(primaryScreenHeight - cocoaTopY)
    }

    private func screenForPoint(_ point: NSPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    // MARK: - Quota Refresh & Rendering

    private func refreshQuota() async {
        guard !isRefreshing else { return }

        isRefreshing = true
        detailCardView.setRefreshing(true, hasSnapshot: lastSnapshot != nil)
        pillView.setChevron(isRefreshing: true, isExpanded: isExpanded)

        let result = await usageClient.fetch()

        isRefreshing = false
        detailCardView.setRefreshing(false, hasSnapshot: lastSnapshot != nil)
        pillView.setChevron(isRefreshing: false, isExpanded: isExpanded)

        guard let result else { return }

        if result.success, let snapshot = result.snapshot {
            lastSnapshot = snapshot
            lastError = nil
            renderSnapshot(snapshot)
            detailCardView.hideError()
            if isExpanded {
                repositionForCurrentExpansion()
            } else {
                layoutForCollapsedState()
            }
        } else {
            lastError = result.errorMessage ?? "获取额度失败"
            detailCardView.showError(lastError!, hasSnapshot: lastSnapshot != nil)
            updateStatusDotForError()
            if isExpanded {
                repositionForCurrentExpansion()
            }
        }
    }

    private func renderSnapshot(_ snapshot: QuotaSnapshot) {
        let g5h = snapshot.geminiFiveHour
        let gWeekly = snapshot.geminiWeekly
        let overall = snapshot.overallGeminiHealth

        pillView.update(fiveHour: g5h, weekly: gWeekly, overallHealth: overall)
        detailCardView.render(snapshot: snapshot, refreshIntervalSeconds: settings.refreshIntervalSeconds)
        updateStatusItemVisual(health: overall, fiveHourPct: g5h?.remainingPercent, weeklyPct: gWeekly?.remainingPercent)
    }

    private func updateStatusDotForError() {
        if lastSnapshot == nil {
            pillView.setStatusDotColor(Theme.muted)
            updateStatusItemVisual(health: .unknown, fiveHourPct: nil, weeklyPct: nil)
        } else {
            pillView.setStatusDotColor(Theme.warning)
        }
    }

    private func updateStatusItemVisual(health: QuotaHealthLevel, fiveHourPct: Int?, weeklyPct: Int?) {
        guard let button = statusItem?.button else { return }
        button.image = TrayIconFactory.createStatusIcon(for: health)
        if let fiveHourPct, let weeklyPct {
            button.toolTip = "Antigravity | 5h \(fiveHourPct)% · 周 \(weeklyPct)%"
        } else {
            button.toolTip = "Antigravity Quota"
        }
    }

    // MARK: - Expand / Collapse & Mouse Interaction

    private func expand(pinned: Bool) {
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()

        isExpanded = true
        isPinnedExpanded = pinned
        if let snapshot = lastSnapshot {
            detailCardView.render(snapshot: snapshot, refreshIntervalSeconds: settings.refreshIntervalSeconds)
        }
        detailCardView.isHidden = false
        detailCardView.setPinned(pinned)
        pillView.setChevron(isRefreshing: isRefreshing, isExpanded: true)
        repositionForCurrentExpansion()
    }

    private func collapse(fromAutoHover: Bool = false) {
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()

        if fromAutoHover {
            lastAutoCollapseAt = Date()
        }
        isExpanded = false
        isPinnedExpanded = false
        detailCardView.isHidden = true
        detailCardView.setPinned(false)
        pillView.setChevron(isRefreshing: isRefreshing, isExpanded: false)
        layoutForCollapsedState()
    }

    private func handlePillMouseEntered() {
        hoverCollapseTimer?.invalidate()
        guard !isExpanded, !isDragging, !isContextMenuOpen else { return }
        guard Date().timeIntervalSince(lastAutoCollapseAt) >= 0.35 else { return }

        hoverExpandTimer?.invalidate()
        hoverExpandTimer = Timer.scheduledTimer(withTimeInterval: 0.36, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isExpanded, !self.isDragging, !self.isContextMenuOpen else { return }
                let mouseLoc = NSEvent.mouseLocation
                let pillScreenRect = self.panel.convertToScreen(self.pillView.frame)
                if pillScreenRect.contains(mouseLoc) {
                    self.expand(pinned: false)
                }
            }
        }
    }

    private func handleRootMouseExited() {
        hoverExpandTimer?.invalidate()
        guard isExpanded, !isPinnedExpanded, !isDragging, !isContextMenuOpen else { return }

        hoverCollapseTimer?.invalidate()
        hoverCollapseTimer = Timer.scheduledTimer(withTimeInterval: 0.30, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isExpanded,
                      !self.isPinnedExpanded,
                      !self.isDragging,
                      !self.isContextMenuOpen else { return }
                let mouseLoc = NSEvent.mouseLocation
                if !self.panel.frame.contains(mouseLoc) {
                    self.collapse(fromAutoHover: true)
                }
            }
        }
    }

    private func handlePillMouseDown(_ event: NSEvent) {
        isMouseDownOnPill = true
        isDragging = false
        dragStartMouseScreen = NSEvent.mouseLocation
        windowStartOrigin = panel.frame.origin
    }

    private func handlePillMouseDragged(_ event: NSEvent) {
        guard isMouseDownOnPill else { return }

        if (NSEvent.pressedMouseButtons & 1) == 0 {
            handlePillMouseUp(event)
            return
        }

        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseScreen.x
        let dy = current.y - dragStartMouseScreen.y

        if !isDragging && (abs(dx) > Theme.dragThreshold || abs(dy) > Theme.dragThreshold) {
            isDragging = true
            hoverExpandTimer?.invalidate()
            hoverCollapseTimer?.invalidate()
        }

        if isDragging {
            let nextOrigin = NSPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
            if panel.frame.origin != nextOrigin {
                panel.setFrameOrigin(nextOrigin)
            }
        }
    }

    private func handlePillMouseUp(_ event: NSEvent) {
        guard isMouseDownOnPill else { return }
        isMouseDownOnPill = false

        if isDragging {
            isDragging = false
            syncPillPositionFromVisual()
            clampPillToScreen()
            if isExpanded {
                repositionForCurrentExpansion()
            } else {
                layoutForCollapsedState()
            }
            saveSettings()
        } else {
            if !isExpanded {
                expand(pinned: true)
            } else if !isPinnedExpanded {
                isPinnedExpanded = true
                detailCardView.setPinned(true)
            } else {
                collapse()
            }
        }
    }

    // MARK: - Context & Menu Bar Menus

    private func showContextMenu(with event: NSEvent, in view: NSView?) {
        hoverExpandTimer?.invalidate()
        hoverCollapseTimer?.invalidate()
        guard let targetView = view ?? panel.contentView else { return }
        let menu = NSMenu()
        menu.delegate = self
        populateMenu(menu, isTrayMenu: false)
        isContextMenuOpen = true
        NSMenu.popUpContextMenu(menu, with: event, for: targetView)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isContextMenuOpen = true
        if menu == statusItem?.menu {
            populateMenu(menu, isTrayMenu: true)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        isContextMenuOpen = false
    }

    private func populateMenu(_ menu: NSMenu, isTrayMenu: Bool) {
        menu.removeAllItems()

        if isTrayMenu {
            let summaryText: String
            if let g5h = lastSnapshot?.geminiFiveHour, let gWeekly = lastSnapshot?.geminiWeekly {
                summaryText = "Antigravity · 5h \(g5h.remainingPercent)% · 周 \(gWeekly.remainingPercent)%"
            } else if let lastError {
                summaryText = "状态：\(lastError)"
            } else {
                summaryText = "Antigravity Quota · 正在等待数据"
            }
            let summaryItem = NSMenuItem(title: summaryText, action: nil, keyEquivalent: "")
            summaryItem.isEnabled = false
            menu.addItem(summaryItem)
            menu.addItem(.separator())
        }

        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(menuRefresh), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let toggleExpandItem = NSMenuItem(
            title: isExpanded ? "收起详情" : "展开详情",
            action: #selector(menuToggleExpand),
            keyEquivalent: ""
        )
        toggleExpandItem.target = self
        menu.addItem(toggleExpandItem)

        let visibilityTitle: String
        if isTrayMenu {
            visibilityTitle = panel.isVisible ? "隐藏悬浮窗" : "显示悬浮窗"
        } else {
            visibilityTitle = "隐藏到菜单栏"
        }
        let visibilityItem = NSMenuItem(title: visibilityTitle, action: #selector(menuToggleVisibility), keyEquivalent: "")
        visibilityItem.target = self
        menu.addItem(visibilityItem)

        menu.addItem(.separator())

        let topmostItem = NSMenuItem(title: "始终置顶", action: #selector(menuToggleAlwaysOnTop), keyEquivalent: "")
        topmostItem.target = self
        topmostItem.state = settings.alwaysOnTop ? .on : .off
        menu.addItem(topmostItem)

        let intervalMenu = NSMenu()
        for (label, secs) in [("每 1 分钟", 60), ("每 2 分钟（推荐）", 120), ("每 5 分钟", 300)] {
            let opt = NSMenuItem(title: label, action: #selector(menuSelectInterval(_:)), keyEquivalent: "")
            opt.target = self
            opt.tag = secs
            opt.state = settings.refreshIntervalSeconds == secs ? .on : .off
            intervalMenu.addItem(opt)
        }
        let intervalParent = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        intervalParent.submenu = intervalMenu
        menu.addItem(intervalParent)

        let opacityMenu = NSMenu()
        for (label, pctTag) in [("75%", 75), ("85%（推荐）", 85), ("95%", 95)] {
            let opt = NSMenuItem(title: label, action: #selector(menuSelectOpacity(_:)), keyEquivalent: "")
            opt.target = self
            opt.tag = pctTag
            opt.state = abs(settings.opacity - Double(pctTag) / 100.0) < 0.03 ? .on : .off
            opacityMenu.addItem(opt)
        }
        let opacityParent = NSMenuItem(title: "透明度", action: nil, keyEquivalent: "")
        opacityParent.submenu = opacityMenu
        menu.addItem(opacityParent)

        let resetPosItem = NSMenuItem(title: "重置到右上角", action: #selector(menuResetPosition), keyEquivalent: "")
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        let autoStartItem = NSMenuItem(title: "开机自动启动", action: #selector(menuToggleAutoStart), keyEquivalent: "")
        autoStartItem.target = self
        autoStartItem.state = SettingsStore.isAutoStartEnabled() ? .on : .off
        menu.addItem(autoStartItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(menuQuit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuRefresh() {
        Task { [weak self] in
            await self?.refreshQuota()
        }
    }

    @objc private func menuToggleExpand() {
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        if isExpanded {
            collapse()
        } else {
            expand(pinned: true)
        }
    }

    @objc private func menuToggleVisibility() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    @objc private func menuToggleAlwaysOnTop() {
        settings.alwaysOnTop.toggle()
        panel.level = settings.alwaysOnTop ? .floating : .normal
        saveSettings()
    }

    @objc private func menuSelectInterval(_ sender: NSMenuItem) {
        let secs = sender.tag
        guard [60, 120, 300].contains(secs) else { return }
        settings.refreshIntervalSeconds = secs
        schedulePollTimer()
        if let snapshot = lastSnapshot {
            renderSnapshot(snapshot)
        }
        saveSettings()
    }

    @objc private func menuSelectOpacity(_ sender: NSMenuItem) {
        let opacity = Double(sender.tag) / 100.0
        settings.opacity = QuotaParser.clamp(opacity, min: 0.5, max: 1.0)
        panel.alphaValue = CGFloat(settings.opacity)
        saveSettings()
    }

    @objc private func menuResetPosition() {
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        resetPosition()
    }

    @objc private func menuToggleAutoStart() {
        let target = !SettingsStore.isAutoStartEnabled()
        SettingsStore.setAutoStart(target)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func saveSettings() {
        settings.pillLeft = (pillLeft * 10.0).rounded() / 10.0
        settings.pillTop = (pillTop * 10.0).rounded() / 10.0
        SettingsStore.save(settings)
    }

    // MARK: - Single Instance Lock

    private func acquireSingleInstanceLock() -> Bool {
        if CommandLine.arguments.contains("--allow-duplicate") {
            return true
        }
        do {
            try FileManager.default.createDirectory(at: SettingsStore.settingsDirectory, withIntermediateDirectories: true)
            let fd = open(SettingsStore.lockFileURL.path, O_CREAT | O_RDWR, 0o644)
            if fd < 0 {
                return true
            }
            if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                close(fd)
                return false
            }
            lockFileDescriptor = fd
            return true
        } catch {
            return true
        }
    }

    private func releaseSingleInstanceLock() {
        if lockFileDescriptor >= 0 {
            flock(lockFileDescriptor, LOCK_UN)
            close(lockFileDescriptor)
            lockFileDescriptor = -1
        }
    }
}
