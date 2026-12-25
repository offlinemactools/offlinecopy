import AppKit
import SwiftUI

/// Brief, non-activating confirmation HUD ("Copied. Press ⌘V to paste.").
/// Never steals focus and never sends synthetic keystrokes.
@MainActor final class ToastHUD {
    static let shared = ToastHUD()
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        dismissTask?.cancel()
        panel?.orderOut(nil)

        let view = HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .padding(10)

        let host = NSHostingView(rootView: view)
        let size = host.fittingSize

        let hud = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = false
        hud.ignoresMouseEvents = true
        hud.level = .statusBar
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hud.isReleasedWhenClosed = false
        hud.contentView = host

        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            let x = area.midX - size.width / 2
            let y = area.minY + 64
            hud.setFrameOrigin(NSPoint(x: x, y: y))
        }

        hud.alphaValue = 1
        hud.orderFrontRegardless()
        panel = hud

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                self?.panel?.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    self?.panel?.orderOut(nil)
                }
            })
        }
    }
}
