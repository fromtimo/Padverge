import AppKit
import SwiftUI

@objc(TLStatusPopover)
final class StatusPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let model = StatusPopoverModel()
    private let togglePause: () -> Void
    private weak var anchor: NSStatusBarButton?
    private var actionAfterClose: (() -> Void)?

    @objc(initWithTogglePause:settings:quit:)
    init(togglePause: @escaping () -> Void, settings: @escaping () -> Void, quit: @escaping () -> Void) {
        self.togglePause = togglePause
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: StatusPopoverView(
            model: model,
            togglePause: togglePause,
            settings: { [weak self] in self?.closeAndRun(settings) },
            quit: { [weak self] in self?.closeAndRun(quit) }
        ))
    }

    @objc(isShown) var isShown: Bool { popover.isShown }

    @objc(toggleAtButton:)
    func toggle(at button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        anchor = button
        popover.appearance = NSApp.appearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
    }

    @objc(updateBrightness:volume:keyboard:paused:hasAccess:listening:excluded:preview:recording:)
    func update(brightness: NSNumber?, volume: NSNumber?, keyboard: NSNumber?,
                paused: Bool, hasAccess: Bool, listening: Bool, excluded: String?, preview: Bool, recording: Bool) {
        let snapshot = StatusPopoverModel.Snapshot(
            brightness: brightness?.doubleValue, volume: volume?.doubleValue,
            keyboard: keyboard?.doubleValue, paused: paused, hasAccess: hasAccess, listening: listening,
            excluded: excluded, preview: preview, recording: recording
        )
        if snapshot != model.snapshot { model.snapshot = snapshot }
        popover.appearance = NSApp.appearance
    }

    func popoverDidShow(_ notification: Notification) {
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        anchor?.highlight(false)
        guard let action = actionAfterClose else { return }
        actionAfterClose = nil
        DispatchQueue.main.async(execute: action)
    }

    private func closeAndRun(_ action: @escaping () -> Void) {
        guard popover.isShown else {
            DispatchQueue.main.async(execute: action)
            return
        }
        actionAfterClose = action
        popover.performClose(nil)
    }
}

private final class StatusPopoverModel: ObservableObject {
    struct Snapshot: Equatable {
        var brightness: Double?
        var volume: Double?
        var keyboard: Double?
        var paused = false
        var hasAccess = false
        var listening = false
        var excluded: String?
        var preview = false
        var recording = false

        var status: LocalizedStringKey {
            if !hasAccess { return "Permission required" }
            if let excluded { return "Paused in \(excluded)" }
            if paused { return "Paused" }
            if recording { return "Recording shortcut" }
            if preview { return "Testing active zones" }
            return listening ? "Active" : "Trackpad unavailable"
        }
        var statusColor: Color {
            if !hasAccess { return .red }
            return listening && TLGesturesAllowed(hasAccess, paused, excluded != nil, preview, recording) ? .green : .secondary
        }
    }

    @Published var snapshot = Snapshot()
}

private struct StatusPopoverView: View {
    @ObservedObject var model: StatusPopoverModel
    let togglePause: () -> Void
    let settings: () -> Void
    let quit: () -> Void

    var body: some View {
        let state = model.snapshot
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("TrackpadLight", systemImage: "trackpad").font(.headline)
                Spacer()
                Text(state.status)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(state.statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(state.statusColor.opacity(0.13), in: Capsule())
            }
            Divider()
            VStack(spacing: 9) {
                level("Display brightness", symbol: "sun.max", value: state.brightness)
                level("Volume", symbol: "speaker.wave.2", value: state.volume)
                level("Keyboard backlight", symbol: "keyboard", value: state.keyboard)
            }
            Divider()
            VStack(spacing: 1) {
                row(state.paused ? "Resume gestures" : "Pause gestures",
                    symbol: state.paused ? "play.circle" : "pause.circle", action: togglePause)
                row("Settings…", symbol: "gearshape", action: settings)
                row("Quit TrackpadLight", symbol: "power", action: quit)
            }
        }
        .padding(14)
        .frame(width: 330)
    }

    private func level(_ title: LocalizedStringKey, symbol: String, value: Double?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 17)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: value ?? 0)
                    .opacity(value == nil ? 0.45 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value.map { Text($0.formatted(.percent.precision(.fractionLength(0)))) } ?? Text("Unavailable"))
    }

    private func row(_ title: LocalizedStringKey, symbol: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 17)
                Text(title)
                Spacer()
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}
