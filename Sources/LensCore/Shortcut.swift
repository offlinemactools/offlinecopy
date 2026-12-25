import AppKit
import Carbon

/// Registers only the exact requested shortcut via Carbon RegisterEventHotKey.
/// Requires ZERO Accessibility and ZERO Input Monitoring permissions.
@MainActor public final class Shortcut: NSObject {
    public struct Choice: Hashable {
        public let key: String
        public let useCommand: Bool
        public var display: String { (useCommand ? "⌘⇧" : "⌃⇧") + key }

        public init(key: String, useCommand: Bool) {
            self.key = key
            self.useCommand = useCommand
        }
    }

    private static let keyCodes: [String: Int] = [
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E,
        "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
        "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O,
        "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z
    ]

    public static let signature: OSType = 0x4F435059 // 'OCPY'
    private static var nextID: UInt32 = 0

    private let eventID: UInt32
    private let label: String
    private let keyPref: String
    private let modPref: String
    private let choices: [Choice]
    private let action: () -> Void
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: Choice
    private weak var submenu: NSMenu?

    public var title: String { hotKey == nil ? "Unavailable" : current.display }

    public init(id: String, defaultKey: String, useCommand: Bool = true, label: String, choices: [Choice], action: @escaping () -> Void) {
        Self.nextID += 1
        eventID = Self.nextID
        self.label = label
        self.choices = choices
        self.keyPref = "shortcut." + id + ".key"
        self.modPref = "shortcut." + id + ".useCommand"
        let savedKey = UserDefaults.standard.string(forKey: keyPref) ?? defaultKey
        let savedCmd = UserDefaults.standard.object(forKey: modPref) as? Bool ?? useCommand
        self.current = Choice(key: savedKey, useCommand: savedCmd)
        self.action = action
        super.init()

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &identifier
            ) == noErr, identifier.signature == Shortcut.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let pressed = identifier.id
            return MainActor.assumeIsolated {
                let shortcut = Unmanaged<Shortcut>.fromOpaque(userData).takeUnretainedValue()
                guard pressed == shortcut.eventID else { return OSStatus(eventNotHandledErr) }
                shortcut.action()
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        register()
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func register() {
        guard handler != nil, let code = Self.keyCodes[current.key] else { return }
        let id = EventHotKeyID(signature: Self.signature, id: eventID)
        var next: EventHotKeyRef?
        let modifiers = UInt32((current.useCommand ? cmdKey : controlKey) | shiftKey)
        if RegisterEventHotKey(UInt32(code), modifiers, id, GetApplicationEventTarget(), 0, &next) == noErr {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = next
        }
    }

    public func menu() -> NSMenuItem {
        let item = NSMenuItem(title: "\(label) Shortcut: \(title)", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for option in choices {
            let choice = menu.addItem(withTitle: option.display, action: #selector(change(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = option
            choice.state = option == current && hotKey != nil ? .on : .off
        }
        item.submenu = menu
        submenu = menu
        return item
    }

    @objc private func change(_ sender: NSMenuItem) {
        guard let chosen = sender.representedObject as? Choice, chosen != current || hotKey == nil else { return }
        let old = current, previous = hotKey
        current = chosen
        register()
        if hotKey == previous {
            current = old
            let alert = NSAlert()
            alert.messageText = "Shortcut already in use"
            alert.informativeText = "\(chosen.display) is used by another app. Choose a different shortcut."
            alert.runModal()
            return
        }
        UserDefaults.standard.set(chosen.key, forKey: keyPref)
        UserDefaults.standard.set(chosen.useCommand, forKey: modPref)
        for item in submenu?.items ?? [] { item.state = item === sender ? .on : .off }
        submenu?.supermenu?.items.first(where: { $0.submenu === submenu })?.title = "\(label) Shortcut: \(title)"
    }
}
