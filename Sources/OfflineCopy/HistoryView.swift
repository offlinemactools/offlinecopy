import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CopyStore
import LensCore

struct SearchField: View {
    let prompt: String
    @Binding var query: String
    @FocusState private var searching: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $query).textFieldStyle(.plain).focused($searching)
            if !query.isEmpty {
                Button { query = ""; searching = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .onAppear { searching = true }
    }
}

@MainActor final class HistorySelection: ObservableObject {
    let history: History
    let copy: (Clip, Clip.Format) -> Void
    let onCaptureScreen: () -> Void
    let onPickImage: () -> Void
    let onDropImageURLs: ([URL]) -> Void
    let onExtractImageText: (CGImage) -> Void
    let onOpenAbout: () -> Void

    @Published private(set) var variant = 0
    @Published private(set) var column: Int?
    @Published var query = "" { didSet { reload() } }
    @Published private(set) var clips: [Clip] = []
    @Published private(set) var index = 0
    @Published var confirmingClear = false

    var selected: Clip? { clips.indices.contains(index) ? clips[index] : nil }
    var formats: [Clip.Format] { selected?.formats ?? [] }

    init(
        history: History,
        copy: @escaping (Clip, Clip.Format) -> Void,
        onCaptureScreen: @escaping () -> Void = {},
        onPickImage: @escaping () -> Void = {},
        onDropImageURLs: @escaping ([URL]) -> Void = { _ in },
        onExtractImageText: @escaping (CGImage) -> Void = { _ in },
        onOpenAbout: @escaping () -> Void = {}
    ) {
        self.history = history
        self.copy = copy
        self.onCaptureScreen = onCaptureScreen
        self.onPickImage = onPickImage
        self.onDropImageURLs = onDropImageURLs
        self.onExtractImageText = onExtractImageText
        self.onOpenAbout = onOpenAbout
        reload()
    }

    func stepColumn(_ step: Int) {
        guard let count = selected?.columnCount, count > 1 else { return }
        let previous = column ?? (step > 0 ? -1 : 0)
        column = (previous + step + count) % count
    }

    func cycleFormat() {
        if column != nil { column = nil; variant = 0; return }
        if !formats.isEmpty { variant = (variant + 1) % formats.count }
    }

    func choose(_ row: Int) {
        guard clips.indices.contains(row) else { return }
        let clip = clips[row]
        if row == index, let column { copy(clip, .column(column)); return }
        let options = clip.formats
        guard let first = options.first else { return }
        copy(clip, row == index && options.indices.contains(variant) ? options[variant] : first)
    }

    private func reload() {
        column = nil; variant = 0
        index = 0
        clips = history.search(query)
    }

    func refreshLabels() {
        let previous = selected
        clips = history.search(query)
        if let previous, let position = clips.firstIndex(where: { $0.id == previous.id }) {
            index = position
            if previous.formats != formats { variant = 0; column = nil }
        } else { index = 0; variant = 0; column = nil }
    }

    func togglePin(_ id: UUID) {
        if history.togglePin(id) { refreshLabels() }
    }

    func remove(_ id: UUID) {
        column = nil; variant = 0
        guard history.remove(id) else { return }
        clips.removeAll { $0.id == id }
        index = min(index, max(0, clips.count - 1))
    }

    func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !confirmingClear else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .shift, .option])
        if flags == .command, let number = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(number) {
            if clips.indices.contains(number - 1) { choose(number - 1) } else { NSSound.beep() }
            return true
        }
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p": if let selected, !event.isARepeat { togglePin(selected.id) }
            case "[": stepColumn(-1)
            case "]": stepColumn(1)
            default: return false
            }
            return true
        }
        if flags == .shift, event.keyCode == 36 || event.keyCode == 76 {
            if let selected, formats.contains(.text) { copy(selected, .text) }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 125: column = nil; variant = 0; index = min(index + 1, max(clips.count - 1, 0))
        case 126: column = nil; variant = 0; index = max(0, index - 1)
        case 48: cycleFormat()
        case 36, 76: choose(index)
        default: return false
        }
        return true
    }
}

/// Handles local keyboard navigation inside the window only.
/// Uses zero global event monitors (zero Input Monitoring, zero Accessibility).
final class LensWindow: NSWindow {
    var selection: HistorySelection?

    var shouldToggleClosed: Bool {
        selection != nil && Self.isPresented(
            active: NSApp.isActive,
            key: isKeyWindow,
            visible: isVisible,
            minimized: isMiniaturized,
            currentSpace: isOnActiveSpace
        )
    }

