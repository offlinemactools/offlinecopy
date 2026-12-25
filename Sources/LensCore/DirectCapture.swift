import AppKit
import ScreenCaptureKit

/// Deferred, on-demand full-screen capture used only when the user explicitly selects
/// "Search Full Screen...". Never invoked on launch or during normal clipboard usage.
@MainActor public enum DirectCapture {
    public enum Failure: LocalizedError {
        case permission, display
        public var errorDescription: String? {
            switch self {
            case .permission:
                return "Allow OfflineCopy in System Settings > Privacy & Security > Screen & System Audio Recording, then reopen OfflineCopy to use Search Full Screen."
            case .display:
                return "The display or selection changed. Please try again."
            }
        }
    }

    static func configuration(region: CGRect, displaySize: CGSize, scale: CGFloat) throws -> SCStreamConfiguration {
        let bounds = CGRect(origin: .zero, size: displaySize)
        guard !region.isEmpty, bounds.contains(region) else { throw Failure.display }
        let width = region.width * scale, height = region.height * scale
        guard width >= 1, height >= 1, width < CGFloat(Int.max), height < CGFloat(Int.max) else { throw Failure.display }
        let config = SCStreamConfiguration()
        config.capturesAudio = false
        if #available(macOS 15.0, *) { config.captureMicrophone = false }
        config.showsCursor = false
        config.width = Int(width.rounded())
        config.height = Int(height.rounded())
        config.sourceRect = region
        return config
    }

    public static func openSettings() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func capture(fullScreen: Bool = false) async throws -> Scan? {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { throw Failure.permission }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { throw Failure.display }
        let size = screen.frame.size
        let rect: CGRect
        if fullScreen {
            rect = CGRect(origin: .zero, size: size)
        } else {
            guard let selection = await Lens.selectRegion(on: screen) else { return nil }
            rect = selection
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == number.uint32Value }),
              display.frame.size == size else { throw Failure.display }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = try configuration(region: rect, displaySize: size, scale: CGFloat(filter.pointPixelScale))
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return try await Lens.scan(image)
    }
}
