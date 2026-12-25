import CopyStore
import CoreGraphics
import Foundation
import NaturalLanguage
import SQLite3

private struct Failure: Error {
    let check: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(check: message) }
}

@main struct StoreChecks {
    @MainActor static func main() async throws {
        let history = History(capacity: 100)
        let table = "Fruit\tCount\nPear\t2\n"
        let note = "Café plans"
        let link = "https://example.org/fruit"
        let code = "func harvest() {}"
        for text in [table, note, link, code] {
            try check(history.add(text), "safe copy rejected")
        }
        let all = history.search("")
        try check(all.map(\.text) == [code, link, note, table], "newest first and exact TSV")
        try check(all.map(\.kind) == ["Code", "Link", "Text", "Table"], "classification")
        try check(history.search("TABLE").map(\.text) == [table], "category")
        try check(history.search("  spreadsheet PEAR ").map(\.text) == [table], "synonym and text")
        try check(history.search("fruit").map(\.text) == [link, table], "text across categories")
        try check(history.search("URL").map(\.text) == [link], "link synonym")
        try check(history.search("snippet pear").isEmpty, "all terms required")
        try check(history.search("cafe").map(\.text) == [note], "diacritic-insensitive search")

        let classified = History()
        for text in ["demo@example.org", "Password: synthetic", "otp\t123456", "123456", "API_KEY=test",
                     "Name\tValue\nToken\tfake", "pear\t2\napple\tdemo@example.org",
                     "recovery phrase: synthetic", "abcdefghijklmnopqrstuvwxyz1234567890"] {
            try check(classified.add(text), "classification suppressed a normal pasteboard entry")
        }
        for rejected in ["", " \t\n", String(repeating: "x", count: History.byteLimit + 1)] {
            try check(!history.add(rejected), "empty or oversized copy accepted")
        }
        try check(history.search(" ").map(\.id) == all.map(\.id), "rejection mutated history")
        history.remove(all[1].id)
        try check(history.search("").map(\.text) == [code, note, table], "remove by ID")
        history.clear()
        try check(history.search("").isEmpty, "clear")

        for index in 0...100 {
            try check(history.add("Row \(index)"), "capacity insertion")
        }
        let retained = history.search("")
        try check(retained.count == 100 && retained.first?.text == "Row 100" && retained.last?.text == "Row 1", "oldest evicted")
        try check(History().search("").isEmpty, "history must be instance-local")
        try tabularChecks()
        try pinChecks()
        try restartChecks()
        try await labelChecks()
        print("StoreChecks passed")
    }

    @MainActor static func tabularChecks() throws {
        let tsv = "1\t2\t3\r\nA\t\tC\r\n<cat> & 🍐\tβ\r\n\t\t\r\n"
        let history = History()
        try check(history.add(tsv), "table admission")
        let clip = history.search("")[0]
        try check(clip.columnCount == 3 && clip.string(for: .column(1)) == "2\r\n\r\nβ\r\n\r\n", "column alignment")
        try check(clip.string(for: .column(2)) == "3\r\nC\r\n\r\n\r\n" && clip.string(for: .column(3)) == nil, "ragged rows")
        let html = TabularText.html(tsv) ?? ""
        try check(html.contains("<td>&lt;cat&gt; &amp; 🍐</td>") && html.contains("<td>A</td><td></td><td>C</td>"), "HTML escaping and blanks")
        try check(html.components(separatedBy: "<tr>").count == 5, "CRLF is one boundary, no extra row")
        try check(TabularText.html(String(repeating: "\t", count: 50_000)) == nil, "HTML expansion limit")
        print("TSV column, Unicode, ragged rows and bounded HTML checks passed")
    }

