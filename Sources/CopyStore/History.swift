import Foundation
import CoreGraphics
import PrivacyKit

public struct Clip: Identifiable {
    public let id: UUID
    public let text: String
    public let kind: String
    public let date: Date
    public let table: String?
    public let image: CGImage?
    public let isCapture: Bool
    public internal(set) var isPinned: Bool
    public let columnCount: Int

    public enum SessionFormat {
        case png(Data), tiff(Data), files([String]), rtf(Data)

        var byteCount: Int {
            switch self {
            case .png(let data), .tiff(let data), .rtf(let data): return data.count
            case .files(let urls): return urls.reduce(0) { $0 + $1.utf8.count }
            }
        }
    }
    public internal(set) var session: SessionFormat?
    public var sessionOnly: Bool {
        if case .rtf = session { return false }
        return session != nil
    }
    public internal(set) var tags: [String]
    public var isPrivate: Bool { tags.contains(where: Classification.masked.contains) }

    public var labels: [String] {
        var result = tags
        if isPinned { result.append("Pinned") }
        if isCapture { result.append("Captured") }
        if session != nil { result.append("Session") }
        if case .rtf = session { result.append("RTF") }
        return result
    }

    init(id: UUID, text: String, kind: String, date: Date, table: String?, image: CGImage?,
         isPinned: Bool = false, isCapture: Bool = false, session: SessionFormat? = nil) {
        self.isPinned = isPinned; self.isCapture = isCapture; self.session = session
        columnCount = table.map(TabularText.columnCount) ?? (kind == "Table" ? TabularText.columnCount(text) : 0)
        self.id = id; self.text = text; self.kind = kind; self.date = date
        self.table = table; self.image = image
        tags = Classification.tags(text, kind: kind, image: image != nil)
        if let table, table != text {
            for label in Privacy.categories(in: table) where !tags.contains(label) { tags.insert(label, at: 0) }
        }
    }

    public enum Format: Equatable {
        case text, table, image, line, files, richText, column(Int)
        public var title: String {
            switch self {
            case .text: return "Text"
            case .table: return "Table"
            case .image: return "Image"
            case .line: return "One line"
            case .files: return "Files"
            case .richText: return "RTF"
            case .column(let index): return "Column \(index + 1)"
            }
        }
    }

    public var formats: [Format] {
        var result: [Format] = []
        switch session {
        case .png, .tiff: return [.image]
        case .files: return [.files]
        case .rtf: result.append(.richText)
        case nil: break
        }
        if kind == "Table" { result.append(.table) }
        if !text.isEmpty { result.append(.text) }
        if table != nil && kind != "Table" { result.append(.table) }
        if image != nil { result.append(.image) }
        if text.contains(where: \.isNewline) { result.append(.line) }
        return result
    }

    public var preview: String {
        if let label = tags.first(where: Classification.masked.contains) {
            return "••••••••  ·  Possible \(label.lowercased())"
        }
        if text.isEmpty, let image {
            return "Image · \(image.width) × \(image.height)"
        }
        return text.prefix(240).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public func string(for format: Format) -> String? {
        switch format {
        case .table: return table ?? (kind == "Table" ? text : nil)
        case .text: return text.replacingOccurrences(of: "\t", with: " ")
        case .line: return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .column(let index):
            guard index >= 0, index < columnCount else { return nil }
            return TabularText.column(index, in: table ?? text)
        case .image, .files, .richText: return nil
        }
    }
}

@MainActor public final class History {
    private var clips: [Clip] = []
    public static let limits = [10, 25, 50, 100, 250, 500, 1000]
    public static let defaultLimit = 250
    public private(set) var capacity: Int
    public var count: Int { clips.count }
    public var savedCount: Int { clips.filter { !$0.sessionOnly }.count }
    public var pinnedCount: Int { clips.filter(\.isPinned).count }
    public var storageURL: URL? { archive?.fileURL }
    private static let sessionBudget = 32 * 1024 * 1024
    public var onCapacityBlocked: (() -> Void)?
    public static let byteLimit = 8 * 1024 * 1024
    private static let textBudget = 64 * 1024 * 1024
    private static let bitmapBudget = 64 * 1024 * 1024
    private var archive: Archive?
    public var onFailure: ((Error) -> Void)?
    public static let tagsUpdated = Notification.Name("OfflineCopyHistoryTagsUpdated")
    private var indexing = false
    private var pending: [UUID] = []
    private var worker: Task<Void, Never>?

