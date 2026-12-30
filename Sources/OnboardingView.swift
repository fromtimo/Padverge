import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    let surface: NSSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if model.step == .welcome {
                    welcome(height: geometry.size.height)
                        .transition(stepTransition(offset: -42))
                } else {
                    permission
                        .transition(stepTransition(offset: 42))
                }
            }
            .clipped()
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 18)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func stepTransition(offset: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(x: offset))
    }

    private func welcome(height: CGFloat) -> some View {
        VStack(spacing: 10) {
            ScrollView {
                TimelineView(.animation(minimumInterval: reduceMotion ? 1.0 / 20 : 1.0 / 30,
                                        paused: !model.demoVisible || model.step != .welcome)) { context in
                    let elapsed = model.demoTime(at: context.date)
                    let demo = GestureDemoFrame(elapsed: elapsed, reduceMotion: reduceMotion)
                    VStack(spacing: 6) {
                        introduction(at: elapsed)
                        TrackpadGestureDemo(surface: surface, demo: demo)
                            .frame(height: min(205, max(125, height - 297)))
                            .padding(.top, 7)
                            .modifier(Entrance(progress: entrance(elapsed, delay: 0.5, duration: 0.5),
                                               reduceMotion: reduceMotion))
                        Text(demo.scene.caption)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .frame(height: 36)
                            .opacity(entrance(elapsed, delay: 0.66, duration: 0.4))
                        HStack(spacing: 6) {
                            ForEach(GestureDemoScene.allCases, id: \.self) { scene in
                                Circle()
                                    .fill(scene == demo.scene ? Color.accentColor : Color.secondary.opacity(0.28))
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .accessibilityHidden(true)
                        .opacity(entrance(elapsed, delay: 0.75, duration: 0.4))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
            }
            .scrollIndicators(.hidden)

            Button("Continue") {
                model.updateAccess(TLAccessibilityAccess(false))
                model.navigate(to: .permission, reduceMotion: reduceMotion)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.changingStep)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @MainActor private func introduction(at time: TimeInterval) -> some View {
        VStack(spacing: 6) {
            Group {
                if let logo = Self.logo, logo.isValid {
                    Image(nsImage: logo).resizable().scaledToFit()
                } else {
                    Image(systemName: "trackpad").resizable().scaledToFit()
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            .modifier(Entrance(progress: entrance(time, delay: 0, duration: 0.4), reduceMotion: reduceMotion))
            Text("TrackpadLight")
                .font(.title3.weight(.semibold))
                .modifier(Entrance(progress: entrance(time, delay: 0.15, duration: 0.45), reduceMotion: reduceMotion))
            VStack(spacing: 6) {
                Text("More ways to use your trackpad")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Control your Mac with natural gestures, without lifting your fingers from the trackpad.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 495)
            }
            .multilineTextAlignment(.center)
            .modifier(Entrance(progress: entrance(time, delay: 0.30, duration: 0.50), reduceMotion: reduceMotion))
        }
    }

    private static let logo: NSImage? = Bundle.main.url(forResource: "OnboardingLogo", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    private func entrance(_ time: TimeInterval, delay: Double, duration: Double) -> Double {
        let progress = min(1, max(0, (time - delay) / duration))
        return 1 - pow(1 - progress, 3)
    }

    private var permission: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "hand.raised.circle")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("One last step")
                        .font(.largeTitle.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Give TrackpadLight permission to control your Mac with gestures.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    permissionDetails
                        .padding(.top, 10)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.top, 18)
            }
            .scrollIndicators(.hidden)

            HStack {
                Button("Back") { model.navigate(to: .welcome, reduceMotion: reduceMotion) }
                    .disabled(model.changingStep || model.finishing)
                Spacer()
                let title: LocalizedStringKey = model.hasAccess ? "Open TrackpadLight Settings" : "Open System Settings"
                Button(title, systemImage: model.hasAccess ? "gearshape" : "arrow.up.right.square") {
                    if model.hasAccess {
                        model.openTrackpadSettings()
                    } else {
                        requestTrackpadAccessibility()
                        model.updateAccess(TLAccessibilityAccess(false))
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.changingStep || model.finishing)
            }
            .controlSize(.large)
            .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var permissionDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if #available(macOS 27.3, *) {
                    Text("System & App Protection Override").font(.headline)
                } else {
                    Text("Accessibility").font(.headline)
                }
                Spacer(minLength: 6)
                let status: LocalizedStringKey = model.hasAccess ? "Access granted" : "Not granted"
                Label(status,
                      systemImage: model.hasAccess ? "checkmark.circle.fill" : "circle")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(model.hasAccess ? Color.green : Color.secondary)
            }
            Text("This permission lets TrackpadLight keep the cursor still during gestures and perform your assigned actions.")
                .foregroundStyle(.secondary)
            Divider()
            if #available(macOS 27.3, *) {
                Text("1. Open System Settings and select System & App Protection Override.")
                Text("2. Use + to add TrackpadLight, then allow access.")
            } else {
                Text("1. Open System Settings and select Accessibility under Privacy & Security.")
                Text("2. Add TrackpadLight if needed, then turn on its switch.")
            }
        }
        .font(.callout)
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.55)).allowsHitTesting(false) }
    }
}

