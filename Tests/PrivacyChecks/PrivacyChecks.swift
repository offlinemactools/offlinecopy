import Foundation
import PrivacyKit

private struct CheckFailure: Error {
    let message: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message: message) }
}

@main
struct PrivacyChecks {
    static func main() throws {
        let cases = [
            ("dev+test@example.test", "Email"), ("+1 (555) 123-4567", "Phone"),
            ("192.0.2.1:8080", "IP address"), ("2001:db8::1", "IP address"),
            ("000-00-0000", "SSN"), ("4111 1111 1111 1111", "Card"),
            ("password: made-up", "Password"), (#"{"pwd":"sample"}"#, "Password"),
            ("DB_PASSWORD=fake", "Password"), ("SERVICE_API_KEY=fake", "Token"),
            ("API_KEY=fake", "Token"), ("Authorization: Bearer sample", "Token"),
            ("ghp_syntheticExampleOnly", "Token"), ("access token: example", "Token")
        ]
        for (input, expected) in cases {
            try check(Privacy.categories(in: input).contains(expected), "Missing \(expected) for \(input)")
        }
        for sample in ["", "Meeting at 11:30", "Version 1.0", "999.0.2.1", "4111 1111 1111 1112", "4111111111111112"] {
            try check(Privacy.categories(in: sample).isEmpty, "Unexpected match for \(sample)")
        }
        try check(Privacy.categories(in: "one@a.test two@b.test") == ["Email"], "Distinct labels")
        let blocks = ["🔒", "Password:", "example", "dev", "@", "example.test", "4111 1111", "1111 1111"]
        try check(
            Privacy.categoriesByBlock(blocks) == [[], ["Password"], ["Password"], ["Email"], ["Email"], ["Email"], ["Card"], ["Card"]],
            "Split block and UTF-16 offsets"
        )
        try check(Privacy.categoriesByBlock(["API", "key", "fake"]) == [["Token"], ["Token"], ["Token"]], "Split key")
        print("PrivacyChecks passed")
    }
}
