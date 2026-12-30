import AppKit
import SwiftUI

@MainActor
final class OnboardingWindow {
    let window: NSWindow
    let model: OnboardingModel

    init(hasAccess: Bool, surface: NSSize, available: NSRect, completion: @escaping () -> Void) {
        model = OnboardingModel(hasAccess: hasAccess, readAccess: { TLAccessibilityAccess(false) }, completion: completion)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 550),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = String(localized: "Welcome to TrackpadLight")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .windowBackgroundColor
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: OnboardingView(model: model, surface: TLSurfaceSize(surface)))
        hosting.sizingOptions = []
        window.contentView = hosting

        let width = min(window.frame.width, available.width)
        let height = min(window.frame.height, available.height)
        window.setFrame(NSRect(x: available.midX - width / 2, y: available.midY - height / 2,
                               width: width, height: height), display: false)
    }
}
