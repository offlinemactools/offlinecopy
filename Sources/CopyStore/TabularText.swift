import Foundation

/// Literal TSV formatting and single-column projection.
public enum TabularText {
    public static func columnCount(_ tsv: String) -> Int {
        var widest = 1, width = 1
        for byte in tsv.utf8 {
            if byte == 9 { width += 1; widest = max(widest, width) }
            if byte == 10 || byte == 13 { width = 1 }
        }
        return widest
    }

    public static func column(_ index: Int, in tsv: String) -> String {
        var column = 0
        var bytes = [UInt8]()
        for byte in tsv.utf8 {
            switch byte {
            case 9: column += 1
            case 10, 13: column = 0; bytes.append(byte)
            default: if column == index { bytes.append(byte) }
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func html(_ tsv: String) -> String? {
        guard tsv.utf8.count <= 1024 * 1024 else { return nil }
        var cells = 1
        for byte in tsv.utf8 where byte == 9 || byte == 10 || byte == 13 {
            cells += 1
            if cells > 50_000 { return nil }
        }
        var text = tsv.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.last == "\n" { text.removeLast() }
        let body = text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\t", with: "</td><td>")
            .replacingOccurrences(of: "\n", with: "</td></tr><tr><td>")
        return "<meta charset=\"utf-8\"><table><tr><td>" + body + "</td></tr></table>"
    }
}
