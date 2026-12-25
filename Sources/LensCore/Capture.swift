import AppKit

extension Lens {
    /// Transparent overlay for optional region capture when direct capture is used.
    @MainActor static func selectRegion(on screen: NSScreen) async -> CGRect? {
        let overlay = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
        return await overlay.select(on: screen)
    }
}

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView, NSWindowDelegate {
    private var start: CGPoint?
    private var selection: CGRect = .zero
    private var continuation: CheckedContinuation<CGRect?, Never>?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    func select(on screen: NSScreen) async -> CGRect? {
        let panel = CapturePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = self
        panel.delegate = self
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let rect = await withCheckedContinuation { c in
            continuation = c
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(self)
        }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        return rect
    }

    private func finish(_ rect: CGRect?) {
        let c = continuation
        continuation = nil
        c?.resume(returning: rect)
    }
    func windowDidResignKey(_ notification: Notification) { finish(nil) }
    override func cancelOperation(_ sender: Any?) { finish(nil) }
    override func rightMouseDown(with event: NSEvent) { finish(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(nil) } else { super.keyDown(with: event) }
    }
    override func mouseDown(with event: NSEvent) { start = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        finish(selection.width >= 3 && selection.height >= 3 ? selection : nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if !selection.isEmpty { shade.appendRect(selection) }
        NSColor.black.withAlphaComponent(0.38).setFill()
        shade.fill()
        if !selection.isEmpty {
            NSColor.white.setStroke()
            NSBezierPath(rect: selection).stroke()
        } else {
            let prompt = NSAttributedString(string: "Drag to select   ·   Esc to cancel", attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white
            ])
            let size = prompt.size()
            let box = CGRect(x: bounds.midX - size.width / 2, y: 48, width: size.width, height: size.height)
            NSColor.black.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: box.insetBy(dx: -16, dy: -9), xRadius: 16, yRadius: 16).fill()
            prompt.draw(in: box)
        }
    }
}
