import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

private let settingsChanged = Notification.Name("PadvergeSettingsDidChange")

func openAccessibilitySettings() {
    guard let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
    NSWorkspace.shared.open(pane)
}

func requestTrackpadAccessibility() {
    if !TLAccessibilityAccess(true) { openAccessibilitySettings() }
}

private enum SettingsTab: String, CaseIterable {
    case general, trackpad, exceptions
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .trackpad: String(localized: "Trackpad")
        case .exceptions: String(localized: "Exceptions")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .trackpad: "trackpad"
        case .exceptions: "app.badge"
        }
    }
    var identifier: NSToolbarItem.Identifier { .init(rawValue) }
}

private struct ShortcutTarget: Identifiable {
    let corner: TLCorner
    let gesture: TLCornerGesture
    let draft: ShortcutDraft
    var id: Int { corner.rawValue * 3 + gesture.rawValue }
}

private final class SettingsModel: ObservableObject {
    let store = TLSettingsStore.shared
    let launchLanguage = TLSettingsStore.shared.applicationLanguage
    @Published var tab = SettingsTab.general
    @Published var selected: Region?
    @Published var shortcutTarget: ShortcutTarget?
    @Published var exceptionSelection: String?
    @Published var invalidException = false
    @Published var hovered: Region?
    let zoneEditor = ZoneEditorModel()
    @Published var editZones = false
    @Published var confirmReset = false
    @Published var selectionError = false
    @Published var loginStatus = SMAppService.mainApp.status
    @Published var loginError: String?
    @Published var restartError = false
    @Published var permissionGranted = TLAccessibilityAccess(false)

    func restartApplication() {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for normal termination so that only one process handles trackpad input.
        helper.arguments = ["-c", """
            attempts=0
            while kill -0 "$1" 2>/dev/null; do
                [ "$attempts" -lt 100 ] || exit 1
                attempts=$((attempts + 1))
                sleep 0.1
            done
            exec /usr/bin/open -a "$2" --args --show-settings-after-restart
            """, "restart-padverge", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do {
            try helper.run()
            NSApp.terminate(nil)
        } catch {
            restartError = true
        }
    }

    func refreshSystemState() {
        loginStatus = SMAppService.mainApp.status
        permissionGranted = TLAccessibilityAccess(false)
        if loginStatus == .enabled { loginError = nil }
    }

    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            if SMAppService.mainApp.status != .requiresApproval {
                loginError = error.localizedDescription
            }
        }
        refreshSystemState()
    }

    func binding<Value>(_ keyPath: ReferenceWritableKeyPath<TLSettingsStore, Value>) -> Binding<Value> {
        Binding(get: { self.store[keyPath: keyPath] }, set: { self.store[keyPath: keyPath] = $0 })
    }

    func openAccessibility() {
        openAccessibilitySettings()
    }
}

