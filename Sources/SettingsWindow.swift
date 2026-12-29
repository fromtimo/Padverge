import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

private let settingsChanged = Notification.Name("TrackpadLightSettingsDidChange")

private func openAccessibilitySettings() {
    guard let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
    NSWorkspace.shared.open(pane)
}

private enum SettingsTab: String, CaseIterable {
    case general, trackpad
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .trackpad: String(localized: "Trackpad")
        }
    }
    var symbol: String { self == .general ? "gearshape" : "trackpad" }
    var identifier: NSToolbarItem.Identifier { .init(rawValue) }
}

private final class SettingsModel: ObservableObject {
    let store = TLSettingsStore.shared
    @Published var tab = SettingsTab.general
    @Published var selected: Region?
    @Published var hovered: Region?
    let zoneEditor = ZoneEditorModel()
    @Published var editZones = false
    @Published var confirmReset = false
    @Published var selectionError = false
    @Published var loginStatus = SMAppService.mainApp.status
    @Published var loginError: String?
    @Published var permissionGranted = TLAccessibilityAccess(false)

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

@objc(TLSettingsWindow)
final class SettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate {
    private static let shared = SettingsWindow()
    private let model = SettingsModel()
    private var window: NSWindow?
    private var permissionPanel: NSPanel?
    private var presentationID = 0
    private var settingsOpen = false
    private static let preferredContentSize = NSSize(width: 736, height: 556)

    @objc static func show() {
        shared.present(on: NSScreen.main)
    }

    @objc static func showOnPointerDisplay() {
        let pointer = NSEvent.mouseLocation
        shared.present(on: NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)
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

        let app = addMenu("TrackpadLight")
        app.addItem(withTitle: String(localized: "About TrackpadLight"),
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: String(localized: "Settings…"),
                                   action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = shared

        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide TrackpadLight"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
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
        if TLAccessibilityAccess(false) { Self.show() }
        else { Self.showPermissionRequired() }
    }

    @objc private func closeSettingsFromMenu() {
        guard let window else { return }
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
        window.close()
    }

    @objc static func showPermissionRequired() {
        if shared.permissionPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
            )
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.backgroundColor = .windowBackgroundColor
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.level = .normal
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.contentViewController = NSHostingController(rootView: PermissionRequiredView())
            shared.permissionPanel = panel
        }
        guard let panel = shared.permissionPanel else { return }
        if !panel.isVisible, let display = NSScreen.main ?? NSScreen.screens.first {
            panel.contentView?.layoutSubtreeIfNeeded()
            let fittingSize = panel.contentView?.fittingSize ?? panel.frame.size
            let preferredFrame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: fittingSize))
            panel.setFrame(centeredFrame(size: preferredFrame.size, in: display.visibleFrame), display: false)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    @objc static func dismissPermissionRequired() {
        shared.permissionPanel?.close()
        shared.permissionPanel = nil
    }

    private func present(on screen: NSScreen?) {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: Self.preferredContentSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = String(localized: "TrackpadLight Settings")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.toolbarStyle = .preference
            let toolbar = NSToolbar(identifier: "TrackpadLight.Settings")
            toolbar.delegate = self
            toolbar.displayMode = .iconAndLabel
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            toolbar.selectedItemIdentifier = model.tab.identifier
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            self.window = window
        }
        guard let window else { return }
        if !settingsOpen {
            model.tab = .general
            window.toolbar?.selectedItemIdentifier = SettingsTab.general.identifier
            if let display = screen ?? NSScreen.main ?? NSScreen.screens.first {
                center(window, in: display.visibleFrame)
            }
        }

