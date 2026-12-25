import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LensCore
import CopyStore

@main
@MainActor
final class OfflineCopyApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = OfflineCopyApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private var history = History()
    private var storageWarning: String?
    private lazy var clipboard = Clipboard(history)
    private lazy var status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    private static let captureShortcutChoices: [Shortcut.Choice] = [
        .init(key: "2", useCommand: true),
        .init(key: "1", useCommand: true),
        .init(key: "X", useCommand: true),
        .init(key: "E", useCommand: true),
        .init(key: "C", useCommand: false),
        .init(key: "S", useCommand: false),
        .init(key: "X", useCommand: false),
        .init(key: "2", useCommand: false)
    ]

    private static let historyShortcutChoices: [Shortcut.Choice] = [
        .init(key: "V", useCommand: true),
        .init(key: "H", useCommand: true),
        .init(key: "B", useCommand: true),
        .init(key: "V", useCommand: false),
        .init(key: "H", useCommand: false),
        .init(key: "B", useCommand: false)
    ]

    private lazy var captureShortcut = Shortcut(
        id: "CaptureScreen",
        defaultKey: "2",
        useCommand: true,
        label: "Capture",
        choices: Self.captureShortcutChoices
    ) { [weak self] in
        self?.captureScreenSelection()
    }

    private lazy var historyShortcut = Shortcut(
        id: "ClipboardHistory",
        defaultKey: "V",
        useCommand: true,
        label: "History",
        choices: Self.historyShortcutChoices
    ) { [weak self] in
        self?.openHistory()
    }

    private var window: LensWindow?
    private var capturing = false
    private var feedback: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let savedLimit = UserDefaults.standard.integer(forKey: "historyCapacity")
        do {
            history = try History.persistent(capacity: savedLimit)
            history.onFailure = { [weak self] error in self?.storageFailed(error) }
        } catch {
            history = History(capacity: savedLimit)
            storageWarning = "History is in memory only. " + error.localizedDescription
        }
        installWindowCommands()
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        showStatus()
        _ = captureShortcut
        _ = historyShortcut

        clipboard.paused = UserDefaults.standard.bool(forKey: "pauseHistory")
        if UserDefaults.standard.object(forKey: "saveCopiedImages") != nil {
            clipboard.saveCopiedImages = UserDefaults.standard.bool(forKey: "saveCopiedImages")
        }
        clipboard.onOversize = { [weak self] in
            self?.showStatus("exclamationmark.circle", "Still on clipboard · over 8 MiB history limit", briefly: true)
        }
        history.onCapacityBlocked = { [weak self] in
            self?.showStatus("exclamationmark.circle", "Not saved · check history limit and pins", briefly: true)
        }
        clipboard.start()
        history.startClassification()
        if storageWarning != nil { showStorageWarning() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        clipboard.poll()
        guard history.isImporting else { return .terminateNow }
        Task {
            await history.finishImports()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func storageFailed(_ error: Error) {
        guard storageWarning == nil else { return }
        clipboard.paused = true
        storageWarning = "The history change was not saved. Recording is paused. " + error.localizedDescription
        Task { @MainActor in self.showStorageWarning() }
    }

    @objc private func showStorageWarning() {
        let alert = NSAlert()
        alert.messageText = "History storage unavailable"
        alert.informativeText = storageWarning ?? ""
        alert.runModal()
    }

    private func limitMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "History Limit · \(history.capacity)", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for number in History.limits {
            let choice = menu.addItem(withTitle: "\(number) items", action: #selector(changeLimit(_:)), keyEquivalent: "")
            choice.tag = number
            choice.target = self
            choice.state = history.capacity == number ? .on : .off
        }
        item.submenu = menu
        return item
    }

    @objc private func changeLimit(_ sender: NSMenuItem) {
        let limit = sender.tag
        if limit < history.pinnedCount {
            let alert = NSAlert()
            alert.messageText = "Too many pinned items"
            alert.informativeText = "Unpin at least \(history.pinnedCount - limit) items before choosing this limit."
            alert.runModal()
            return
        }
        if limit < history.savedCount {
            let alert = NSAlert()
            alert.messageText = "Reduce history to \(limit) items?"
            alert.informativeText = "This removes \(history.savedCount - limit) oldest unpinned entries. Pinned items are kept."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Remove Older Items")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        if history.setCapacity(limit) {
            UserDefaults.standard.set(limit, forKey: "historyCapacity")
            if window?.selection != nil { window?.close() }
        }
    }

    @objc private func toggleHistory() {
        clipboard.paused.toggle()
        UserDefaults.standard.set(clipboard.paused, forKey: "pauseHistory")
    }

    @objc private func toggleSaveImages() {
        clipboard.poll()
        clipboard.saveCopiedImages.toggle()
        UserDefaults.standard.set(clipboard.saveCopiedImages, forKey: "saveCopiedImages")
    }

    @objc private func openScreenSettings() {
        DirectCapture.openSettings()
    }

    @objc private func openStudioWebsite() {
        if let url = URL(string: "https://offlinemactools.com") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showStatus(_ symbol: String = "text.viewfinder", _ message: String = "OfflineCopy", briefly: Bool = false) {
        feedback?.cancel()
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: message)
        status.button?.toolTip = message
        if briefly {
            feedback = Task {
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { showStatus() }
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false

        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.sectionHeader(title: capturing ? "Reading text…" : "OfflineCopy"))
        if !capturing {
            add("Capture Text from Screen…   \(captureShortcut.title)", "viewfinder", #selector(selectArea))
            add("Copy Text from Image…", "photo.badge.plus", #selector(pickImageFile))
            if clipboard.currentImage() != nil {
                add("Copy Text from Clipboard Image", "doc.text.viewfinder", #selector(scanClipboardImage))
            }
            add("Search Full Screen…", "rectangle.and.text.magnifyingglass", #selector(searchFullScreen))
            menu.addItem(.separator())
            add("Clipboard History…   \(historyShortcut.title)", "clock.arrow.circlepath", #selector(openHistory))
            menu.addItem(limitMenu())
            add("Save Copied Images", "photo", #selector(toggleSaveImages))
            menu.items.last?.state = clipboard.saveCopiedImages ? .on : .off
            if storageWarning != nil {
                add("History Storage Warning…", "exclamationmark.triangle", #selector(showStorageWarning))
            }
            add(clipboard.paused ? "Resume History" : "Pause History", clipboard.paused ? "play" : "pause", #selector(toggleHistory))
        }
        menu.addItem(.separator())
        menu.addItem(captureShortcut.menu())
        menu.addItem(historyShortcut.menu())
        menu.addItem(.separator())
        add("Privacy & About OfflineCopy…", "lock.shield", #selector(openAbout))
        add("More Offline Mac Tools…", "sparkles", #selector(openStudioWebsite))
        menu.addItem(withTitle: "Quit OfflineCopy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc private func selectArea() { captureScreenSelection() }
    @objc private func searchFullScreen() { captureFullScreen() }

    @objc private func pickImageFile() {
        guard !capturing else { return }
        window?.close()
        let panel = NSOpenPanel()
        panel.title = "Choose an Image to Copy Text From"
        panel.allowedContentTypes = InteractiveCapture.supportedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanImageURLs([url])
    }

    @objc private func scanClipboardImage() {
        guard !capturing, let image = clipboard.currentImage() else { return }
        scanImage(image)
    }

    private func scanImageURLs(_ urls: [URL]) {
        guard !capturing, let url = urls.first else { return }
        capturing = true
        window?.close()
        showStatus("text.viewfinder", "Reading text from image…")
        Task {
            defer { capturing = false }
            do {
                let scan = try await Lens.scan(url: url)
                finishScanCopy(scan)
            } catch {
                showStatus()
                showErrorSheet(title: "Could not read image", message: error.localizedDescription, offerScreenSettings: false)
            }
        }
    }

    private func scanImage(_ image: CGImage) {
        guard !capturing else { return }
        capturing = true
        window?.close()
        showStatus("text.viewfinder", "Reading text from image…")
        Task {
            defer { capturing = false }
            do {
                let scan = try await Lens.scan(image)
                finishScanCopy(scan)
            } catch {
                showStatus()
                showErrorSheet(title: "Could not read image", message: error.localizedDescription, offerScreenSettings: false)
            }
        }
    }

    private func captureScreenSelection() {
        guard !capturing else { return }
        capturing = true
        window?.close()
        showStatus("viewfinder", "Select an area on screen…")
        Task {
            defer { capturing = false }
            do {
                guard let scan = try await InteractiveCapture.captureSelection() else {
                    showStatus("xmark.circle", "Capture canceled", briefly: true)
                    return
                }
                finishScanCopy(scan)
            } catch {
                showStatus()
                showErrorSheet(title: "Could not capture screen selection", message: error.localizedDescription, offerScreenSettings: true)
            }
        }
    }

    private func captureFullScreen() {
        guard !capturing else { return }
        capturing = true
        window?.close()
        NSApp.unhideWithoutActivation()
        showStatus("viewfinder", "Scanning screen…")
        Task {
            defer { capturing = false }
            do {
                try await Task.sleep(for: .milliseconds(180))
                guard let scan = try await DirectCapture.capture(fullScreen: true) else {
                    showStatus("xmark.circle", "Capture canceled", briefly: true)
                    return
                }
                showStatus()
                present("OfflineCopy · Search Screen", width: 820, height: 620) {
                    CaptureReview(scan: scan, fullScreen: true, copyText: self.copyText) { sensitive in
                        guard self.clipboard.copyImage(scan.image, sensitive: sensitive) else { return self.copyFailed() }
                        self.didCopy(message: "Copied image. Press ⌘V to paste.")
                    }
                }
            } catch {
                showStatus()
                let isPermission: Bool
                if case DirectCapture.Failure.permission = error { isPermission = true } else { isPermission = false }
                showErrorSheet(title: "Could not scan full screen", message: error.localizedDescription, offerScreenSettings: isPermission)
            }
        }
    }

    private func finishScanCopy(_ scan: Scan) {
        guard clipboard.copy(scan) else { showStatus(); return copyFailed() }
        if scan.text.isEmpty {
            didCopy(message: "No text found. Copied image instead.")
        } else if scan.isTable {
            didCopy(message: "Copied table. Press ⌘V to paste.")
        } else {
            didCopy(message: "Copied text. Press ⌘V to paste.")
        }
    }

    private func showErrorSheet(title: String, message: String, offerScreenSettings: Bool) {
        present("OfflineCopy", width: 450, height: 220) {
            VStack(spacing: 14) {
                Label(title, systemImage: "exclamationmark.triangle").font(.headline)
                Text(message)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("Close") { self.window?.close() }.keyboardShortcut(.cancelAction)
                    Button("Choose Image…") { self.pickImageFile() }
                    if offerScreenSettings {
                        Button("Open Settings") { self.openScreenSettings() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
        }
    }

    private func copyText(_ text: String, sensitive: Bool, asTable: Bool) {
        guard clipboard.copyText(text, sensitive: sensitive, asTable: asTable) else { return copyFailed() }
        didCopy(message: asTable ? "Copied table. Press ⌘V to paste." : "Copied. Press ⌘V to paste.")
    }

    private func copyFailed() {
        let alert = NSAlert()
        alert.messageText = "Could not write to the clipboard"
        alert.informativeText = "Please try copying again."
        alert.runModal()
    }

    private func didCopy(message: String = "Copied. Press ⌘V to paste.") {
        if let window {
            window.close()
            NSApp.hide(nil)
        }
        showStatus("checkmark.circle.fill", message, briefly: true)
        ToastHUD.shared.show(message)
    }

    @objc private func openAbout() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let path = history.storageURL?.path ?? "In memory only"
        present("Privacy & About OfflineCopy", width: 500, height: 455) {
            AboutPrivacyView(
                version: version,
                storagePath: path,
                savedCount: self.history.savedCount,
                onRevealStorage: {
                    if let url = self.history.storageURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                },
                onClose: { self.window?.close() }
            )
        }
    }

    @objc private func openHistory() {
        guard !capturing, NSApp.modalWindow == nil else { return }
        guard window?.attachedSheet == nil else { return }
        if window?.shouldToggleClosed == true { window?.close(); NSApp.hide(nil); return }
        clipboard.poll()
        let selection = HistorySelection(
            history: history,
            copy: { [weak self] clip, format in
                guard let self else { return }
                guard self.clipboard.restore(clip, as: format) else { return self.copyFailed() }
                self.didCopy(message: "Copied. Press ⌘V to paste.")
            },
            onCaptureScreen: { [weak self] in self?.captureScreenSelection() },
            onPickImage: { [weak self] in self?.pickImageFile() },
            onDropImageURLs: { [weak self] urls in self?.scanImageURLs(urls) },
            onExtractImageText: { [weak self] image in self?.scanImage(image) },
            onOpenAbout: { [weak self] in self?.openAbout() }
        )
        let height = CGFloat(130 + 36 * min(9, max(4, selection.clips.count)))
        let title = clipboard.paused ? "OfflineCopy · History Paused" : "OfflineCopy · Clipboard History"
        present(title, width: 560, height: height, selection: selection) {
            HistoryView(model: selection)
        }
    }

    private func present<Content: View>(
        _ title: String,
        width: CGFloat,
        height: CGFloat,
        selection: HistorySelection? = nil,
        @ViewBuilder content: () -> Content
    ) {
        window?.close()
        let panel = LensWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.selection = selection
        if selection != nil {
            panel.level = .floating
            panel.animationBehavior = .none
        }
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.tabbingMode = .disallowed
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: content())
        host.sizingOptions = []
        panel.contentView = host
        panel.contentMinSize = NSSize(width: min(480, width), height: min(360, height))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: max(area.minX, area.midX - panel.frame.width / 2),
                y: area.midY - min(area.height, panel.frame.height) / 2
            ))
        } else {
            panel.center()
        }
        window = panel
        NSApp.unhideWithoutActivation()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard let panel = window, panel.selection != nil, panel.selection?.confirmingClear == false,
              panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let panel = notification.object as? LensWindow, panel.selection != nil else { return }
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let panel, panel === self?.window, !panel.isKeyWindow,
                  panel.attachedSheet == nil, panel.selection?.confirmingClear == false,
                  NSApp.modalWindow == nil else { return }
            panel.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? LensWindow, panel === window else { return }
        window = nil
    }

    private func installWindowCommands() {
        let main = NSMenu()
        let app = NSMenu()
        main.addItem(withTitle: "OfflineCopy", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "Privacy & About OfflineCopy…", action: #selector(openAbout), keyEquivalent: "")
        app.addItem(withTitle: "Quit OfflineCopy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "Edit")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let help = NSMenu(title: "Help")
        main.addItem(withTitle: "Help", action: nil, keyEquivalent: "").submenu = help
        help.addItem(withTitle: "More Offline Mac Tools", action: #selector(openStudioWebsite), keyEquivalent: "")

        NSApp.mainMenu = main
    }
}
