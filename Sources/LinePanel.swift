import AppKit

/// A transparent, non-activating strip. In desktop mode the window belongs
/// to one ordinary Space and participates in its native slide animation.
final class LinePanel: NSPanel {
    let scope: LineScope

    init(content: NSView, scope: LineScope) {
        self.scope = scope
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none // LineView animates the rope, including during rapid toggles.
        level = .floating
        switch scope {
        case .desktop:
            collectionBehavior = [.managed, .ignoresCycle, .fullScreenNone]
        case .all:
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        }
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
        contentView = content
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        isExcludedFromWindowsMenu = true
    }

    /// Transfer the live view without leaving a second invisible hit target behind.
    func replacement(for scope: LineScope) -> LinePanel {
        let host = contentView!
        ignoresMouseEvents = true
        orderOut(nil)
        contentView = nil
        let next = LinePanel(content: host, scope: scope)
        next.onScroll = onScroll
        onScroll = nil
        close()
        return next
    }

    /// Two-finger swipes and the scroll wheel, for moving along a long line.
    var onScroll: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let onScroll {
            onScroll(event)
        } else {
            super.sendEvent(event)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The line hangs on the screen you are using, which is the one with the
    /// pointer: that is where the new memo just landed.
    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens.first
    }

    func placeOnScreen(_ screen: NSScreen? = nil) {
        guard let visible = (screen ?? LinePanel.screenUnderPointer())?.visibleFrame else { return }
        let target = NSRect(x: visible.minX, y: visible.maxY - Layout.panelHeight,
                            width: visible.width, height: Layout.panelHeight)
        if frame != target { setFrame(target, display: true) }
    }
}
