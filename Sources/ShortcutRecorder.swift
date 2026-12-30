import AppKit
import Carbon
import SwiftUI

struct RecordedShortcut: Equatable {
    private static let supported: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]
    let key: UInt16
    let modifiers: UInt64

    init?(settings: [String: NSNumber]?) {
        guard let key = settings?["key"], let flags = settings?["modifiers"] else { return nil }
        self.key = key.uint16Value
        modifiers = flags.uint64Value
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown, event.keyCode <= 127 else { return nil }
        key = event.keyCode
        let flags = event.modifierFlags.intersection(Self.supported)
        // macOS also sets Fn on navigation and function keys without the physical modifier.
        modifiers = UInt64((Self.intrinsicFunctionKeys.contains(key) ? flags.subtracting(.function) : flags).rawValue)
    }

    var title: String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"), (.function, "fn")]
        return (symbols.filter { flags.contains($0.0) }.map(\.1) + [keyTitle]).joined(separator: " ")
    }

    private static let functionCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    private static let intrinsicFunctionKeys = Set(functionCodes + [114, 115, 116, 117, 119, 121, 123, 124, 125, 126])

    private static let specialKeys: [UInt16: String] = {
        var keys: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋", 76: "⌤", 114: "Help",
            115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        for (index, code) in functionCodes.enumerated() { keys[code] = "F\(index + 1)" }
        return keys
    }()

    private var keyTitle: String {
        if let special = Self.specialKeys[key] { return special }
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() ??
            TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
            if let bytes = CFDataGetBytePtr(data) {
                let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
                var deadKey: UInt32 = 0
                var characters = [UniChar](repeating: 0, count: 8)
                var count = 0
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDisplay), 0,
                                            UInt32(LMGetKbdType()), 1 << kUCKeyTranslateNoDeadKeysBit,
                                            &deadKey, characters.count, &count, &characters)
                if status == noErr && count > 0 {
                    return String(decoding: characters.prefix(count), as: UTF16.self).uppercased()
                }
            }
        }
        return String(localized: "Key \(Int(key))")
    }
}

final class ShortcutDraft: ObservableObject {
    @Published var shortcut: RecordedShortcut?
    init(_ shortcut: RecordedShortcut?) { self.shortcut = shortcut }
}

struct ShortcutRecorder: View {
    let store: TLSettingsStore
    let save: (RecordedShortcut) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: ShortcutDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcut").font(.headline)
            ShortcutField(shortcut: $draft.shortcut).frame(height: 30)
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    if let shortcut = draft.shortcut { save(shortcut); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.shortcut == nil)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { store.recordingShortcut = true }
        .onDisappear { store.recordingShortcut = false }
    }
}

private struct ShortcutField: NSViewRepresentable {
    @Binding var shortcut: RecordedShortcut?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = ShortcutTextField()
        field.isEditable = false
        field.isSelectable = false
        field.isBezeled = true
        field.drawsBackground = true
        field.alignment = .center
        field.setAccessibilityLabel(String(localized: "Press a keyboard shortcut"))
        context.coordinator.field = field
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator = context.coordinator] event in
            guard let coordinator, let field = coordinator.field, let window = field.window,
                  event.window === window, window.firstResponder === field else { return event }
            // Keep Tab and Shift-Tab available for moving focus to the sheet buttons.
            if event.keyCode == 48 && event.modifierFlags.intersection([.command, .option, .control, .function]).isEmpty {
                return event
            }
            if !event.isARepeat, let shortcut = RecordedShortcut(event: event) { coordinator.record?(shortcut) }
            return nil
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.record = { shortcut = $0 }
        field.placeholderString = String(localized: "Press a keyboard shortcut")
        field.stringValue = shortcut?.title ?? ""
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        (field as? ShortcutTextField)?.stopCapturing()
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
    }

    final class Coordinator {
        weak var field: NSTextField?
        var monitor: Any?
        var record: ((RecordedShortcut) -> Void)?
    }

    private final class ShortcutTextField: NSTextField {
        private var hotKeyMode: UnsafeMutableRawPointer?

        override var acceptsFirstResponder: Bool { true }
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { startCapturing() }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { stopCapturing() }
            return resigned
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopCapturing()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                                   name: NSWindow.didResignKeyNotification, object: window)
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        @objc private func windowBecameKey() {
            if window?.firstResponder === self { startCapturing() }
        }

        @objc private func windowResignedKey() { stopCapturing() }

        private func startCapturing() {
            guard window?.isKeyWindow == true, hotKeyMode == nil else { return }
            // AppKit still receives the key locally, including symbolic shortcuts like screenshots.
            hotKeyMode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabledExceptUniversalAccess))
        }

        func stopCapturing() {
            if let hotKeyMode { PopSymbolicHotKeyMode(hotKeyMode) }
            hotKeyMode = nil
        }

        deinit { stopCapturing() }

        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    }
}
