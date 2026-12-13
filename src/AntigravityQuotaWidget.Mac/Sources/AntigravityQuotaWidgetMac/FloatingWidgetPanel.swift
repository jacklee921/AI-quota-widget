import AppKit
import AntigravityQuotaCore

final class HitBridgeRootView: NSView {
    var onMouseEnteredRoot: (() -> Void)?
    var onMouseExitedRoot: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    private var trackingArea: NSTrackingArea?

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

    override func mouseEntered(with event: NSEvent) {
        onMouseEnteredRoot?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExitedRoot?()
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?(event)
    }

    // Ensure the transparent gap between pill and detail card stays hoverable when expanded.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        for subview in subviews.reversed() where !subview.isHidden {
            let local = subview.convert(point, from: self)
            if let hit = subview.hitTest(local) {
                return hit
            }
        }
        return self
    }
}

final class FloatingWidgetPanel: NSPanel {
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isMovableByWindowBackground = false
        autorecalculatesKeyViewLoop = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscapeKey?()
            return
        }
        super.keyDown(with: event)
    }
}
