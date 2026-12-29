import AppKit
import SwiftUI

private let touchPreviewFrames = Notification.Name("TrackpadLightTouchPreviewFrame")
private let diagramSpace = "TrackpadZoneDiagram"

struct PreviewFinger: Identifiable, Equatable {
    let id: Int32
    let x: Double
    let y: Double
}

final class ZoneEditorModel: ObservableObject {
    private let store = TLSettingsStore.shared
    private var dragOrigin: (edge: TLEdge, width: Double)?
    @Published var widths = TLZoneWidths(left: 0.083, right: 0.083, top: 0.125, bottom: 0.125)
    @Published private(set) var fingers: [PreviewFinger] = []
    @Published private(set) var aspectRatio = 1.5
    @Published private(set) var available = false

    func open() {
        store.previewActive = true
        widths = store.zoneWidths
        let size = store.trackpadSurfaceSize
        aspectRatio = size.height > 0 && size.width > 0 ? size.width / size.height : 1.5
        available = store.trackpadAvailable
    }

    func close() {
        store.previewActive = false
        fingers = []
        finishDrag()
        NSCursor.arrow.set()
    }

    func save() { store.zoneWidths = widths }
    func reset() {
        finishDrag()
        widths = store.defaultZoneWidths
    }

    func drag(_ edge: TLEdge, by delta: Double) {
        if dragOrigin?.edge != edge {
            dragOrigin = (edge, TLZoneWidthForEdge(widths, edge))
        }
        if let dragOrigin { setWidth(dragOrigin.width + delta, for: edge) }
    }

    func finishDrag() { dragOrigin = nil }

    func setWidth(_ width: Double, for edge: TLEdge) {
        let value = min(TLMaximumZoneWidth, max(TLMinimumZoneWidth, width))
        switch edge {
        case .left: widths.left = value
        case .right: widths.right = value
        case .top: widths.top = value
        case .bottom: widths.bottom = value
        @unknown default: break
        }
    }

    func receive(_ data: Data) {
        let stride = MemoryLayout<TLPreviewContact>.stride
        let next = data.withUnsafeBytes { buffer in
            Swift.stride(from: 0, to: buffer.count / stride * stride, by: stride).map { offset in
                let contact = buffer.loadUnaligned(fromByteOffset: offset, as: TLPreviewContact.self)
                return PreviewFinger(id: contact.identifier, x: Double(contact.x), y: Double(contact.y))
            }
        }
        if next != fingers { fingers = next }
    }
}

private extension TLEdge {
    static let zoneOrder: [Self] = [.left, .right, .top, .bottom]
    var vertical: Bool { self == .left || self == .right }

    var zoneName: String {
        switch self {
        case .left: String(localized: "Left edge")
        case .right: String(localized: "Right edge")
        case .top: String(localized: "Top edge")
        case .bottom: String(localized: "Bottom edge")
        @unknown default: ""
        }
    }
}

