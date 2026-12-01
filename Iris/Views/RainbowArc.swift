import SwiftUI

/// The rainbow arc (docs/designs/iris-v3.md): sending draws a short
/// spectrum arc from your words to whoever they're for. It draws in 0.6 s,
/// holds at half strength while the message is on its way, and brightens
/// and fades once it's delivered. Iris was the messenger, and the rainbow
/// her path. Under Reduce Motion there's no arc.
/// The window's coordinate space for arc anchors.
enum ArcSpace {
    static let name = "iris.place"
}

@MainActor
@Observable
final class ArcCenter {
    static let drawDuration: TimeInterval = 0.6
    static let fadeDuration: TimeInterval = 0.5
    static let maxHold: TimeInterval = 8

    struct Arc: Identifiable {
        let id = UUID()
        let from: CGPoint
        let to: CGPoint
        let start: Date
        var deliveredAt: Date?
        let isDelivered: @MainActor () -> Bool
    }

    private(set) var arcs: [Arc] = []
    /// Frames of the views arcs start and end at, in the window's space.
    @ObservationIgnored var anchors: [String: CGRect] = [:]
    @ObservationIgnored private var poll: Task<Void, Never>?

    /// Launches an arc between two anchors, if both are on screen.
    func launch(from: String, to targets: [String], isDelivered: @escaping @MainActor () -> Bool) {
        guard let origin = anchors[from],
              let target = targets.lazy.compactMap({ self.anchors[$0] }).first else { return }
        let start = CGPoint(x: origin.midX, y: origin.midY)
        let end = CGPoint(x: target.midX, y: target.midY)
        guard hypot(end.x - start.x, end.y - start.y) > 40 else { return }
        arcs.append(Arc(from: start, to: end, start: Date(), isDelivered: isDelivered))
        startPolling()
    }

    private func startPolling() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self else { return }
                let now = Date()
                for index in self.arcs.indices where self.arcs[index].deliveredAt == nil {
                    let arc = self.arcs[index]
                    let drawn = now.timeIntervalSince(arc.start) >= Self.drawDuration
                    if drawn && (arc.isDelivered() || now.timeIntervalSince(arc.start) >= Self.maxHold) {
                        self.arcs[index].deliveredAt = now
                    }
                }
                self.arcs.removeAll {
                    guard let done = $0.deliveredAt else { return false }
                    return now.timeIntervalSince(done) > Self.fadeDuration
                }
                if self.arcs.isEmpty {
                    self.poll = nil
                    return
                }
            }
        }
    }
}

extension View {
    /// Records this view's frame as an arc anchor.
    func arcAnchor(_ key: String, in center: ArcCenter?) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(ArcSpace.name))
        } action: { frame in
            center?.anchors[key] = frame
        }
    }
}

/// Draws the arcs above the window. Never takes clicks.
struct ArcLayer: View {
    @Environment(ArcCenter.self) private var center

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: center.arcs.isEmpty)) { context in
            Canvas { canvas, _ in
                for arc in center.arcs {
                    draw(arc, at: context.date, in: &canvas)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ arc: ArcCenter.Arc, at now: Date, in canvas: inout GraphicsContext) {
        let elapsed = now.timeIntervalSince(arc.start)
        let progress = min(1, max(0, elapsed / ArcCenter.drawDuration))
        let eased = 1 - pow(1 - progress, 3)
        let opacity: Double
        if let done = arc.deliveredAt {
            let fade = now.timeIntervalSince(done) / ArcCenter.fadeDuration
            opacity = max(0, 1 - fade)
        } else if progress < 1 {
            opacity = 1
        } else {
            opacity = 0.5
        }
        guard opacity > 0 else { return }

        let distance = hypot(arc.to.x - arc.from.x, arc.to.y - arc.from.y)
        let mid = CGPoint(x: (arc.from.x + arc.to.x) / 2, y: (arc.from.y + arc.to.y) / 2)
        let control = CGPoint(x: mid.x, y: min(arc.from.y, arc.to.y) - distance * 0.35)
        var path = Path()
        path.move(to: arc.from)
        path.addQuadCurve(to: arc.to, control: control)
        let visible = path.trimmedPath(from: 0, to: eased)

        var layer = canvas
        layer.opacity = opacity
        let gradient = Gradient(colors: Palette.prism)
        layer.addFilter(.blur(radius: 6))
        layer.stroke(visible, with: .linearGradient(gradient, startPoint: arc.from, endPoint: arc.to),
                     style: StrokeStyle(lineWidth: 6, lineCap: .round))
        var line = canvas
        line.opacity = opacity
        line.stroke(visible, with: .linearGradient(gradient, startPoint: arc.from, endPoint: arc.to),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
    }
}
