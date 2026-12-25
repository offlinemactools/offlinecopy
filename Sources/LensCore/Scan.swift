import AppKit
import ImageIO
import Vision

public struct Block: Sendable {
    public let text: String
    public let rect: CGRect
    public let confidence: Float

    public init(text: String, rect: CGRect, confidence: Float = 1) {
        self.text = text
        self.rect = rect
        self.confidence = confidence
    }
}

public struct Scan: @unchecked Sendable {
    public let image: CGImage
    public let blocks: [Block]
    public let text: String
    public let tsv: String
    public let isTable: Bool

    public init(image: CGImage, blocks: [Block]) {
        self.image = image
        // Cluster baselines before sorting left-to-right so multi-column lines stay in reading order.
        var rows: [[Block]] = []
        for block in blocks.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            if let first = rows.last?.first,
               block.rect.midY - first.rect.midY <= max(block.rect.height, first.rect.height) * 0.48 {
                rows[rows.count - 1].append(block)
            } else {
                rows.append([block])
            }
        }
        rows = rows.map { $0.sorted { $0.rect.minX < $1.rect.minX } }
        self.blocks = rows.flatMap { $0 }
        text = rows.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        let grid = Self.table(rows)
        tsv = grid.output
        isTable = grid.detected
    }

    private static func table(_ rows: [[Block]]) -> (output: String, detected: Bool) {
        let merged = rows.map { row -> [Block] in
            var cells: [Block] = []
            for block in row {
                if let last = cells.last,
                   block.rect.minX - last.rect.maxX < min(block.rect.height, last.rect.height) * 0.65 {
                    cells[cells.count - 1] = Block(text: last.text + " " + block.text, rect: last.rect.union(block.rect))
                } else {
                    cells.append(block)
                }
            }
            return cells
        }
        guard let template = merged.max(by: { $0.count < $1.count }) else { return ("", false) }
        var aligned = 0
        let lines = merged.map { row -> String in
            var values = Array(repeating: "", count: template.count)
            var start = 0
            var matches = 0
            for (i, cell) in row.enumerated() {
                let end = template.count - (row.count - i)
                func distance(_ index: Int) -> CGFloat {
                    let a = cell.rect, b = template[index].rect
                    return min(abs(a.minX - b.minX), abs(a.midX - b.midX), abs(a.maxX - b.maxX))
                }
                let index = (start...end).min { distance($0) < distance($1) } ?? start
                if distance(index) <= cell.rect.height { matches += 1 }
                values[index] = cell.text
                    .components(separatedBy: .newlines)
                    .joined(separator: " ")
                    .replacingOccurrences(of: "\t", with: " ")
                start = index + 1
            }
            if matches >= 2 { aligned += 1 }
            return values.joined(separator: "\t")
        }
        return (lines.joined(separator: "\n"), aligned >= 2 && aligned * 2 >= rows.count)
    }
}

public enum Lens {
    public enum ImageError: LocalizedError {
        case unreadableImage

        public var errorDescription: String? {
            switch self {
            case .unreadableImage:
                return "Could not read that image. Try a PNG, JPEG, HEIC, WebP, or TIFF file."
            }
        }
    }

    public static func decodeImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }

    public static func scan(url: URL) async throws -> Scan {
        let data = try Data(contentsOf: url)
        return try await scan(data: data)
    }

    public static func scan(data: Data) async throws -> Scan {
        guard let cgImage = decodeImage(from: data) else { throw ImageError.unreadableImage }
        return try await scan(cgImage)
    }

    public static func scan(_ image: CGImage) async throws -> Scan {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let blocks = (request.results ?? []).compactMap { item -> Block? in
                guard let candidate = item.topCandidates(1).first else { return nil }
                let b = item.boundingBox
                return Block(
                    text: candidate.string,
                    rect: CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h),
                    confidence: candidate.confidence
                )
            }
            return Scan(image: image, blocks: blocks)
        }.value
    }

    @MainActor @discardableResult
    public static func copy(_ image: CGImage, sensitive: Bool = false, includeTIFF: Bool = false, to board: NSPasteboard = .general) -> Bool {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { return false }
        if includeTIFF, let tiff = bitmap.tiffRepresentation { _ = item.setData(tiff, forType: .tiff) }
        return publish([item], sensitive: sensitive, to: board)
    }

    @MainActor @discardableResult
    public static func copy(_ text: String, sensitive: Bool = false, to board: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return false }
        return publish([item], sensitive: sensitive, to: board)
    }

    @MainActor
    public static func publish(_ items: [NSPasteboardItem], sensitive: Bool, to board: NSPasteboard) -> Bool {
        guard !items.isEmpty else { return false }
        for item in items where sensitive {
            guard item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) else { return false }
        }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects(items)
    }
}