        settingsOpen = true
        presentationID += 1
        let request = presentationID
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        model.refreshSystemState()
        // Activate after the status menu has stopped tracking and AppKit has applied the new policy.
        DispatchQueue.main.async {
            guard request == self.presentationID else { return }
            NSApp.activate()
            if NSApp.isHidden { NSApp.unhide(nil) }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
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
        settingsOpen = false
        presentationID += 1
        let request = presentationID
        model.zoneEditor.close()
        model.editZones = false
        model.selected = nil
        model.hovered = nil
        DispatchQueue.main.async {
            guard request == self.presentationID else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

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
            Text("TrackpadLight needs permission")
                .font(.title2.weight(.semibold))
            Text("Gestures and corner taps are paused until you grant access.")
                .foregroundStyle(.secondary)
            if #available(macOS 27.3, *) {
                Text("Use + to add this copy of TrackpadLight, then allow System & App Protection Override.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Add TrackpadLight and enable it under Accessibility.")
                    .foregroundStyle(.secondary)
            }
            Button("Open System Settings", systemImage: "arrow.up.right.square") {
                if !TLAccessibilityAccess(true) { openAccessibilitySettings() }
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
            if model.tab == .general { general } else { TrackpadSettings(model: model) }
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
        Form {
            Section("Application") {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.loginStatus == .enabled },
                    set: { model.setLogin($0) }
                ))
                if model.loginStatus == .requiresApproval {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Allow TrackpadLight in Login Items to finish setting up launch at login.")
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
                            Text("Use + to add this copy of TrackpadLight, then allow System & App Protection Override.")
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
        [.quickNote],
        [.screenshotScreen, .screenshotArea],
        [.openApp]
    ]
    var title: String {
        switch self {
        case .toggleMute: String(localized: "Mute sound")
        case .lock: String(localized: "Lock Mac")
        case .sleepDisplay: String(localized: "Turn off display")
        case .openApp: String(localized: "Open application…")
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
        case .lock: "lock"
        case .sleepDisplay: "display"
        case .openApp: "app"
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
        let title = current.title
        let empty = current == .none
        let image = NSImage(systemSymbolName: current.symbol, accessibilityDescription: nil)
        let choiceGroups: [[RegionMenu.Choice]] = TLEdgeAction.choiceGroups.map { group in
            group.map { action in
                .init(title: action.title, symbol: action.symbol, chosen: current == action) {
                    store.assign(edge, action: action)
                }
            }
        }
        return RegionTile(region: region, title: title, image: image, empty: empty,
                          selected: model.selected == region, hovered: model.hovered == region,
                          choiceGroups: choiceGroups, onOpen: { model.selected = region },
                          onClose: { if model.selected == region { model.selected = nil } },
                          onHover: { inside in
                              if inside { model.hovered = region }
                              else if model.hovered == region { model.hovered = nil }
                          })
            .frame(width: width).frame(maxWidth: width == nil ? .infinity : nil).frame(height: height)
    }

    private func cornerActionTitle(_ corner: TLCorner, gesture: TLCornerGesture) -> String {
        let action = store.action(for: corner, gesture: gesture)
        return action == .openApp ? store.applicationName(for: corner, gesture: gesture) ?? action.title : action.title
    }

    private func cornerTile(_ corner: TLCorner) -> some View {
        let region = Region.corner(corner)
        let presented = Binding(
            get: { model.selected == region },
            set: { open in
                if open { model.selected = region }
                else if model.selected == region { model.selected = nil }
            }
        )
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
        .onHover { inside in
            if inside { model.hovered = region }
            else if model.hovered == region { model.hovered = nil }
        }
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
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose an application")
        panel.prompt = String(localized: "Choose")
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            if !store.assignApplication(url, to: corner, gesture: gesture) { model.selectionError = true }
        }
    }
}

private struct RegionTile: View {
    let region: Region
    let title: String
    let image: NSImage?
    let empty: Bool
    let selected: Bool
    let hovered: Bool
    let choiceGroups: [[RegionMenu.Choice]]
    let onOpen: () -> Void
    let onClose: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        VStack(spacing: 4) {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 17, height: 17)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            Text(region.title).font(.caption).foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(empty ? .secondary : .primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if selected { Color.accentColor.opacity(0.16) }
            else if hovered { Color(nsColor: .controlAccentColor).opacity(0.08) }
            else { Color(nsColor: .controlBackgroundColor) }
        }
        .accessibilityHidden(true)
        .overlay {
            RegionMenu(label: region.title, value: title, choiceGroups: choiceGroups, onOpen: onOpen, onClose: onClose)
        }
        .onHover(perform: onHover)
    }
}

private struct RegionMenu: NSViewRepresentable {
    struct Choice {
        let title: String
        let symbol: String
        let chosen: Bool
        let apply: () -> Void
    }
    let label: String
    let value: String
    let choiceGroups: [[Choice]]
    let onOpen: () -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.open(_:)))
        button.isBordered = false
        button.focusRingType = .exterior
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.choiceGroups = choiceGroups
        context.coordinator.onOpen = onOpen
        context.coordinator.onClose = onClose
        button.setAccessibilityLabel(label)
        button.setAccessibilityValue(value)
        button.setAccessibilityHelp(String(localized: "Choose an action"))
        button.toolTip = label
    }

    final class Coordinator: NSObject {
        var choiceGroups: [[Choice]] = []
        var onOpen: (() -> Void)?
        var onClose: (() -> Void)?

        @objc func open(_ button: NSButton) {
            onOpen?()
            defer { onClose?() }
            let menu = NSMenu()
            var choiceIndex = 0
            for group in choiceGroups {
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                for choice in group {
                    let item = NSMenuItem(title: choice.title, action: #selector(choose(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = choiceIndex
                    item.state = choice.chosen ? .on : .off
                    item.image = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)
                    menu.addItem(item)
                    choiceIndex += 1
                }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 8, y: button.isFlipped ? button.bounds.maxY : button.bounds.minY), in: button)
        }

        @objc func choose(_ item: NSMenuItem) {
            let choices = choiceGroups.flatMap { $0 }
            guard choices.indices.contains(item.tag) else { return }
            let apply = choices[item.tag].apply
            DispatchQueue.main.async(execute: apply)
        }
    }
}