private struct Entrance: ViewModifier {
    let progress: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .offset(y: reduceMotion ? 0 : 16 * (1 - progress))
            .blur(radius: reduceMotion ? 0 : 3.5 * (1 - progress))
    }
}

private enum GestureDemoScene: CaseIterable {
    case brightness, volume, corner

    var caption: LocalizedStringKey {
        switch self {
        case .brightness: "Swipe along the edge to change display brightness."
        case .volume: "Swipe along the edge to change volume."
        case .corner: "Assign your own actions to trackpad corners. For example, double-tap to take a screenshot."
        }
    }
}

private struct GestureDemoFrame {
    let scene: GestureDemoScene
    let age: Double
    let reduceMotion: Bool

    init(elapsed: Double, reduceMotion: Bool) {
        let position = max(0, elapsed - 1.2).truncatingRemainder(dividingBy: 10.4)
        if position < 3.2 {
            scene = .brightness
            age = elapsed < 1.2 ? -1 : position
        } else if position < 6.4 {
            scene = .volume
            age = position - 3.2
        } else {
            scene = .corner
            age = position - 6.4
        }
        self.reduceMotion = reduceMotion
    }

    private func unit(_ value: Double) -> Double { min(1, max(0, value)) }
    var fade: Double { unit(age / 0.35) * unit((3.05 - age) / 0.5) }
    var travel: Double {
        let t = unit((age - 0.35) / 2.05)
        return t * t * (3 - 2 * t)
    }
    var level: Double { 0.20 + travel * 0.68 }
    var fingerPosition: Double { reduceMotion ? 0.5 : 0.82 - travel * 0.64 }
    var tap: Double {
        let first = age - 0.52
        let second = age - 0.93
        return (0...0.34).contains(second) ? second / 0.34 : (0...0.34).contains(first) ? first / 0.34 : 1
    }
    var screenshot: Double { unit((age - 1.10) / 0.26) * unit((3.05 - age) / 0.55) }
}

private struct TrackpadGestureDemo: View {
    let surface: NSSize
    let demo: GestureDemoFrame

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let margin = min(86, size.width * 0.24)
            let padWidth = max(1, min(size.width - 2 * margin, size.height * surface.width / surface.height))
            let padHeight = padWidth * surface.height / surface.width
            let pad = CGRect(x: (size.width - padWidth) / 2, y: (size.height - padHeight) / 2,
                             width: padWidth, height: padHeight)
            let edgeWidth = pad.width * min(0.22, 10 / surface.width)
            let cornerHeight = pad.height * min(0.23, 10 / surface.height)

            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(alignment: demo.scene == .brightness ? .leading : .trailing) {
                        if demo.scene != .corner {
                            Color.accentColor.opacity(0.20 * demo.fade).frame(width: edgeWidth)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if demo.scene == .corner {
                            Color.accentColor.opacity(0.25 * demo.fade)
                                .frame(width: edgeWidth, height: cornerHeight)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.separator) }
                    .frame(width: pad.width, height: pad.height)
                    .position(x: pad.midX, y: pad.midY)

                if demo.scene != .corner {
                    let onLeft = demo.scene == .brightness
                    finger
                        .opacity(demo.fade)
                        .position(x: onLeft ? pad.minX + edgeWidth / 2 : pad.maxX - edgeWidth / 2,
                                  y: pad.minY + pad.height * demo.fingerPosition)
                    levelIndicator(onLeft: onLeft)
                        .opacity(demo.fade)
                        .position(x: onLeft ? pad.minX - margin / 2 : pad.maxX + margin / 2, y: pad.midY)
                } else {
                    ZStack {
                        if !demo.reduceMotion {
                            Circle().strokeBorder(Color.accentColor, lineWidth: 1)
                                .frame(width: 14 + 21 * demo.tap, height: 14 + 21 * demo.tap)
                                .opacity((1 - demo.tap) * 0.72)
                        }
                        finger.opacity(1 - demo.tap)
                    }
                    .position(x: pad.maxX - edgeWidth / 2, y: pad.minY + cornerHeight / 2)
                    sampleScreenshot
                        .opacity(demo.screenshot)
                        .position(x: pad.maxX + margin / 2, y: pad.midY)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var finger: some View {
        Circle().fill(Color.accentColor)
            .overlay { Circle().strokeBorder(.background, lineWidth: 1.3) }
            .frame(width: 11, height: 11)
    }

    private func levelIndicator(onLeft: Bool) -> some View {
        let symbol = onLeft ? "sun.max.fill" : (demo.level < 0.45 ? "speaker.wave.1.fill" : demo.level < 0.68 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
        return VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.accentColor.opacity(onLeft ? 0.45 + demo.level * 0.55 : 1))
            // Render the level from this timeline frame, without ProgressView's interpolation.
            Capsule()
                .fill(Color.secondary.opacity(0.20))
                .frame(width: 42, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor)
                        .frame(width: 42 * demo.level, height: 4)
                }
                .transaction { $0.animation = nil }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator.opacity(0.55)) }
    }

    private var sampleScreenshot: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(.secondary.opacity(0.45)).frame(width: 3, height: 3)
                }
            }
            Divider()
            RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.18))
                .frame(height: 15)
            Capsule().fill(.secondary.opacity(0.24)).frame(width: 25, height: 3)
        }
        .padding(6)
        .frame(width: 53)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
    }
}
