import SwiftUI
import LensCore
import PrivacyKit
import CopyStore

struct CaptureReview: View {
    private enum Format { case text, table, image }

    private let scan: Scan
    private let fullScreen: Bool
    private let text: String
    private let table: String
    private let categories: [String]
    private let copyText: (String, Bool, Bool) -> Void
    private let copyImage: (Bool) -> Void
    private let format: Format
    @State private var query = ""

    init(scan: Scan, fullScreen: Bool, copyText: @escaping (String, Bool, Bool) -> Void, copyImage: @escaping (Bool) -> Void) {
        self.scan = scan
        self.fullScreen = fullScreen
        self.copyText = copyText
        self.copyImage = copyImage
        let plain = scan.text
        let tsv = scan.tsv
        text = plain
        table = tsv
        let labels = Privacy.categories(in: plain) + Privacy.categories(in: tsv)
        categories = Set(labels).sorted()
        let preferred: Format = plain.isEmpty ? .image : (scan.isTable && !tsv.isEmpty ? .table : .text)
        format = preferred
    }

    private var sensitive: Bool { !categories.isEmpty }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [Block] {
        let needle = term
        return needle.isEmpty ? [] : scan.blocks.filter { $0.text.localizedStandardContains(needle) }
    }

    var body: some View {
        let results = matches
        let matchedText = results.map(\.text).joined(separator: "\n")
        let warnings = categories.isEmpty && !matchedText.isEmpty ? Privacy.categories(in: matchedText) : categories
        VStack(alignment: .leading, spacing: 12) {
            if fullScreen {
                HStack {
                    SearchField(prompt: "Find text on this screen", query: $query)
                    if !term.isEmpty {
                        Text(results.count == 1 ? "1 matching line" : "\(results.count) matching lines")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if !fullScreen {
                HStack(spacing: 8) {
                    Image(systemName: "text.viewfinder").foregroundStyle(Color.accentColor)
                    Text("Copy selection").font(.title3.weight(.semibold))
                    Spacer()
                    Text("\(scan.image.width) × \(scan.image.height) px").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            preview(results)
            if !warnings.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "lock.shield.fill").foregroundStyle(.orange)
                    Text("Possible sensitive info: \(warnings.joined(separator: ", ").lowercased())").lineLimit(1)
                        .help(warnings.joined(separator: ", "))
                    Spacer()
                    Text("Saved locally on your Mac").foregroundStyle(.secondary).fixedSize()
                }.font(.callout).padding(.horizontal, 10).padding(.vertical, 7)
                    .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            if text.isEmpty {
                Label("No text found in this capture. You can still copy the image.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            } else if !term.isEmpty {
                matchList(results, concealed: !warnings.isEmpty)
            } else if format != .image {
                outputPreview
            }
            Divider()
            HStack {
                if term.isEmpty && !text.isEmpty {
                    Button("Text  ⌘1") { copyText(text, sensitive, false) }.keyboardShortcut("1")
                    Button("Table  ⌘2") { copyText(table, sensitive, true) }.keyboardShortcut("2")
                    if fullScreen && table.contains("\t") {
                        Menu("Column") {
                            ForEach(0..<TabularText.columnCount(table), id: \.self) { index in
                                Button("Column \(index + 1)") { copyText(TabularText.column(index, in: table), sensitive, false) }
                            }
                        }.fixedSize()
                    }
                    Button("Image  ⌘3") { copyImage(sensitive) }.keyboardShortcut("3")
                }
                Spacer()
                Button("Cancel") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut(.cancelAction)
                if term.isEmpty || text.isEmpty {
                    Button(copyTitle, action: copy)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Copy Matches") {
                        copyText(matchedText, !warnings.isEmpty, false)
                    }.buttonStyle(.borderedProminent).disabled(results.isEmpty)
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var outputPreview: some View {
        ScrollView([.horizontal, .vertical]) {
            if format == .table {
                let rows = table.components(separatedBy: "\n")
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 5) {
                    ForEach(rows.prefix(40).indices, id: \.self) { index in
                        GridRow {
                            let cells = rows[index].components(separatedBy: "\t")
                            ForEach(cells.prefix(20).indices, id: \.self) { cell in
                                Text(verbatim: cells[cell]).lineLimit(1).fixedSize()
                            }
                        }
                    }
                }.font(.system(.callout, design: .monospaced)).padding(10)
                if rows.count > 40 || (rows.first?.components(separatedBy: "\t").count ?? 0) > 20 {
                    Text("Preview limited to 40 rows × 20 columns. Copying includes all rows.").font(.caption).padding(6)
                }
            } else {
                Text(verbatim: text).font(.system(.callout, design: .monospaced)).fixedSize().padding(10)
            }
        }
        .frame(height: 104)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
    }

    private func matchList(_ results: [Block], concealed: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(results.indices, id: \.self) { index in
                    HStack {
                        Text(verbatim: results[index].text).lineLimit(2)
                        Spacer()
                        Button("Copy Line") { copyText(results[index].text, concealed, false) }.controlSize(.small)
                    }
                }
            }.padding(10)
        }
        .frame(height: 96)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if results.isEmpty { Text("No matching lines").foregroundStyle(.secondary) } }
    }

    private func preview(_ results: [Block]) -> some View {
        GeometryReader { proxy in
            let width = CGFloat(scan.image.width)
            let height = CGFloat(scan.image.height)
            let scale = max(0, min((proxy.size.width - 20) / width, (proxy.size.height - 20) / height))
            Image(decorative: scan.image, scale: 1).resizable()
                .frame(width: width * scale, height: height * scale)
                .overlay(alignment: .topLeading) {
                    ForEach(results.indices, id: \.self) { index in
                        let rect = results[index].rect
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.yellow.opacity(0.45)).stroke(.orange, lineWidth: 1.5)
                            .frame(width: rect.width * scale + 4, height: rect.height * scale + 4)
                            .offset(x: rect.minX * scale - 2, y: rect.minY * scale - 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(.black.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var copyTitle: String {
        switch format {
        case .image: return "Copy Image"
        case .text: return "Copy Text"
        case .table: return "Copy Table"
        }
    }

    private func copy() {
        switch format {
        case .image: copyImage(sensitive)
        case .text: copyText(text, sensitive, false)
        case .table: copyText(table, sensitive, true)
        }
    }
}