@MainActor
@objc(TLSettingsWindow)
final class SettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate {
    private static let shared = SettingsWindow()
    private let model = SettingsModel()
    private var window: NSWindow?
    private var permissionWindow: NSWindow?
    private var onboarding: OnboardingWindow?
    private var presentationID = 0
    private var settingsOpen = false
    private static let preferredContentSize = NSSize(width: 736, height: 556)
    private static let dockIcon = Bundle.main.url(forResource: "Padverge", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    @objc(showAtLaunchWithAccess:requestedSettings:)
    static func showAtLaunch(hasAccess: Bool, requestedSettings: Bool) {
        shared.presentRequestedWindow(hasAccess: hasAccess, requestedSettings: requestedSettings, on: NSScreen.main)
    }

    @objc static func showOnPointerDisplay() {
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        shared.presentRequestedWindow(hasAccess: TLAccessibilityAccess(false), requestedSettings: true, on: display)
    }

    @objc static func reopenFromWorkspace() {
        shared.presentRequestedWindow(hasAccess: TLAccessibilityAccess(false), requestedSettings: true,
                                      on: NSScreen.main, activate: false)
    }

    @objc static func accessDidChange(_ granted: Bool) {
        if !shared.model.store.hasCompletedOnboarding {
            guard let onboarding = shared.onboarding else { return }
            onboarding.model.updateAccess(granted)
            if granted && onboarding.model.step == .permission {
                shared.presentForegroundWindow(onboarding.window, activate: true)
            }
        } else if granted {
            shared.permissionWindow?.close()
        } else {
            shared.presentPermissionWindow()
        }
    }

    private func presentRequestedWindow(hasAccess: Bool, requestedSettings: Bool, on screen: NSScreen?, activate: Bool = true) {
        switch TLWindowForLaunch(model.store.hasCompletedOnboarding, hasAccess, requestedSettings) {
        case .onboarding:
            if onboarding == nil {
                let display = screen ?? NSScreen.main ?? NSScreen.screens.first
                let available = display?.visibleFrame ?? NSRect(x: 0, y: 0, width: 760, height: 580)
                let config = OnboardingWindow(hasAccess: hasAccess, surface: model.store.trackpadSurfaceSize,
                                              available: available) { [weak self] in self?.finishOnboarding() }
                config.window.delegate = self
                onboarding = config
            }
            if let onboarding { presentForegroundWindow(onboarding.window, activate: activate) }
        case .permission: presentPermissionWindow(activate: activate)
        case .settings: present(on: screen, activate: activate)
        default: break
        }
    }

    private func finishOnboarding() {
        guard let onboarding else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            onboarding.window.animator().alphaValue = 0
        } completionHandler: { [weak self, weak onboarding] in
            DispatchQueue.main.async {
                guard let self, let onboarding, self.onboarding === onboarding else { return }
                let granted = TLAccessibilityAccess(false)
                guard granted, onboarding.model.step == .permission else {
                    onboarding.window.alphaValue = 1
                    onboarding.model.updateAccess(granted)
                    return
                }
                let display = onboarding.window.screen ?? NSScreen.main
                self.model.store.hasCompletedOnboarding = true
                // Mark Settings as open before closing the welcome window so the app stays regular.
                self.present(on: display, tab: .trackpad)
                onboarding.window.close()
            }
        }
    }

    @objc static func installApplicationMenu() {
        let main = NSMenu()
        func addMenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            main.addItem(item)
            item.submenu = submenu
            return submenu
        }

        let app = addMenu("Padverge")
        app.addItem(withTitle: String(localized: "About Padverge"),
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: String(localized: "Settings…"),
                                   action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = shared

        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide Padverge"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = app.addItem(withTitle: String(localized: "Hide Others"),
                                     action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let closeSettings = app.addItem(withTitle: String(localized: "Close Settings"),
                                        action: #selector(closeSettingsFromMenu), keyEquivalent: "q")
        closeSettings.target = shared

        let file = addMenu(String(localized: "File"))
        let close = file.addItem(withTitle: String(localized: "Close Window"),
                                 action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.target = nil

        let edit = addMenu(String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = addMenu(String(localized: "Window"))
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: String(localized: "Bring All to Front"),
                       action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc private func openSettingsFromMenu() {
        Self.showOnPointerDisplay()
    }

    @objc private func closeSettingsFromMenu() {
        if let onboarding {
            onboarding.window.close()
            return
        }
        if let permissionWindow, permissionWindow.isKeyWindow || !settingsOpen {
            permissionWindow.close()
            return
        }
        guard settingsOpen, let window else { return }
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
        window.close()
    }

    private func presentPermissionWindow(activate: Bool = true) {
        if permissionWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
            )
            window.title = String(localized: "Padverge needs permission")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = .windowBackgroundColor
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: PermissionRequiredView())
            permissionWindow = window
        }
        guard let permissionWindow else { return }
        if !permissionWindow.isVisible, let display = NSScreen.main ?? NSScreen.screens.first {
            permissionWindow.contentView?.layoutSubtreeIfNeeded()
            let fittingSize = permissionWindow.contentView?.fittingSize ?? permissionWindow.frame.size
            let preferredFrame = permissionWindow.frameRect(forContentRect: NSRect(origin: .zero, size: fittingSize))
            permissionWindow.setFrame(Self.centeredFrame(size: preferredFrame.size, in: display.visibleFrame), display: false)
        }
        presentForegroundWindow(permissionWindow, activate: activate)
    }

    private func present(on screen: NSScreen?, tab: SettingsTab = .general, activate: Bool = true) {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: Self.preferredContentSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = String(localized: "Padverge Settings")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.toolbarStyle = .preference
            let toolbar = NSToolbar(identifier: "Padverge.Settings")
            toolbar.delegate = self
            toolbar.displayMode = .iconAndLabel
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            toolbar.selectedItemIdentifier = model.tab.identifier
            let hosting = NSHostingView(rootView: SettingsView(model: model))
            // The window owns its size, independently of each tab’s ideal size.
            hosting.sizingOptions = []
            window.contentView = hosting
            self.window = window
        }
        guard let window else { return }
        if !settingsOpen {
            model.tab = tab
            window.toolbar?.selectedItemIdentifier = tab.identifier
            if let display = screen ?? NSScreen.main ?? NSScreen.screens.first {
                center(window, in: display.visibleFrame)
            }
        }

        settingsOpen = true
        model.refreshSystemState()
        presentForegroundWindow(window, activate: activate)
    }

