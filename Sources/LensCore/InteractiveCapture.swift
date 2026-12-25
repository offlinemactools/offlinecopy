import AppKit
import Foundation
import UniformTypeIdentifiers

/// Lowest-friction screen capture using macOS's built-in interactive selection tool.
/// Works across all monitors, supports Spacebar window selection and Esc to cancel,
/// and avoids upfront Screen Recording permission prompts.
public enum InteractiveCapture {
    public enum Failure: LocalizedError {
        case blocked(Int32)
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .blocked:
                return "Could not capture the screen selection. You can grant Screen Recording access in System Settings, or drop any image into OfflineCopy with zero permissions."
            case .unreadable:
                return "The captured image could not be read. Please try selecting the area again."
            }
        }
    }

    public static let supportedContentTypes: [UTType] = [
        .png, .jpeg, .heic, .tiff, .webP, .bmp, .gif, .image
    ]

    public static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp", "bmp", "gif"
    ]

    public static func isSupportedImageURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Runs `/usr/sbin/screencapture -i -x -r <tempFile>` and scans the captured image locally.
    /// Returns `nil` when the user cancels with Escape or releases an empty selection.
    public static func captureSelection() async throws -> Scan? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineCopyCapture", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let target = folder.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: target) }

        let exitCode = try await runScreenCapture(outputURL: target)
        guard exitCode == 0 else { throw Failure.blocked(exitCode) }
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        let data = try Data(contentsOf: target)
        try? FileManager.default.removeItem(at: target)
        guard !data.isEmpty else { return nil }
        guard let image = Lens.decodeImage(from: data) else { throw Failure.unreadable }
        return try await Lens.scan(image)
    }

    private static func runScreenCapture(outputURL: URL) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-x", "-r", outputURL.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { proc in
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