struct ZoneEditor: View {
    @ObservedObject var model: ZoneEditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Active Zones").font(.headline)
                Text("Drag the inner edges to set where gestures begin. Touch the trackpad to test the zones.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let diagramWidth = min(520, 330 * model.aspectRatio)
            diagram
                .frame(width: diagramWidth, height: diagramWidth / model.aspectRatio)
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                ForEach(TLEdge.zoneOrder, id: \.self) { edge in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(edge.zoneName).font(.caption).foregroundStyle(.secondary)
                        Text(TLZoneWidthForEdge(model.widths, edge), format: .percent.precision(.fractionLength(0...1)))
                            .monospacedDigit().font(.callout.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)

            Text(model.available ? "Trackpad actions are paused while you test." : "The built-in trackpad is unavailable.")
                .font(.caption).foregroundStyle(.secondary)

            Divider()
            HStack {
                Button("Restore Zone Defaults", systemImage: "arrow.counterclockwise") { model.reset() }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    model.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 592)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: touchPreviewFrames)) { notification in
            if let data = notification.object as? Data { model.receive(data) }
        }
    }

    private var diagram: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let highlighted = Set(model.fingers.compactMap {
                TLEdge(rawValue: TLZoneContainingPoint(model.widths, $0.x, $0.y))
            })
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .controlBackgroundColor))
                ForEach(TLEdge.zoneOrder, id: \.self) { edge in
                    zone(edge, size: size)
                        .fill(Color.accentColor.opacity(highlighted.contains(edge) ? 0.30 : 0.12))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted.contains(edge))
                        .allowsHitTesting(false)
                    handle(edge, size: size)
                }
                ZStack {
                    ForEach(model.fingers) { finger in
                        Circle()
                            .fill(.primary)
                            .overlay { Circle().strokeBorder(.background, lineWidth: 1.5) }
                            .frame(width: 11, height: 11)
                            .position(x: finger.x * size.width, y: (1 - finger.y) * size.height)
                            .transition(.opacity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.fingers.map(\.id))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.separator).allowsHitTesting(false) }
            .coordinateSpace(name: diagramSpace)
        }
    }

    private func innerRect(_ size: CGSize) -> CGRect {
        let widths = model.widths
        return CGRect(x: widths.left * size.width, y: widths.top * size.height,
                      width: (1 - widths.left - widths.right) * size.width,
                      height: (1 - widths.top - widths.bottom) * size.height)
    }

    private func zone(_ edge: TLEdge, size: CGSize) -> Path {
        let inner = innerRect(size)
        let tl = CGPoint(x: inner.minX, y: inner.minY)
        let tr = CGPoint(x: inner.maxX, y: inner.minY)
        let bl = CGPoint(x: inner.minX, y: inner.maxY)
        let br = CGPoint(x: inner.maxX, y: inner.maxY)
        let points: [CGPoint]
        switch edge {
        case .left: points = [.zero, tl, bl, CGPoint(x: 0, y: size.height)]
        case .right: points = [CGPoint(x: size.width, y: 0), tr, br, CGPoint(x: size.width, y: size.height)]
        case .top: points = [.zero, CGPoint(x: size.width, y: 0), tr, tl]
        case .bottom: points = [CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height), br, bl]
        @unknown default: return Path()
        }
        return Path { path in
            path.addLines(points)
            path.closeSubpath()
        }
    }

    private func handle(_ edge: TLEdge, size: CGSize) -> some View {
        let inner = innerRect(size)
        let vertical = edge.vertical
        let center = CGPoint(
            x: vertical ? (edge == .left ? inner.minX : inner.maxX) : inner.midX,
            y: vertical ? inner.midY : (edge == .top ? inner.minY : inner.maxY)
        )
        let current = TLZoneWidthForEdge(model.widths, edge)
        let adjust: (Double) -> Void = { step in model.setWidth(TLZoneWidthForEdge(model.widths, edge) + step, for: edge) }
        return ZStack {
            Rectangle().fill(Color.accentColor.opacity(0.48))
                .frame(width: vertical ? 1 : inner.width, height: vertical ? inner.height : 1)
            Capsule().fill(Color.accentColor)
                .frame(width: vertical ? 5 : 25, height: vertical ? 25 : 5)
        }
        .frame(width: vertical ? 26 : inner.width, height: vertical ? inner.height : 26)
        .contentShape(Rectangle())
        .focusable()
        .focusEffectDisabled()
        .onHover { hovering in
            (hovering ? (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown) : .arrow).set()
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(diagramSpace))
            .onChanged { drag in
                let x = drag.translation.width / size.width
                let y = drag.translation.height / size.height
                switch edge {
                case .left: model.drag(edge, by: x)
                case .right: model.drag(edge, by: -x)
                case .top: model.drag(edge, by: y)
                case .bottom: model.drag(edge, by: -y)
                @unknown default: break
                }
            }
            .onEnded { _ in model.finishDrag() })
        .onMoveCommand { direction in
            switch (edge, direction) {
            case (.left, .right), (.right, .left), (.top, .down), (.bottom, .up): adjust(0.01)
            case (.left, .left), (.right, .right), (.top, .up), (.bottom, .down): adjust(-0.01)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel(edge.zoneName)
        .accessibilityValue(current.formatted(.percent.precision(.fractionLength(0...1))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(0.01)
            case .decrement: adjust(-0.01)
            @unknown default: break
            }
        }
        .position(center)
    }
}