    public func startClassification() {
        guard !indexing else { return }
        indexing = true
        pending = clips.reversed().map(\.id)
        processQueue()
    }

    private func processQueue() {
        guard worker == nil else { return }
        worker = Task(priority: .utility) { [weak self] in
            while let self, let id = self.pending.popLast() {
                guard let clip = self.clips.first(where: { $0.id == id }),
                      clip.kind == "Text", clip.tags.allSatisfy({ ["Text", "Image", "Date"].contains($0) }) else { continue }
                let sample = String(clip.text.prefix(512))
                guard sample.split(maxSplits: 3, whereSeparator: \.isWhitespace).count >= 4,
                      let label = await TopicClassifier.shared.topic(for: sample),
                      let index = self.clips.firstIndex(where: { $0.id == id }) else { continue }
                self.clips[index].tags.insert(label, at: 0)
                NotificationCenter.default.post(name: Self.tagsUpdated, object: self)
            }
            self?.worker = nil
        }
    }

    package func waitForClassification() async { await worker?.value }

    public init(capacity: Int = 0) {
        self.capacity = Self.limits.contains(capacity) ? capacity : Self.defaultLimit
    }

    public static func persistent(capacity: Int) throws -> History {
        try History(archive: Archive.local(), capacity: capacity)
    }

    package convenience init(url: URL, capacity: Int) throws {
        try self.init(archive: Archive(url: url), capacity: capacity)
    }

    private convenience init(archive: Archive, capacity: Int) throws {
        self.init(capacity: capacity)
        let restored = try archive.load()
        clips = Self.trim(restored, to: self.capacity)
        try archive.save(clips)
        self.archive = archive
    }

    @discardableResult private func commit(_ next: [Clip]) -> Bool {
        do {
            try archive?.save(next)
            clips = next
            return true
        } catch {
            onFailure?(error)
            return false
        }
    }

