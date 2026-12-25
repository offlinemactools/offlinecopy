import Foundation
import NaturalLanguage
import PrivacyKit

/// Labels are derived in memory only and never written to Spotlight or external logs.
enum Classification {
    static let masked: Set<String> = ["Password", "Token", "Card", "SSN", "OTP"]
    static let aliases: [String: Set<String>] = [
        "Pinned": ["pins", "pin", "favorite", "favorites"],
        "Captured": ["capture", "offlinecopy", "screen"],
        "Session": [],
        "Files": ["references"],
        "RTF": ["rich"],
        "Hash": ["hashes", "checksum", "digest", "sha", "id", "identifier", "hex"],
        "Email": ["emails", "mail"],
        "Phone": ["telephone", "mobile"],
        "IP address": ["ip", "ipv4", "ipv6"],
        "Token": ["tokens", "apikey"],
        "Card": ["cards"],
        "SSN": [],
        "OTP": ["pin"],
        "Table": ["tables", "tsv", "spreadsheet", "excel", "sheet", "rows", "columns"],
        "Link": ["links", "url", "urls", "website", "web"],
        "Code": ["snippet", "script", "source", "programming"],
        "Text": ["note", "notes", "prose", "paragraph"],
        "Image": ["screenshot", "screenshots", "images", "picture", "photo"],
        "Password": ["passwords", "passphrase", "pwd", "credential", "credentials", "secret", "login"],
        "Command": ["shell", "cli", "terminal", "commands", "bash", "zsh"],
        "SQL": ["database", "query", "queries"],
        "Path": ["file", "folder", "directory", "filepath"],
        "Error": ["bug", "bugs", "exception", "crash", "errors", "failure", "logs", "stacktrace"],
        "Meeting": ["calendar", "appointment", "schedule", "meetings", "call"],
        "Money": ["payment", "payments", "finance", "bill", "billing", "invoice", "receipt", "cost", "price", "expense"],
        "Travel": ["flight", "reservation", "trip", "booking", "hotel", "itinerary"],
        "Task": ["todo", "tasks", "reminder", "checklist"],
        "Shopping": ["groceries", "supermarket", "shopping-list"],
        "Date": ["dates", "timestamp"],
        "Color": ["colour", "hex"],
        "UUID": ["identifier", "guid"]
    ]

    private static let vocabulary = Set(aliases.keys.map { $0.lowercased() } + aliases.values.flatMap { $0 } + ["json"])
    private static let filler: Set<String> = ["a", "an", "the", "my", "i", "copied", "previously", "before", "that", "find", "show", "me"]

    static func queryTerms(_ query: String) -> [(literal: String, label: String, onlyTag: Bool)] {
        var words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if words.contains("copied") && words.contains(where: { vocabulary.contains($0) }) {
            words.removeAll { filler.contains($0) }
        }
        return words.map { word in
            let label = String(word.dropFirst())
            let isTag = word.hasPrefix("#") && vocabulary.contains(label)
            return (word, isTag ? label : word, isTag)
        }
    }