    private func presentForegroundWindow(_ window: NSWindow, activate: Bool) {
        presentationID += 1
        let request = presentationID
        let promoted = NSApp.activationPolicy() != .regular
        if promoted {
            NSApp.setActivationPolicy(.regular)
            if let icon = Self.dockIcon { NSApp.applicationIconImage = icon }
        }

        DispatchQueue.main.async {
            guard request == self.presentationID else { return }
            if NSApp.isHidden { NSApp.unhide(nil) }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)

            // LaunchServices brokers foreground activation when another app owns focus.
            // Its reopen callback shows the window without making another activation request.
            guard activate, promoted || !NSApp.isActive else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
                guard error != nil else { return }
                DispatchQueue.main.async {
                    guard request == self.presentationID, window.isVisible else { return }
                    NSApp.activate()
                }
            }
        }
    }

    private func center(_ window: NSWindow, in workArea: NSRect) {
        let preferredFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: Self.preferredContentSize))
        let frame = Self.centeredFrame(size: preferredFrame.size, in: workArea)
        window.minSize = NSSize(width: min(460, frame.width), height: min(315, frame.height))
        window.setFrame(frame, display: false)
    }

    private static func centeredFrame(size: NSSize, in workArea: NSRect) -> NSRect {
        let width = min(size.width, workArea.width)
        let height = min(size.height, workArea.height)
        return NSRect(
            x: workArea.midX - width / 2, y: workArea.midY - height / 2,
            width: width, height: height
        )
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if let onboarding, closing === onboarding.window {
            onboarding.model.cancel()
            self.onboarding = nil
        } else if closing === permissionWindow {
            permissionWindow = nil
        } else if closing === window {
            settingsOpen = false
            model.store.recordingShortcut = false
            model.shortcutTarget = nil
            model.zoneEditor.close()
            model.editZones = false
            model.selected = nil
            model.hovered = nil
        }
        guard !settingsOpen, permissionWindow == nil, onboarding == nil else { return }
        presentationID += 1
        let request = presentationID
        DispatchQueue.main.async {
            guard request == self.presentationID else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func updateOnboardingVisibility(_ notification: Notification) {
        guard let onboarding, notification.object as? NSWindow === onboarding.window else { return }
        let window = onboarding.window
        onboarding.model.setDemoVisible(window.isVisible && !window.isMiniaturized &&
                                        window.isKeyWindow && window.occlusionState.contains(.visible))
    }

    func windowDidBecomeKey(_ notification: Notification) { updateOnboardingVisibility(notification) }
    func windowDidResignKey(_ notification: Notification) { updateOnboardingVisibility(notification) }
    func windowDidMiniaturize(_ notification: Notification) { updateOnboardingVisibility(notification) }
    func windowDidDeminiaturize(_ notification: Notification) { updateOnboardingVisibility(notification) }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateOnboardingVisibility(notification) }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.identifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = tab.title
        item.paletteLabel = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title) ??
            NSImage(systemSymbolName: "hand.tap", accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    @objc private func selectTab(_ item: NSToolbarItem) {
        if let tab = SettingsTab(rawValue: item.itemIdentifier.rawValue) { model.tab = tab }
    }
}