    private static func trim(_ entries: [Clip], to limit: Int) -> [Clip] {
        var remaining = limit - entries.filter(\.isPinned).count
        return entries.filter { clip in
            if clip.isPinned || clip.sessionOnly { return true }
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
    }

    @discardableResult public func togglePin(_ id: UUID) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == id }), !clips[index].sessionOnly else { return false }
        var next = clips
        next[index].isPinned.toggle()
        return commit(next)
    }

    @discardableResult public func setCapacity(_ limit: Int) -> Bool {
        guard Self.limits.contains(limit), limit >= pinnedCount, commit(Self.trim(clips, to: limit)) else { return false }
        capacity = limit
        return true
    }

    nonisolated public static func shouldConceal(_ text: String) -> Bool {
        Classification.tags(text, kind: classify(text), image: false).contains(where: Classification.masked.contains)
    }

    private var imports: [(text: String, date: Date)] = []
    private var importTask: Task<Void, Never>?
    public var isImporting: Bool { importTask != nil }

    public func observe(_ text: String, rtf: Data? = nil) {
        if text.utf8.count <= 32 * 1024 {
            guard text.contains(where: { !$0.isWhitespace }) else { return }
            let session = rtf.flatMap { (1...Self.byteLimit).contains($0.count) ? Clip.SessionFormat.rtf($0) : nil }
            _ = insert(Clip(id: UUID(), text: text, kind: Self.classify(text), date: Date(), table: nil, image: nil, session: session))
            return
        }
        guard text.utf8.count <= Self.byteLimit else { return }
        imports.append((text, Date()))
        if imports.count > capacity { imports.removeFirst() }
        while imports.reduce(0, { $0 + $1.text.utf8.count }) > Self.textBudget { imports.removeFirst() }
        guard importTask == nil else { return }
        importTask = Task { [weak self] in
            while let self, !self.imports.isEmpty {
                let item = self.imports.removeFirst()
                let clip = await Task.detached(priority: .userInitiated) { () -> Clip? in
                    let text = item.text
                    guard text.contains(where: { !$0.isWhitespace }) else { return nil }
                    return Clip(id: UUID(), text: text, kind: Self.classify(text), date: item.date, table: nil, image: nil)
                }.value
                guard !Task.isCancelled else { return }
                if let clip { _ = self.insert(clip) }
            }
            self?.importTask = nil
        }
    }

    public func finishImports() async { await importTask?.value }

    public func cancelImports() {
        importTask?.cancel()
        importTask = nil
        imports.removeAll()
    }

    @discardableResult public func add(_ text: String, image: CGImage? = nil, table: String? = nil, preferTable: Bool = false, isCapture: Bool = false) -> Bool {
        guard text.utf8.count <= Self.byteLimit, (table?.utf8.count ?? 0) <= Self.byteLimit,
              image != nil || text.contains(where: { !$0.isWhitespace }) else { return false }
        let kind = text.isEmpty ? "Image" : (preferTable && table != nil ? "Table" : Self.classify(text))
        return insert(Clip(id: UUID(), text: text, kind: kind, date: Date(), table: table, image: image, isCapture: isCapture))
    }

    @discardableResult public func addSession(_ format: Clip.SessionFormat) -> Bool {
        guard (1...Self.byteLimit).contains(format.byteCount) else { return false }
        let summary: String, kind: String
        switch format {
        case .png: summary = "PNG · \(format.byteCount) bytes"; kind = "Image"
        case .tiff: summary = "TIFF · \(format.byteCount) bytes"; kind = "Image"
        case .files(let urls):
            let names = urls.compactMap { URLComponents(string: $0)?.path.split(separator: "/").last }
            summary = names.isEmpty ? "File reference" : names.joined(separator: ", ")
            kind = "Files"
        case .rtf: return false
        }
        return insert(Clip(id: UUID(), text: summary, kind: kind, date: Date(), table: nil, image: nil, session: format))
    }

    public func discardSessionFormats() {
        clips.removeAll { $0.sessionOnly }
        for index in clips.indices { clips[index].session = nil }
        NotificationCenter.default.post(name: Self.tagsUpdated, object: self)
    }

    private func insert(_ clip: Clip) -> Bool {
        var next = clips
        if clip.image == nil && !clip.sessionOnly {
            if let index = next.firstIndex(where: { !$0.sessionOnly && $0.image == nil && $0.text == clip.text }) {
                guard next[index].date <= clip.date else { return false }
                if next[index].isPinned { return true }
                next.remove(at: index)
            }
        }
        let position = next.firstIndex { $0.date <= clip.date } ?? next.count
        next.insert(clip, at: position)

        var pixels = Self.bitmapBudget, text = Self.textBudget
        func fits(_ entry: Clip) -> Bool {
            let imageBytes = entry.image.map { $0.bytesPerRow * $0.height } ?? 0
            let textBytes = entry.text.utf8.count + (entry.table?.utf8.count ?? 0)
            guard imageBytes <= pixels, textBytes <= text else { return false }
            pixels -= imageBytes; text -= textBytes
            return true
        }
        for entry in next where entry.isPinned { _ = fits(entry) }
        next.removeAll { !$0.isPinned && !$0.sessionOnly && !fits($0) }
        next = Self.trim(next, to: capacity)

        var bytes = Self.sessionBudget, slots = 20
        var retained = [Clip]()
        for var entry in next {
            if let format = entry.session {
                if format.byteCount > bytes || slots == 0 {
                    if entry.sessionOnly { continue }
                    entry.session = nil
                } else { bytes -= format.byteCount; slots -= 1 }
            }
            retained.append(entry)
        }
        guard retained.contains(where: { $0.id == clip.id }) else { onCapacityBlocked?(); return false }
        guard commit(retained) else { return false }
        NotificationCenter.default.post(name: Self.tagsUpdated, object: self)
        if indexing { pending.append(clip.id); processQueue() }
        return true
    }

    public func search(_ query: String) -> [Clip] {
        let terms = Classification.queryTerms(query)
        let ordered = clips.filter(\.isPinned) + clips.filter { !$0.isPinned }
        guard !terms.isEmpty else { return ordered }
        return ordered.filter { clip in
            terms.allSatisfy { term in
                if clip.labels.contains(where: { $0.lowercased() == term.label || Classification.aliases[$0]?.contains(term.label) == true }) { return true }
                return !clip.isPrivate && !term.onlyTag && clip.text.localizedStandardContains(term.literal)
            }
        }
    }

    public func clear() { cancelImports(); commit([]) }

    @discardableResult public func remove(_ id: UUID) -> Bool { commit(clips.filter { $0.id != id }) }

    nonisolated private static func classify(_ text: String) -> String {
        if text.contains("\t") { return "Table" }
        if text.range(of: #"(?i)\b(?:https?://|www\.)\S+"#, options: .regularExpression) != nil {
            return "Link"
        }
        if text.range(of: #"(?im)^[ \t]*(?:func|let|var|const|def|class|import|function|select)\s+\w|=>|\{[ \t]*\n"#, options: .regularExpression) != nil {
            return "Code"
        }
        return "Text"
    }
}
