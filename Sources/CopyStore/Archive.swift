import Foundation
import SQLite3
import ImageIO
import UniformTypeIdentifiers

/// Owner-only local SQLite storage excluded from iCloud/Time Machine backups.
final class Archive {
    enum Failure: LocalizedError {
        case database, invalidData
        var errorDescription: String? {
            switch self {
            case .database: return "Could not open or update the local history database. Check disk space and permissions."
            case .invalidData: return "Saved history could not be verified. OfflineCopy left the existing file untouched."
            }
        }
    }

    private struct Record: Codable {
        let id: UUID
        let text: String
        let kind: String
        let date: Date
        let table: String?
        let png: Data?
        let isCapture: Bool?

        init(_ clip: Clip) throws {
            id = clip.id; text = clip.text; kind = clip.kind; date = clip.date; table = clip.table
            isCapture = clip.isCapture
            if let image = clip.image {
                let bytes = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { throw Failure.invalidData }
                CGImageDestinationAddImage(dest, image, nil)
                guard CGImageDestinationFinalize(dest) else { throw Failure.invalidData }
                png = bytes as Data
            } else { png = nil }
        }

        func clip(pinned: Bool) throws -> Clip {
            var image: CGImage?
            if let png {
                guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                      let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.invalidData }
                image = decoded
            }
            return Clip(id: id, text: text, kind: kind, date: date, table: table, image: image, isPinned: pinned, isCapture: isCapture ?? false)
        }
    }

    private let db: OpaquePointer
    let fileURL: URL
    private var savedIDs = Set<UUID>()
    private var savedPins = Set<UUID>()
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func localFolderURL() throws -> URL {
        let manager = FileManager.default
        return try manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OfflineCopy", isDirectory: true)
    }

    static func local() throws -> Archive {
        let manager = FileManager.default
        var folder = try localFolderURL()
        // Refuse symlinked Application Support folder for local storage hygiene.
        if manager.fileExists(atPath: folder.path) {
            let attrs = try manager.attributesOfItem(atPath: folder.path)
            if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                throw Failure.database
            }
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return try Archive(url: folder.appendingPathComponent("clips.sqlite3"))
    }

    init(url: URL) throws {
        var connection: OpaquePointer?
        guard let directory = realpath(url.deletingLastPathComponent().path, nil) else { throw Failure.database }
        defer { free(directory) }
        let path = String(cString: directory) + "/" + url.lastPathComponent
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw Failure.database
        }
        db = connection
        fileURL = URL(fileURLWithPath: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        try execute("""
            PRAGMA secure_delete=ON;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS history (id TEXT UNIQUE NOT NULL, value BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS pins (id TEXT PRIMARY KEY REFERENCES history(id) ON DELETE CASCADE);
            """)
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.database }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure.database }
        return stmt
    }

    func load() throws -> [Clip] {
        let stmt = try prepare("SELECT history.id,value,pins.id FROM history LEFT JOIN pins USING(id) ORDER BY history.rowid DESC")
        defer { sqlite3_finalize(stmt) }
        var result: [Clip] = []
        while true {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let id = sqlite3_column_text(stmt, 0), let bytes = sqlite3_column_blob(stmt, 1) else { throw Failure.database }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 1)))
            guard let record = try? PropertyListDecoder().decode(Record.self, from: data),
                  record.id.uuidString == String(cString: id) else { throw Failure.invalidData }
            result.append(try record.clip(pinned: sqlite3_column_type(stmt, 2) != SQLITE_NULL))
        }
        savedIDs = Set(result.map(\.id))
        savedPins = Set(result.filter(\.isPinned).map(\.id))
        return result.sorted { $0.date > $1.date }
    }

    func save(_ entries: [Clip]) throws {
        let clips = entries.filter { !$0.sessionOnly }
        let pins = Set(clips.filter(\.isPinned).map(\.id))
        let current = Set(clips.map(\.id))
        guard current != savedIDs || savedPins != pins else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let additions = try clips.reversed().filter { !savedIDs.contains($0.id) }.map { clip -> (String, Data) in
            (clip.id.uuidString, try encoder.encode(Record(clip)))
        }
        try execute("BEGIN IMMEDIATE")
        do {
            let delete = try prepare("DELETE FROM history WHERE id=?")
            defer { sqlite3_finalize(delete) }
            for id in savedIDs.subtracting(current) {
                sqlite3_reset(delete)
                guard sqlite3_bind_text(delete, 1, id.uuidString, -1, transient) == SQLITE_OK,
                      sqlite3_step(delete) == SQLITE_DONE else { throw Failure.database }
            }
            let insert = try prepare("INSERT INTO history (id,value) VALUES (?,?)")
            defer { sqlite3_finalize(insert) }
            for (id, data) in additions {
                sqlite3_reset(insert)
                let bound = data.withUnsafeBytes { sqlite3_bind_blob(insert, 2, $0.baseAddress, Int32($0.count), transient) }
                guard bound == SQLITE_OK, sqlite3_bind_text(insert, 1, id, -1, transient) == SQLITE_OK,
                      sqlite3_step(insert) == SQLITE_DONE else { throw Failure.database }
            }
            for id in pins.symmetricDifference(savedPins) where current.contains(id) {
                let statement = try prepare(pins.contains(id) ? "INSERT INTO pins(id) VALUES (?)" : "DELETE FROM pins WHERE id=?")
                defer { sqlite3_finalize(statement) }
                guard sqlite3_bind_text(statement, 1, id.uuidString, -1, transient) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_DONE else { throw Failure.database }
            }
            try execute("COMMIT")
            savedPins = pins
            savedIDs = current
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