private struct PermissionRequiredView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "hand.tap")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Padverge needs permission")
                .font(.title2.weight(.semibold))
            Text("Gestures and corner taps are paused until you grant access.")
                .foregroundStyle(.secondary)
            if #available(macOS 27.3, *) {
                Text("Use + to add this copy of Padverge, then allow System & App Protection Override.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Add Padverge and enable it under Accessibility.")
                    .foregroundStyle(.secondary)
            }
            Button("Open System Settings", systemImage: "arrow.up.right.square") {
                requestTrackpadAccessibility()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .frame(width: 364, alignment: .leading)
        .padding(28)
        .fixedSize(horizontal: true, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Group {
            switch model.tab {
            case .general: general
            case .trackpad: TrackpadSettings(model: model)
            case .exceptions: AppExceptionsView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: settingsChanged)) { _ in
            model.objectWillChange.send()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSystemState()
        }
    }

    private var general: some View {
        VStack(spacing: 0) {
            generalForm
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(verbatim: "v\(version) beta")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 8)
            }
        }
    }

    private var generalForm: some View {
        Form {
            Section("Application") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.loginStatus == .enabled },
                    set: { model.setLogin($0) }
                ))
                Picker("App Language", selection: model.binding(\.applicationLanguage)) {
                    Text(verbatim: "Русский").tag("ru")
                    Text(verbatim: "English").tag("en")
                }
                if model.store.applicationLanguage != model.launchLanguage {
                    HStack {
                        Text("The language changes the next time Padverge starts.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart") { model.restartApplication() }
                    }
                }
                if model.restartError {
                    Text("Could not restart Padverge.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if model.loginStatus == .requiresApproval {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Allow Padverge in Login Items to finish setting up launch at login.")
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Open Login Items", systemImage: "arrow.up.right.square") {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            Button("Remove Login Item") { model.setLogin(false) }
                        }
                    }
                    .font(.callout)
                }
                if let error = model.loginError {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Appearance") {
                Picker("Theme", selection: model.binding(\.theme)) {
                    Text("System").tag(TLTheme.system)
                    Text("Light").tag(TLTheme.light)
                    Text("Dark").tag(TLTheme.dark)
                }
                Toggle("Show adjustment indicators", isOn: model.binding(\.indicatorsEnabled))
            }
            Section("Interaction") {
                Toggle("Haptic feedback", isOn: model.binding(\.hapticsEnabled))
                if model.store.hapticsEnabled {
                    Picker("Feedback strength", selection: model.binding(\.hapticLevel)) {
                        Text("Weak").tag(1)
                        Text("Strong").tag(2)
                    }
                }
                Toggle(isOn: model.binding(\.requiresOption)) {
                    Text("Require ⌥ Option for gestures")
                    Text("Gestures work only while you hold the Option key.")
                }
            }
            if model.store.message != nil || !model.permissionGranted {
                Section("Status") {
                    if !model.permissionGranted {
                        Text("Allow Accessibility access to keep the cursor still during gestures.")
                            .foregroundStyle(.secondary)
                        if #available(macOS 27.3, *) {
                            Text("Use + to add this copy of Padverge, then allow System & App Protection Override.")
                                .foregroundStyle(.secondary)
                            Button("Open System & App Protection Override", systemImage: "arrow.up.right.square") {
                                model.openAccessibility()
                            }
                        } else {
                            Button("Open Accessibility", systemImage: "arrow.up.right.square") { model.openAccessibility() }
                        }
                    }
                    if let message = model.store.message {
                        Text(message).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private enum Region: Hashable {
    case edge(TLEdge)
    case corner(TLCorner)

    var title: String {
        switch self {
        case .edge(.left): String(localized: "Left edge")
        case .edge(.right): String(localized: "Right edge")
        case .edge(.top): String(localized: "Top edge")
        case .edge(.bottom): String(localized: "Bottom edge")
        case .corner(.topLeft): String(localized: "Top-left corner")
        case .corner(.topRight): String(localized: "Top-right corner")
        case .corner(.bottomLeft): String(localized: "Bottom-left corner")
        case .corner(.bottomRight): String(localized: "Bottom-right corner")
        default: ""
        }
    }
}

private extension TLEdgeAction {
    static let choiceGroups: [[Self]] = [[.none], [.display, .volume, .keyboard, .media]]
    var title: String {
        switch self {
        case .display: String(localized: "Display brightness")
        case .volume: String(localized: "Volume")
        case .keyboard: String(localized: "Keyboard backlight")
        case .media: String(localized: "Media playback")
        default: String(localized: "No action")
        }
    }
    var symbol: String {
        switch self {
        case .display: "sun.max"
        case .volume: "speaker.wave.2"
        case .keyboard: "keyboard"
        case .media: "playpause"
        default: "minus"
        }
    }
}

private extension TLCornerAction {
    static let choiceGroups: [[Self]] = [
        [.none],
        [.missionControl, .spotlight, .showDesktop],
        [.lock, .sleepDisplay, .notificationCenter, .controlCenter, .toggleMute],
        [.restart, .shutDown],
        [.quickNote],
        [.screenshotScreen, .screenshotArea],
        [.openApp, .shortcut]
    ]
    var title: String {
        switch self {
        case .toggleMute: String(localized: "Mute sound")
        case .restart: String(localized: "Restart Mac…")
        case .shutDown: String(localized: "Shut Down Mac…")
        case .lock: String(localized: "Lock Mac")
        case .sleepDisplay: String(localized: "Turn off display")
        case .openApp: String(localized: "Open application…")
        case .shortcut: String(localized: "Keyboard Shortcut…")
        case .missionControl: String(localized: "Mission Control")
        case .spotlight: String(localized: "Spotlight")
        case .quickNote: String(localized: "Quick Note")
        case .showDesktop: String(localized: "Show Desktop")
        case .notificationCenter: String(localized: "Open Notification Center")
        case .controlCenter: String(localized: "Open Control Center")
        case .screenshotScreen: String(localized: "Screenshot entire screen")
        case .screenshotArea: String(localized: "Screenshot selected area")
        default: String(localized: "No action")
        }
    }
    var symbol: String {
        switch self {
        case .toggleMute: "speaker.slash"
        case .restart: "arrow.clockwise"
        case .shutDown: "power"
        case .lock: "lock"
        case .sleepDisplay: "display"
        case .openApp: "app"
        case .shortcut: "keyboard"
        case .missionControl: "rectangle.3.group"
        case .spotlight: "magnifyingglass"
        case .quickNote: "note.text"
        case .showDesktop: "macwindow"
        case .notificationCenter: "bell"
        case .controlCenter: "switch.2"
        case .screenshotScreen: "camera"
        case .screenshotArea: "viewfinder"
        default: "minus"
        }
    }
}

private extension TLCornerGesture {
    static let choices: [Self] = [.singleTap, .doubleTap, .hold]

    var title: String {
        switch self {
        case .singleTap: String(localized: "Single tap")
        case .doubleTap: String(localized: "Double tap")
        default: String(localized: "Hold")
        }
    }

    var symbol: String {
        switch self {
        case .singleTap: "1.circle"
        case .doubleTap: "2.circle"
        default: "timer"
        }
    }
}

private struct TrackpadSettings: View {
    @ObservedObject var model: SettingsModel
    private var store: TLSettingsStore { model.store }

    private let sideWidth: CGFloat = 224
    private let middleHeight: CGFloat = 132
    private let schemeMinimumWidth: CGFloat = 544
    private let popupLabelWidth: CGFloat = 265

    private var cornerRowHeight: CGFloat {
        let corners: [TLCorner] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        let font = NSFont.systemFont(ofSize: 11)
        let availableTextWidth = sideWidth - 31
        let needsWrapping = corners.contains { corner in
            TLCornerGesture.choices.contains { gesture in
                let title = cornerActionTitle(corner, gesture: gesture)
                return (title as NSString).size(withAttributes: [.font: font]).width > availableTextWidth
            }
        }
        return needsWrapping ? 106 : 85
    }

    var body: some View {
        GeometryReader { geometry in
            scrollContent(schemeWidth: max(schemeMinimumWidth, geometry.size.width - 48))
        }
    }

    private func scrollContent(schemeWidth: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Select an edge or corner to change its action.")
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    trackpadScheme.frame(width: schemeWidth)
                }
                .scrollIndicators(.hidden)

                Text("Swipe along an edge to adjust its action. Hold ⌘ Command for 1% steps. Double-tap a media edge to play or pause.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Touch a corner once or twice, or hold your finger still for the selected duration. No click is needed.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Configure Active Zones…", systemImage: "slider.horizontal.3") {
                        model.zoneEditor.open()
                        model.editZones = true
                    }
                    Button("Restore assignments to defaults", systemImage: "arrow.counterclockwise") {
                        model.confirmReset = true
                    }
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $model.editZones, onDismiss: model.zoneEditor.close) {
            ZoneEditor(model: model.zoneEditor)
        }
        .sheet(item: $model.shortcutTarget) { target in
            ShortcutRecorder(store: store, save: { shortcut in
                store.assignShortcut(shortcut.key, modifiers: shortcut.modifiers, to: target.corner, gesture: target.gesture)
            }, draft: target.draft)
        }
        .alert("Restore default assignments?", isPresented: $model.confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Defaults", role: .destructive) {
                store.resetAssignments()
                model.selected = nil
            }
        } message: {
            Text("This resets the four edges and four corners.")
        }
        .alert("Choose an installed application", isPresented: $model.selectionError) {
            Button("OK", role: .cancel) {}
        }
    }

    private var trackpadScheme: some View {
        let rowHeight = cornerRowHeight
        return VStack(spacing: 1) {
            HStack(spacing: 1) {
                cornerTile(.topLeft).frame(width: sideWidth, height: rowHeight)
                edgeTile(.top, height: rowHeight)
                cornerTile(.topRight).frame(width: sideWidth, height: rowHeight)
            }
            HStack(spacing: 1) {
                edgeTile(.left, width: sideWidth, height: middleHeight)
                Rectangle().fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(.primary.opacity(0.035))
                    .frame(maxWidth: .infinity).frame(height: middleHeight).accessibilityHidden(true)
                edgeTile(.right, width: sideWidth, height: middleHeight)
            }
            HStack(spacing: 1) {
                cornerTile(.bottomLeft).frame(width: sideWidth, height: rowHeight)
                edgeTile(.bottom, height: rowHeight)
                cornerTile(.bottomRight).frame(width: sideWidth, height: rowHeight)
            }
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
                .overlay(Color(nsColor: .separatorColor))
        }
        .clipShape(.rect(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.separator.opacity(0.65)).allowsHitTesting(false) }
    }

    private func edgeTile(_ edge: TLEdge, width: CGFloat? = nil, height: CGFloat) -> some View {
        let region = Region.edge(edge)
        let current = store.action(for: edge)
        let presented = selection(for: region)
        return Button { presented.wrappedValue.toggle() } label: {
            VStack(spacing: 4) {
                Image(systemName: current.symbol).font(.system(size: 17))
                    .foregroundStyle(presented.wrappedValue ? Color.accentColor : Color.secondary)
                Text(region.title).font(.caption).foregroundStyle(.secondary)
                Text(current.title).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(current == .none ? .secondary : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .background {
                if presented.wrappedValue { Color.accentColor.opacity(0.16) }
                else if model.hovered == region { Color(nsColor: .controlAccentColor).opacity(0.08) }
                else { Color(nsColor: .controlBackgroundColor) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(region.title)
        .accessibilityValue(current.title)
        .onHover { hover(region, inside: $0) }
        .popover(isPresented: presented, arrowEdge: .bottom) { EdgeSettings(edge: edge, model: model) }
        .frame(width: width).frame(maxWidth: width == nil ? .infinity : nil).frame(height: height)
    }

    private func selection(for region: Region) -> Binding<Bool> {
        Binding(get: { model.selected == region }, set: { open in
            if open { model.selected = region }
            else if model.selected == region { model.selected = nil }
        })
    }

    private func hover(_ region: Region, inside: Bool) {
        if inside { model.hovered = region }
        else if model.hovered == region { model.hovered = nil }
    }

    private func cornerActionTitle(_ corner: TLCorner, gesture: TLCornerGesture) -> String {
        let action = store.action(for: corner, gesture: gesture)
        if action == .shortcut, let shortcut = RecordedShortcut(settings: store.shortcut(for: corner, gesture: gesture)) {
            return shortcut.title
        }
        return action == .openApp ? store.applicationName(for: corner, gesture: gesture) ?? action.title : action.title
    }

    private func cornerTile(_ corner: TLCorner) -> some View {
        let region = Region.corner(corner)
        let presented = selection(for: region)
        return Button {
            presented.wrappedValue.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(region.title).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                ForEach(TLCornerGesture.choices, id: \.self) { gesture in
                    let title = cornerActionTitle(corner, gesture: gesture)
                    HStack(spacing: 4) {
                        Image(systemName: gesture.symbol).frame(width: 13)
                        Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption2)
                    .foregroundStyle(store.action(for: corner, gesture: gesture) == .none ? .secondary : .primary)
                    .help("\(gesture.title) — \(title)")
                }
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .background {
                if presented.wrappedValue { Color.accentColor.opacity(0.16) }
                else if model.hovered == region { Color(nsColor: .controlAccentColor).opacity(0.08) }
                else { Color(nsColor: .controlBackgroundColor) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(region.title)
        .accessibilityValue(TLCornerGesture.choices.map { gesture in
            "\(gesture.title) — \(cornerActionTitle(corner, gesture: gesture))"
        }.joined(separator: ", "))
        .onHover { hover(region, inside: $0) }
        .popover(isPresented: presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(TLCornerGesture.choices, id: \.self) { gesture in
                    HStack(spacing: 12) {
                        cornerGestureLabel(corner, gesture: gesture)
                            .frame(width: 165, alignment: .leading)
                        cornerActionMenu(corner, gesture: gesture)
                    }
                }
            }
            .padding(14)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private func cornerGestureLabel(_ corner: TLCorner, gesture: TLCornerGesture) -> some View {
        if gesture == .hold {
            let duration = store.holdDuration(for: corner)
            Menu {
                Picker("Hold duration", selection: Binding(
                    get: { store.holdDuration(for: corner) },
                    set: { store.setHoldDuration($0, for: corner) }
                )) {
                    ForEach(1...3, id: \.self) { seconds in
                        Text(holdDurationLabel(seconds)).tag(seconds)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label {
                    Text("\(gesture.title) · \(holdDurationLabel(duration))")
                } icon: {
                    Image(systemName: gesture.symbol)
                }
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel(Text("Hold duration"))
            .accessibilityValue(holdDurationLabel(duration))
        } else {
            Label(gesture.title, systemImage: gesture.symbol)
        }
    }

    private func holdDurationLabel(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .abbreviated))
    }

    private func cornerActionMenu(_ corner: TLCorner, gesture: TLCornerGesture) -> some View {
        let current = store.action(for: corner, gesture: gesture)
        return Menu {
            ForEach(TLCornerAction.choiceGroups.indices, id: \.self) { index in
                if index > 0 { Divider() }
                ForEach(TLCornerAction.choiceGroups[index], id: \.self) { action in
                    Button {
                        if action == .openApp {
                            model.selected = nil
                            DispatchQueue.main.async { chooseApplication(for: corner, gesture: gesture) }
                        } else if action == .shortcut {
                            model.selected = nil
                            DispatchQueue.main.async {
                                let draft = ShortcutDraft(RecordedShortcut(settings: store.shortcut(for: corner, gesture: gesture)))
                                model.shortcutTarget = ShortcutTarget(corner: corner, gesture: gesture, draft: draft)
                            }
                        } else {
                            store.assign(corner, gesture: gesture, action: action)
                        }
                    } label: {
                        Label(action.title, systemImage: current == action ? "checkmark" : action.symbol)
                    }
                }
            }
        } label: {
            Text(cornerActionTitle(corner, gesture: gesture))
                .lineLimit(2)
                .frame(width: popupLabelWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel(gesture.title)
        .help(cornerActionTitle(corner, gesture: gesture))
    }

    private func chooseApplication(for corner: TLCorner, gesture: TLCornerGesture) {
        chooseInstalledApplication { url in
            if !store.assignApplication(url, to: corner, gesture: gesture) { model.selectionError = true }
        }
    }
}

private func chooseInstalledApplication(_ selection: @escaping (URL) -> Void) {
    guard let window = NSApp.mainWindow ?? NSApp.keyWindow else { return }
    let panel = NSOpenPanel()
    panel.title = String(localized: "Choose an application")
    panel.prompt = String(localized: "Choose")
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.treatsFilePackagesAsDirectories = false
    panel.beginSheetModal(for: window) { result in
        if result == .OK, let url = panel.url { selection(url) }
    }
}

private struct EdgeSettings: View {
    let edge: TLEdge
    @ObservedObject var model: SettingsModel
    private var store: TLSettingsStore { model.store }

    var body: some View {
        let action = store.action(for: edge)
        let region = Region.edge(edge)
        VStack(alignment: .leading, spacing: 12) {
            Label(region.title, systemImage: action == .none ? "trackpad" : action.symbol)
                .font(.headline)
            HStack {
                Text("Action")
                Spacer()
                Menu {
                    ForEach(TLEdgeAction.choiceGroups.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        ForEach(TLEdgeAction.choiceGroups[index], id: \.self) { choice in
                            Button { store.assign(edge, action: choice) } label: {
                                Label(choice.title, systemImage: action == choice ? "checkmark" : choice.symbol)
                            }
                        }
                    }
                } label: { Text(action.title) }
            }
        }
        .padding(14)
        .frame(width: 335)
    }
}

private struct AppExceptionsView: View {
    @ObservedObject var model: SettingsModel
    private var store: TLSettingsStore { model.store }

    var body: some View {
        let apps = store.appExceptions
        VStack(alignment: .leading, spacing: 12) {
            Text("Padverge gestures pause automatically when any listed app is active.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if apps.isEmpty {
                VStack(spacing: 10) {
                    Text("No App Exceptions").foregroundStyle(.secondary)
                    Button("Add Application", action: add)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.exceptionSelection) {
                    ForEach(apps, id: \.identifier) { app in
                        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.identifier)
                        let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? app.name
                        let displayName = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url?.path ?? app.path))
                                .resizable().frame(width: 24, height: 24)
                                .accessibilityHidden(true)
                            Text(displayName)
                            Spacer()
                            Toggle(String(localized: "Exclude \(displayName)"), isOn: Binding(
                                get: { app.enabled },
                                set: { store.setExceptionEnabled($0, identifier: app.identifier) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        .tag(app.identifier)
                    }
                }
                HStack(spacing: 0) {
                    Button(action: add) {
                        Image(systemName: "plus").frame(width: 22, height: 16)
                    }
                        .accessibilityLabel(Text("Add Application"))
                    Button {
                        if let selection = model.exceptionSelection { store.removeException(selection); model.exceptionSelection = nil }
                    } label: {
                        Image(systemName: "minus").frame(width: 22, height: 16)
                    }
                        .accessibilityLabel(Text("Remove Application"))
                        .disabled(model.exceptionSelection == nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("Choose an installed application", isPresented: $model.invalidException) {
            Button("OK", role: .cancel) {}
        }
    }

    private func add() {
        chooseInstalledApplication { url in
            if !store.addException(url) { model.invalidException = true }
        }
    }
}