    private static let patterns: [(String, NSRegularExpression)] = [
        ("Hash", #"(?<![a-z0-9])[a-f0-9]{16,128}(?![a-z0-9])"#),
        ("JSON", #"^\s*(?:\{\s*\"|\[\s*\{)"#),
        ("SQL", #"^\s*(?:select\b.+\bfrom|insert\s+into|update\s+\S+\s+set|delete\s+from|create\s+table)\b"#),
        ("Command", #"^\s*(?:\$\s+)?(?:git|cd|ls|rg|grep|sed|curl|brew|ssh|docker|kubectl|npm|pnpm|yarn|pip3?|python3?|swift|cargo|node|uv|go|make|sudo|bash|zsh)\s+\S"#),
        ("Path", #"^(?:(?:~|\.{1,2})?/[^/\s]|[a-z]:\\)"#),
        ("Color", #"^#(?:[0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$"#),
        ("UUID", #"^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$"#),
        ("Error", #"\b(?:traceback|exception|fatal|errors?|failed|crashed|panic|stack trace|segmentation fault|http [45]\d\d)\b"#),
        ("Date", #"\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}/\d{4})\b"#),
        ("Meeting", #"\b(?:meetings?|meet\.google\.com|zoom\.us|appointments?|standup|conference call)\b"#),
        ("Money", #"(?:[$€£₹]\s*\d|\b(?:usd|eur|inr|invoice|receipt|payment|refund|paid|subtotal|salary)\b)"#),
        ("Travel", #"\b(?:flights?|boarding pass|hotel|itinerary|airlines?|check-in)\b"#),
        ("Shopping", #"\b(?:shopping list|groceries|grocery list)\b"#),
        ("Task", #"(?:^\s*(?:- )?\[ \]|\b(?:to-do|todo|remind me|action items|deadline)\b)"#)
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive, .anchorsMatchLines])) }

    static func tags(_ text: String, kind: String, image: Bool) -> [String] {
        let value = String(text.prefix(4096)).trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(value.startIndex..., in: value)
        var result = patterns.compactMap { name, regex in
            regex.firstMatch(in: value, range: range) == nil ? nil : name
        }
        let privacy = Privacy.categories(in: text)
        result.insert(contentsOf: privacy, at: 0)
        if (4...8).contains(value.count), value.allSatisfy(\.isNumber) { result.insert("OTP", at: 0) }
        if result.isEmpty && kind == "Text" && (8...128).contains(value.count) && !value.contains(where: \.isWhitespace) {
            let special = value.contains { !$0.isLetter && !$0.isNumber }
            let mixed = value.contains(where: \.isUppercase) && value.contains(where: \.isLowercase)
            if value.contains(where: \.isLetter) && value.contains(where: \.isNumber) && (special || mixed) {
                result.append("Password")
            }
        }
        if !result.contains(kind) { result.append(kind) }
        if image && kind != "Image" { result.append("Image") }
        return result
    }
}

/// Optional local English topic matching on a background executor.
actor TopicClassifier {
    static let shared = TopicClassifier()
    private lazy var model = NLEmbedding.sentenceEmbedding(for: .english)
    private static let examples: [(String, String)] = [
        ("Meeting", "Let's arrange a time to meet tomorrow."),
        ("Meeting", "Can we catch up on Tuesday afternoon?"),
        ("Money", "Your order has been paid for. Total amount due."),
        ("Money", "How much will the subscription cost per month?"),
        ("Travel", "Your flight and hotel reservations are confirmed."),
        ("Travel", "We are flying to London for our summer vacation."),
        ("Shopping", "Please get these groceries at the supermarket."),
        ("Shopping", "Buy milk, bread and fresh fruit on the way home."),
        ("Task", "Remember to finish these tasks before the deadline."),
        ("Task", "Don't forget to send the report by Friday."),
        ("Error", "The application crashed with an unexpected error."),
        ("Error", "The service stopped working and cannot connect to the server.")
    ]
    private lazy var anchors: [(String, [Double])] = Self.examples.compactMap { label, example in
        normalized(example).map { (label, $0) }
    }
    private func normalized(_ text: String) -> [Double]? {
        guard let vector = model?.vector(for: text) else { return nil }
        let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        guard length > 0 else { return nil }
        return vector.map { $0 / length }
    }
    func topic(for text: String) -> String? {
        guard let vector = normalized(text) else { return nil }
        var scores: [String: Double] = [:]
        for (name, anchor) in anchors {
            let score = zip(vector, anchor).reduce(0.0) { $0 + $1.0 * $1.1 }
            scores[name] = max(scores[name] ?? 0, score)
        }
        let ranked = scores.sorted { $0.value > $1.value }
        guard ranked.count > 1, ranked[0].value >= 0.47, ranked[0].value - ranked[1].value >= 0.055 else { return nil }
        return ranked[0].key
    }
}
