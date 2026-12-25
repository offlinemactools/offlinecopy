import AppKit
import CoreText
import Foundation
import LensCore
import PrivacyKit

@main enum CoreChecks {
    @MainActor static func main() async throws {
        let context = CGContext(
            data: nil, width: 960, height: 260, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 260))
        let font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
        for (row, words) in [["Service", "Status", "Region"], ["Gateway", "Ready", "West"]].enumerated() {
            for (col, word) in words.enumerated() {
                let text = NSAttributedString(string: word, attributes: [.font: font])
                context.textPosition = CGPoint(x: 32 + 310 * col, y: 190 - 100 * row)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
        }
        let image = context.makeImage()!

        func block(_ text: String, _ x: Double, _ y: Double) -> Block {
            Block(text: text, rect: CGRect(x: x, y: y, width: 60, height: 18))
        }
        let layout = Scan(image: image, blocks: [
            block("One", 5, 9), block("A", 7, 44), block("Two", 155, 7),
            block("C", 315, 45), block("Three", 315, 10)
        ])
        precondition(layout.isTable && layout.tsv == "One\tTwo\tThree\nA\t\tC")
        precondition(layout.text == "One Two Three\nA C")

        let line = Scan(image: image, blocks: [block("Hello", 5, 4), block("world", 70, 6)])
        precondition(!line.isTable && line.tsv == "Hello world")

        let empty = Scan(image: image, blocks: [])
        precondition(empty.tsv.isEmpty && !empty.isTable && empty.text.isEmpty)

        // Direct CGImage text & table recognition
        let scan = try await Lens.scan(image)
        print("Synthetic Vision scan:\n" + scan.tsv)
        precondition(scan.isTable && scan.tsv.lowercased() == "service\tstatus\tregion\ngateway\tready\twest")
        precondition(scan.blocks.first!.rect.midY < 90 && scan.blocks.last!.rect.midY > 130)

        // File-based image text extraction (zero-permission drop/picker flow)
        let tmpPNG = FileManager.default.temporaryDirectory.appendingPathComponent("offlinecopy-check-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpPNG) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])!.write(to: tmpPNG)
        precondition(InteractiveCapture.isSupportedImageURL(tmpPNG))
        precondition(!InteractiveCapture.isSupportedImageURL(URL(fileURLWithPath: "/tmp/notes.txt")))
        let fromFile = try await Lens.scan(url: tmpPNG)
        precondition(fromFile.isTable && fromFile.tsv.lowercased() == "service\tstatus\tregion\ngateway\tready\twest")

        // Private pasteboard write & concealed type check
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        precondition(Lens.copy(scan.tsv, to: board))
        precondition(board.string(forType: .string) == scan.tsv)
        precondition(board.types?.contains(concealed) == false)
        precondition(Lens.copy(scan.text, sensitive: true, to: board))
        precondition(board.types?.contains(concealed) == true)
        precondition(board.string(forType: .string) == scan.text)

        // Email detection on synthetic rendered image
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 260))
        let email = NSAttributedString(string: "demo@example.com", attributes: [.font: font])
        context.textPosition = CGPoint(x: 30, y: 180)
        CTLineDraw(CTLineCreateWithAttributedString(email), context)
        let emailScan = try await Lens.scan(context.makeImage()!)
        let findings = Privacy.categoriesByBlock(emailScan.blocks.map(\.text))
        precondition(findings.contains { $0.contains("Email") }, "Unexpected scan result: \(emailScan.text)")
        print("CoreChecks passed: Vision text/table, image-file scan, and private pasteboard verified.")
    }
}
