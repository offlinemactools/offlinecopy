import Foundation
import Darwin

public enum Privacy {
    private struct Rule {
        let label: String
        let expression: NSRegularExpression
        let validate: (String) -> Bool

        init(_ label: String, _ pattern: String, validate: @escaping (String) -> Bool = { _ in true }) {
            self.label = label
            self.expression = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            self.validate = validate
        }
    }

    private static let rules: [Rule] = [
        Rule("Password", #"(?:\b|_)(?:password|passwd|passphrase|pwd|passcode|pin|otp|verification\s+code|(?:seed|recovery)[_\s-]*phrase)\b["']?(?:\s*[:=]\s*|\s+)\S+"#),
        Rule("Token", #"(?:\b|_)(?:(?:api|access|private|secret|signing)[_\s-]*key(?:[_\s-]*id)?|(?:access|refresh|auth|api|session|id)[_\s-]*token|(?:client|api)[_\s-]*secret|token|secret|bearer|authorization)\b["']?(?:\s*[:=]\s*|\s+)(?:bearer\s+|basic\s+)?\S+"#),
        Rule("Token", #"\b(?:(?:sk[-_]|pk_live_|gh[pousr]_|github_pat_|xox[baprs]-|AIza|AKIA|ASIA)[\w-]{10,}|eyJ[\w-]{4,}\.[\w-]+\.[\w-]+)"#),
        Rule("Token", #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----|\z)"#),
        Rule("Email", #"(?<![\w.%+'-])[\w.%+'-]+\s*@\s*[\w-]+(?:\s*\.\s*[\w-]+)*\s*\.\s*[a-z]{2,}\b"#),
        Rule("IP address", #"(?<![\d.])(?:\d{1,3}\s*\.\s*){3}\d{1,3}(?!\d)"#) { value in
            value.split(separator: ".").allSatisfy { UInt8($0.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }
        },
        Rule("IP address", #"(?<![\da-f:])[\da-f:]*:[\da-f:]*:[\da-f:]+(?![\da-f:])"#) { value in
            var address = in6_addr()
            return inet_pton(AF_INET6, value, &address) == 1
        },
        Rule("SSN", #"\b\d{3}\s*-\s*\d{2}\s*-\s*\d{4}\b"#),
        Rule("Card", #"(?<!\d)(?:\d[\s-]?){12,18}\d(?!\d)"#, validate: validCard),
        Rule("Phone", #"(?<!\d)(?:\+\d{1,3}[\s.-]?|1[\s.-])?(?:(?:\(\d{2,4}\)|\d{2,3})[\s.-]?\d{3,5}[\s.-]?\d{3,5}|\d{5}[\s-]?\d{5})(?!\d)"#) { value in
            let count = value.filter(\.isNumber).count
            return (10...(value.hasPrefix("+") ? 15 : 12)).contains(count) && value.filter({ $0 == "." }).count < 3
        }
    ]

    private static func validCard(_ value: String) -> Bool {
        let digits = value.compactMap(\.wholeNumberValue)
        guard Set(digits).count > 1 else { return false }
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            let amount = index.isMultiple(of: 2) ? digit : digit * 2
            sum += amount > 9 ? amount - 9 : amount
        }
        return sum.isMultiple(of: 10)
    }

    public static func categories(in text: String) -> [String] {
        categoriesByBlock([text])[0]
    }

    /// Match across text block boundaries and flag every block touched by a match.
    public static func categoriesByBlock(_ blocks: [String]) -> [[String]] {
        let text = blocks.joined(separator: "\n") as NSString
        var offset = 0
        let ranges = blocks.map { block in
            let range = NSRange(location: offset, length: block.utf16.count)
            offset = NSMaxRange(range) + 1
            return range
        }
        var labels = Array(repeating: [String](), count: blocks.count)
        for rule in rules {
            var index = 0
            let matches = rule.expression.matches(in: text as String, range: NSRange(location: 0, length: text.length))
            for match in matches where rule.validate(text.substring(with: match.range)) {
                while index < ranges.count && NSMaxRange(ranges[index]) <= match.range.location { index += 1 }
                var cursor = index
                while cursor < ranges.count && ranges[cursor].location < NSMaxRange(match.range) {
                    if ranges[cursor].length > 0 && !labels[cursor].contains(rule.label) {
                        labels[cursor].append(rule.label)
                    }
                    cursor += 1
                }
            }
        }
        return labels
    }
}
