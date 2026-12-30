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
    private var cornerDragOrigin: (TLCorner, Double)?
    @Published var editingCorners = false
    @Published var cornerSizes = TLCornerSizes(topLeft: 10, topRight: 10, bottomLeft: 10, bottomRight: 10)
    @Published private(set) var surface = CGSize(width: 120, height: 80)
    @Published var widths = TLZoneWidths(left: 0.083, right: 0.083, top: 0.125, bottom: 0.125)
    @Published private(set) var fingers: [PreviewFinger] = []
    @Published private(set) var aspectRatio = 1.5
    @Published private(set) var available = false

    func open() {
        store.previewActive = true
        editingCorners = false
        widths = store.zoneWidths
        cornerSizes = store.cornerSizes
        surface = TLSurfaceSize(store.trackpadSurfaceSize)
        aspectRatio = surface.width / surface.height
        available = store.trackpadAvailable
    }

    func close() {
        store.previewActive = false
        fingers = []
        finishDrag()
        NSCursor.arrow.set()
    }

    func save() {
        store.zoneWidths = widths
        store.cornerSizes = cornerSizes
    }

    func reset(corners: Bool) {
        finishDrag()
        if corners { cornerSizes = store.defaultCornerSizes }
        else { widths = store.defaultZoneWidths }
    }

    func setSize(_ size: Double, for corner: TLCorner) {
        let value = min(TLMaximumCornerSize(surface), max(5, size))
        switch corner {
        case .topLeft: cornerSizes.topLeft = value
        case .topRight: cornerSizes.topRight = value
        case .bottomLeft: cornerSizes.bottomLeft = value
        case .bottomRight: cornerSizes.bottomRight = value
        @unknown default: break
        }
    }

    func drag(_ corner: TLCorner, by distance: Double) {
        if cornerDragOrigin?.0 != corner { cornerDragOrigin = (corner, TLCornerSize(cornerSizes, corner)) }
        if let cornerDragOrigin { setSize(cornerDragOrigin.1 + distance, for: corner) }
    }

    func drag(_ edge: TLEdge, by delta: Double) {
        if dragOrigin?.edge != edge {
            dragOrigin = (edge, TLZoneWidthForEdge(widths, edge))
        }
        if let dragOrigin { setWidth(dragOrigin.width + delta, for: edge) }
    }

    func finishDrag() { dragOrigin = nil; cornerDragOrigin = nil }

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

extension TLCorner {
    static let zoneOrder: [Self] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
    var onLeft: Bool { self == .topLeft || self == .bottomLeft }
    var atTop: Bool { self == .topLeft || self == .topRight }
    var zoneName: String {
        switch self {
        case .topLeft: String(localized: "Top-left corner")
        case .topRight: String(localized: "Top-right corner")
        case .bottomLeft: String(localized: "Bottom-left corner")
        case .bottomRight: String(localized: "Bottom-right corner")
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

            Picker("Zone type", selection: $model.editingCorners) {
                Text("Edges").tag(false)
                Text("Corners").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: model.editingCorners) { _, _ in model.finishDrag() }

            let usableHeight = NSScreen.main?.visibleFrame.height ?? 720
            let diagramHeight = min(330, max(145, usableHeight - 300))
            let diagramWidth = min(520, diagramHeight * model.aspectRatio)
            diagram
                .frame(width: diagramWidth, height: diagramWidth / model.aspectRatio)
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                if model.editingCorners {
                    ForEach(TLCorner.zoneOrder, id: \.self) { corner in
                        zoneValue(corner.zoneName, millimeters(TLCornerSize(model.cornerSizes, corner)))
                    }
                } else {
                    ForEach(TLEdge.zoneOrder, id: \.self) { edge in
                        zoneValue(edge.zoneName, TLZoneWidthForEdge(model.widths, edge)
                            .formatted(.percent.precision(.fractionLength(0...1))))
                    }
                }
            }
            .accessibilityHidden(true)

            Text(model.available ? "Trackpad actions are paused while you test." : "The built-in trackpad is unavailable.")
                .font(.caption).foregroundStyle(.secondary)

            Divider()
            HStack {
                Button("Restore Zone Defaults", systemImage: "arrow.counterclockwise") { model.reset(corners: model.editingCorners) }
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
            let highlighted = Set(model.fingers.compactMap { finger in
                guard TLCornerContainingPoint(model.cornerSizes, model.surface, finger.x, finger.y) < 0 else { return nil as TLEdge? }
                return TLEdge(rawValue: TLZoneContainingPoint(model.widths, finger.x, finger.y))
            })
            let highlightedCorners = Set(model.fingers.compactMap {
                TLCorner(rawValue: TLCornerContainingPoint(model.cornerSizes, model.surface, $0.x, $0.y))
            })
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .controlBackgroundColor))
                ForEach(TLEdge.zoneOrder, id: \.self) { edge in
                    zone(edge, size: size)
                        .fill(Color.accentColor.opacity(highlighted.contains(edge) ? 0.30 : 0.12))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted.contains(edge))
                        .allowsHitTesting(false)
                    if !model.editingCorners { handle(edge, size: size).zIndex(1) }
                }
                ForEach(TLCorner.zoneOrder, id: \.self) { corner in
                    let bounds = cornerRect(corner, size: size)
                    Rectangle().fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(Color.accentColor.opacity(highlightedCorners.contains(corner) ? 0.42 : 0.20))
                        .frame(width: bounds.width, height: bounds.height)
                        .position(x: bounds.midX, y: bounds.midY)
                        .allowsHitTesting(false)
                    if model.editingCorners { cornerHandle(corner, bounds: bounds, size: size) }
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

    private func zoneValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit().font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func millimeters(_ value: Double) -> String {
        Measurement(value: value, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    private func cornerRect(_ corner: TLCorner, size: CGSize) -> CGRect {
        let box = TLCornerBounds(model.cornerSizes, model.surface, corner)
        return CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                      width: box.width * size.width, height: box.height * size.height)
    }

    private func cornerHandle(_ corner: TLCorner, bounds: CGRect, size: CGSize) -> some View {
        let adjust: (Double) -> Void = { step in
            model.setSize(TLCornerSize(model.cornerSizes, corner) + step, for: corner)
        }
        return Circle().fill(Color.accentColor)
            .frame(width: 9, height: 9)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .focusable()
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(diagramSpace))
                .onChanged { drag in
                    let x = drag.translation.width / size.width * model.surface.width * (corner.onLeft ? 1 : -1)
                    let y = drag.translation.height / size.height * model.surface.height * (corner.atTop ? 1 : -1)
                    model.drag(corner, by: (x + y) / 2)
                }
                .onEnded { _ in model.finishDrag() })
            .onMoveCommand { direction in
                switch direction {
                case .right: adjust(corner.onLeft ? 0.5 : -0.5)
                case .left: adjust(corner.onLeft ? -0.5 : 0.5)
                case .down: adjust(corner.atTop ? 0.5 : -0.5)
                case .up: adjust(corner.atTop ? -0.5 : 0.5)
                @unknown default: break
                }
            }
            .accessibilityElement()
            .accessibilityLabel(corner.zoneName)
            .accessibilityValue(millimeters(TLCornerSize(model.cornerSizes, corner)))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(0.5)
                case .decrement: adjust(-0.5)
                @unknown default: break
                }
            }
            .position(x: corner.onLeft ? bounds.maxX : bounds.minX,
                      y: corner.atTop ? bounds.maxY : bounds.minY)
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