    @MainActor static func pinChecks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("legacy.sqlite3")
        let legacy = UUID()
        do {
            let blob = try PropertyListSerialization.data(fromPropertyList: [
                "id": legacy.uuidString, "text": "prior note", "kind": "Text", "date": Date.distantPast
            ], format: .binary, options: 0)
            let encoded = blob.map { String(format: "%02x", $0) }.joined()
            var db: OpaquePointer?
            try check(sqlite3_open(url.path, &db) == SQLITE_OK, "fixture DB")
            defer { sqlite3_close(db) }
            let sql = "CREATE TABLE history (id TEXT UNIQUE NOT NULL, value BLOB NOT NULL); INSERT INTO history VALUES ('\(legacy.uuidString)', X'\(encoded)');"
            try check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "legacy fixture")
        }
        func reopen(_ capacity: Int = 25) throws -> History { try History(url: url, capacity: capacity) }
        do {
            let history = try reopen()
            try check(history.search("").first?.id == legacy && history.search("#captured").isEmpty, "read old record without inferring source")
            try check(history.togglePin(legacy), "pin old record")
            for n in 0..<30 { try check(history.add("Entry \(n)"), "fill past capacity") }
            try check(history.add("prior note") && history.count == 25 && history.search("").first?.id == legacy, "dedup retained pin")
            try check(history.setCapacity(10) && history.search("#pinned").first?.id == legacy, "trim protected pin")
        }
        do {
            let history = try reopen(10)
            try check(history.count == 10 && history.search("#pinned").first?.id == legacy, "pin restart")
            for clip in history.search("") where !clip.isPinned { try check(history.togglePin(clip.id), "pin all") }
            try check(!history.add("full") && history.pinnedCount == 10, "never evict pins when full")
            try check(history.setCapacity(25) && history.add("new capture", isCapture: true), "expand and capture")
            try check(history.togglePin(history.search("#captured")[0].id) && !history.setCapacity(10), "no shrink below pin count")
            try check(history.remove(legacy), "remove pin")
            let marker = "session-only-marker"
            history.observe("classified plain companion", rtf: Data(marker.utf8))
            try check(history.togglePin(history.search("#rtf")[0].id), "pin plain companion")
            try check(history.addSession(.files(["file:///missing/" + marker])), "temporary reference")
            try check(!history.togglePin(history.search("#files")[0].id), "can't persist file URLs")
            for _ in 0..<24 { try check(history.addSession(.png(Data(marker.utf8))), "temporary image") }
            try check(history.search("#session").count == 20 && history.savedCount == 11, "independent temporary slots")
            let bytes = try Data(contentsOf: url)
            try check(bytes.range(of: Data(marker.utf8)) == nil, "opaque formats must not reach SQLite")
        }
        do {
            let history = try reopen()
            try check(history.pinnedCount == 11 && history.search("#pinned #captured").count == 1, "pin removal and known source")
            try check(history.search("prior").isEmpty && history.search("#session").isEmpty && history.search("companion").count == 1, "no ephemeral data after restart")
            try check(history.togglePin(history.search("companion")[0].id), "unpin")
        }
        let history = try reopen()
        try check(history.pinnedCount == 10, "persist unpin")
        history.clear()
        try check(try reopen().count == 0, "clear including pins")
        print("Pin protection, explicit removal, session isolation and byte pressure passed")
    }

    @MainActor static func labelChecks() async throws {
        let history = History()
        let samples = [
            ("git status --short", "#shell git"), ("SELECT name FROM users", "#database users"),
            ("HTTP 503: offline", "#error"), ("/Users/example/report.txt", "#file"),
            ("Ticket for flight 25", "#travel"), ("Paid $18 for coffee", "invoice coffee"),
            ("{\"total\":12}", "#json"), ("#336699", "#color"), ("2026-08-19", "#date"),
            ("Meetings are useful", "#calendar"), ("Buy groceries after lunch", "#shopping")
        ]
        for (value, query) in samples {
            try check(history.add(value) && history.search(query).contains { $0.text == value }, "missing \(query)")
        }
        try check(history.add("Demo!9Berry"), "ordinary unmarked sample")
        try check(history.add("password: Demo!9Berry"), "label must not block history")
        try check(history.search("a password I copied before").count == 2, "natural category lookup")
        try check(history.search("#336699").count == 1, "hex is not a tag")
        let matches = history.search("password")
        try check(matches.count == 2 && matches.allSatisfy { $0.isPrivate && !$0.preview.contains("Berry") }, "password-like classification and masking")
        try check(history.search("Berry").isEmpty && history.search("#credentials").count == 2, "no partial secret search")
        let sample = "Can we meet for lunch tomorrow at 2?"
        try check(history.add(sample), "prose clip")
        history.startClassification()
        await history.waitForClassification()
        if NLEmbedding.sentenceEmbedding(for: .english) != nil {
            try check(history.search("#meeting lunch").map(\.text) == [sample], "on-device topic classification")
        }
        history.clear()
        await history.waitForClassification()
        try check(history.count == 0, "no stale classification after clear")
        print("Labels, aliases, mixed search, masked previews and exclusions passed")
    }

    @MainActor static func restartChecks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.sqlite3")
        let marker = "synthetic clipboard phrase"
        func reopen(_ capacity: Int) throws -> History { try History(url: url, capacity: capacity) }
        do {
            let store = try reopen(0)
            try check(store.capacity == 250 && store.count == 0, "initial capacity")
            try check(store.setCapacity(500) && !store.setCapacity(0), "valid settings only")
            for n in 0..<505 { try check(store.add("\(marker) \(n)"), "insert \(n)") }
            try check(store.count == 500, "large limit")
            try check(store.add(String(repeating: "abcdef0123456789", count: 3)), "48-character hash rejected")
            let context = CGContext(
                data: nil, width: 92, height: 31, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            try check(store.add("A B", image: context.makeImage()!, table: "A\tB", preferTable: true), "persist screenshot")
        }
        let data = try Data(contentsOf: url)
        try check(data.range(of: Data(marker.utf8)) != nil, "plain record missing")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        try check(attributes[.posixPermissions] as? Int == 0o600, "history must be owner-only")
        do {
            let store = try reopen(500)
            let all = store.search("")
            try check(all.count == 500 && all.last?.text == marker + " 7", "restart order and eviction")
            try check(all.first?.image?.width == 92 && all.first?.table == "A\tB" && all.first?.formats.first == .table, "image and TSV round trip")
            try check(store.search("#hash").first?.text == String(repeating: "abcdef0123456789", count: 3), "48-character hash lost after restart")
            try check(store.search("#spreadsheet #image").count == 1, "reindex existing clips")
            try check(store.add(marker + " 500") && store.count == 500, "dedup after restart")
            try check(store.setCapacity(10), "shrink limit")
            try check(store.remove(all[0].id), "delete saved image")
        }
        do {
            let store = try reopen(1000)
            try check(store.count == 9 && store.search("").first?.text == marker + " 500" && store.search("image").isEmpty, "trim/delete survived restart")
            store.clear()
        }
        let final = try reopen(1000)
        try check(final.count == 0, "clear survived restart")
        print("Local archive: 500-entry restart, images, permissions, trim, delete and clear passed")
    }
}