    static func isPresented(active: Bool, key: Bool, visible: Bool, minimized: Bool, currentSpace: Bool) -> Bool {
        active && key && visible && !minimized && currentSpace
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           selection?.handle(event) == true { return }
        super.sendEvent(event)
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistorySelection
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                SearchField(prompt: "Search history, #pinned, #table, #image…", query: $model.query)
                Button {
                    model.onCaptureScreen()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "viewfinder").foregroundStyle(Color.accentColor)
                        Text("Screen").foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .help("Capture text from screen")

                Button {
                    model.onPickImage()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.badge.plus").foregroundStyle(Color.accentColor)
                        Text("Image").foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .help("Copy text from an image file (no permissions needed)")
            }

            if model.clips.isEmpty {
                if model.query.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 28, weight: .regular))
                            .foregroundStyle(Color.accentColor)
                        Text("No copies yet")
                            .font(.headline)
                        Text("Copy text or images in any app, click Screen above, or drop an image here to copy its text. Password manager items are skipped.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 16)
                } else if ["password", "passwords", "pwd", "#password"].contains(model.query.lowercased()) {
                    ContentUnavailableView(
                        "No matching sensitive items",
                        systemImage: "lock",
                        description: Text("Password managers mark copies private so OfflineCopy skips them automatically.")
                    )
                } else {
                    ContentUnavailableView.search(text: model.query)
                }
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                                row(clip, index: index).id(clip.id)
                            }
                        }
                    }
                    .onChange(of: model.index) { scroll(reader) }
                    .onChange(of: model.query) { scroll(reader) }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Text("↩ Copy · ⌘V Paste")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("↑↓ Select · ⇧↩ Plain text · ⌘P Pin · Drop any image to copy its text")
                if model.formats.count > 1, model.formats.indices.contains(model.variant) {
                    Button(model.column == nil ? "Tab · " + model.formats[model.variant].title : "Tab · Reset") {
                        model.cycleFormat()
                    }
                    .help(model.formats.map(\.title).joined(separator: " → "))
                }
                if let count = model.selected?.columnCount, count > 1 {
                    Button(model.column.map { "Col \($0 + 1)/\(count)" } ?? "Column ⌘]") {
                        model.stepColumn(1)
                    }
                    .help("⌘[ Previous column · ⌘] Next column · ↩ Copy just this column")
                }
                Spacer()
                Button {
                    model.onOpenAbout()
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .help("Privacy & About OfflineCopy")
                Button("Clear…") { model.confirmingClear = true }
                    .disabled(model.history.search("").isEmpty)
                Button("Close") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    )
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop image to copy its text")
                                .font(.headline)
                        }
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(6)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: History.tagsUpdated)) { note in
            if (note.object as? History) === model.history { model.refreshLabels() }
        }
        .alert("Clear all history?", isPresented: $model.confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) { model.history.clear(); model.query = "" }
        } message: {
            Text("This removes all saved items, including pinned items. Your current system clipboard stays untouched.")
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolved: URL?
                if let data = item as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolved = url
                } else {
                    resolved = nil
                }
                guard let url = resolved, InteractiveCapture.isSupportedImageURL(url) else { return }
                Task { @MainActor in
                    model.onDropImageURLs([url])
                }
            }
        }
        return true
    }

    private func scroll(_ reader: ScrollViewProxy) {
        if model.clips.indices.contains(model.index) { reader.scrollTo(model.clips[model.index].id) }
    }

    private func row(_ clip: Clip, index: Int) -> some View {
        HStack(spacing: 8) {
            Button { model.choose(index) } label: {
                HStack(spacing: 9) {
                    if clip.isPrivate {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .leading)
                    } else {
                        Text(clip.tags.first ?? clip.kind)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: 66, alignment: .leading)
                            .help(clip.labels.joined(separator: " · "))
                        if let image = clip.image {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 32, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    Text(verbatim: clip.preview)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    if clip.isCapture {
                        Text("Captured")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if index < 9 {
                        Text("⌘\(index + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let image = clip.image, clip.text.isEmpty {
                Button { model.onExtractImageText(image) } label: {
                    Image(systemName: "text.viewfinder")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.borderless)
                .help("Copy text from this image")
            }

            if !clip.sessionOnly {
                Button { model.togglePin(clip.id) } label: {
                    Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                        .font(.caption)
                        .foregroundStyle(clip.isPinned ? Color.accentColor : .secondary)
                }
                .buttonStyle(.borderless)
                .help(clip.isPinned ? "Unpin (⌘P)" : "Pin item (⌘P)")
            }

            Button { model.remove(clip.id) } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove from history")
        }
        .padding(.horizontal, 9)
        .frame(height: 34)
        .background(index == model.index ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7))
    }
}
