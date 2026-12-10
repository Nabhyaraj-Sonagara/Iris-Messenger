import SwiftUI

/// Iris delivers (docs/designs/iris-v3.md): sending launches a tiny Iris,
/// the winged messenger goddess, from your composer to whoever the words
/// are for. She flies a short arc and a rainbow unfurls behind her, band
/// by band. She hovers at the other end, envelope in hand, while the
/// message is on its way; once it's delivered she lets it go in a burst of
/// colour and rises away as the rainbow fades. Under Reduce Motion
/// nothing flies.
/// The window's coordinate space for arc anchors.
enum ArcSpace {
    static let name = "iris.place"
}

@MainActor
@Observable
final class ArcCenter {
    /// Iris's flight, start to finish.
    nonisolated static let drawDuration: TimeInterval = 0.9
    /// The hand-off: burst, rise and fade.
    nonisolated static let fadeDuration: TimeInterval = 0.8
    nonisolated static let maxHold: TimeInterval = 8

    struct Arc: Identifiable {
        let id = UUID()
        let from: CGPoint
        let to: CGPoint
        let start: Date
        var deliveredAt: Date?
        /// False when she gave up waiting (`maxHold`): no burst.
        var delivered = false
        let isDelivered: @MainActor () -> Bool
    }

    private(set) var arcs: [Arc] = []
    /// Frames of the views arcs start and end at, in the window's space.
    @ObservationIgnored var anchors: [String: CGRect] = [:]
    @ObservationIgnored private var poll: Task<Void, Never>?

    /// Launches a flight between two anchors, if both are on screen. The
    /// first target on screen wins.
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
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                let now = Date()
                for index in self.arcs.indices where self.arcs[index].deliveredAt == nil {
                    let arc = self.arcs[index]
                    let age = now.timeIntervalSince(arc.start)
                    guard age >= Self.drawDuration else { continue }
                    if arc.isDelivered() {
                        self.arcs[index].deliveredAt = now
                        self.arcs[index].delivered = true
                    } else if age >= Self.maxHold {
                        self.arcs[index].deliveredAt = now
                    }
                }
                // Only touch `arcs` when one has finished: every write
                // redraws the layer, even when nothing was removed.
                let finished: (Arc) -> Bool = {
                    guard let done = $0.deliveredAt else { return false }
                    return now.timeIntervalSince(done) > Self.fadeDuration
                }
                if self.arcs.contains(where: finished) { self.arcs.removeAll(where: finished) }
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

/// Draws every flight above the window. Never takes clicks.
struct ArcLayer: View {
    @Environment(ArcCenter.self) private var center
    @Environment(\.irisStyle) private var style

    var body: some View {
        // Nothing at all in the window while no one is flying.
        if !center.arcs.isEmpty {
            TimelineView(.animation(minimumInterval: 1 / 60)) { context in
                Canvas { canvas, _ in
                    for arc in center.arcs {
                        IrisFlight(arc: arc, now: context.date, robe: style.accent).draw(in: &canvas)
                    }
                }
            }
            // Rendered on the GPU in one pass. The drawing uses no filters
            // (blur would force a full-window offscreen layer every frame).
            .drawingGroup()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// One flight: the rainbow behind her, then Iris herself.
struct IrisFlight {
    let arc: ArcCenter.Arc
    let now: Date
    let robe: Color

    private static let bandWidth: CGFloat = 3
    private static let samples = 56

    private var control: CGPoint {
        let distance = hypot(arc.to.x - arc.from.x, arc.to.y - arc.from.y)
        return CGPoint(x: (arc.from.x + arc.to.x) / 2, y: min(arc.from.y, arc.to.y) - distance * 0.35)
    }

    private func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t, c = control
        return CGPoint(x: u * u * arc.from.x + 2 * u * t * c.x + t * t * arc.to.x,
                       y: u * u * arc.from.y + 2 * u * t * c.y + t * t * arc.to.y)
    }

    private func tangent(_ t: CGFloat) -> CGVector {
        let c = control
        let dx = 2 * (1 - t) * (c.x - arc.from.x) + 2 * t * (arc.to.x - c.x)
        let dy = 2 * (1 - t) * (c.y - arc.from.y) + 2 * t * (arc.to.y - c.y)
        let length = max(hypot(dx, dy), 0.001)
        return CGVector(dx: dx / length, dy: dy / length)
    }

    func draw(in canvas: inout GraphicsContext) {
        let elapsed = now.timeIntervalSince(arc.start)
        let flight = min(1, max(0, elapsed / ArcCenter.drawDuration))
        // Ease in and out: she sets off, glides, and slows to arrive.
        let eased = CGFloat(flight < 0.5 ? 4 * flight * flight * flight : 1 - pow(-2 * flight + 2, 3) / 2)
        let handOff = arc.deliveredAt.map { now.timeIntervalSince($0) } ?? 0
        let fade = arc.deliveredAt == nil ? 1 : max(0, 1 - handOff / ArcCenter.fadeDuration)
        guard fade > 0, eased > 0.001 else { return }

        drawRainbow(upTo: eased, opacity: (flight < 1 ? 0.95 : 0.7) * fade, in: &canvas)
        if arc.delivered { drawBurst(age: handOff, in: &canvas) }

        var position = point(eased)
        if flight >= 1 {
            // Hovering at the door, then rising away after the hand-off.
            position.y += CGFloat(sin(elapsed * 4)) * 1.5 - CGFloat(handOff) * 46
        }
        let heading = tangent(eased)
        let tilt = flight >= 1 ? 0 : max(-0.45, min(0.45, atan2(heading.dy, abs(heading.dx)) * 0.6))
        drawIris(at: position, facingRight: arc.to.x >= arc.from.x, tilt: tilt, time: elapsed,
                 carrying: !arc.delivered, opacity: fade, in: &canvas)
    }

    // MARK: - The rainbow

    /// Six bands, wide in the middle and narrowing to each end, drawn up
    /// to where Iris is.
    private func drawRainbow(upTo end: CGFloat, opacity: Double, in canvas: inout GraphicsContext) {
        let count = max(2, Int(CGFloat(Self.samples) * end))
        let ts = (0...count).map { CGFloat($0) / CGFloat(count) * end }
        // Bands stack outward on the side the curve bows toward.
        let mid = point(0.5), bow = CGVector(dx: control.x - mid.x, dy: control.y - mid.y)
        let t5 = tangent(0.5)
        let side: CGFloat = (-t5.dy * bow.dx + t5.dx * bow.dy) >= 0 ? 1 : -1

        // A soft glow from two wide, faint strokes: as cheap as a line.
        var spine = Path()
        spine.addLines(ts.map(point))
        let shading = GraphicsContext.Shading.linearGradient(Gradient(colors: Palette.prism),
                                                             startPoint: arc.from, endPoint: arc.to)
        for (width, alpha) in [(CGFloat(9), 0.07), (CGFloat(6), 0.10)] {
            var glow = canvas
            glow.opacity = opacity * alpha
            glow.stroke(spine, with: shading,
                        style: StrokeStyle(lineWidth: Self.bandWidth * width, lineCap: .round, lineJoin: .round))
        }

        var bands = canvas
        bands.opacity = opacity
        for (index, color) in Palette.prism.enumerated() {
            // Rose outermost, violet innermost, like the real thing.
            let offset = (2.5 - CGFloat(index)) * Self.bandWidth * side
            var path = Path()
            path.addLines(ts.map { t in
                let p = point(t), d = tangent(t)
                // Full width through the middle, tapering at both feet and
                // to a point just behind her while she flies.
                let width = sqrt(max(0, sin(.pi * t))) * min(1, (end - t) / 0.06 + 0.25)
                return CGPoint(x: p.x - d.dy * offset * width, y: p.y + d.dx * offset * width)
            })
            bands.stroke(path, with: .color(color),
                         style: StrokeStyle(lineWidth: Self.bandWidth + 0.6, lineCap: .round, lineJoin: .round))
        }
    }

    /// Colour scattering from where she let the message go.
    private func drawBurst(age: TimeInterval, in canvas: inout GraphicsContext) {
        let progress = min(1, age / ArcCenter.fadeDuration)
        let radius = 6 + CGFloat(progress) * 26
        var sparks = canvas
        sparks.opacity = 1 - progress
        for (index, color) in (Palette.prism + Palette.prism).enumerated() {
            let angle = Double(index) / 12 * 2 * .pi
            let center = CGPoint(x: arc.to.x + CGFloat(cos(angle)) * radius, y: arc.to.y + CGFloat(sin(angle)) * radius)
            let size = 3.2 * (1 - CGFloat(progress) * 0.6)
            sparks.fill(Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2,
                                               width: size, height: size)), with: .color(color))
        }
    }

    // MARK: - Iris

    /// About 36 pt across: golden head, a robe in the theme's colour streaming
    /// behind, rainbow wings beating, and the envelope held out in front.
    private func drawIris(at position: CGPoint, facingRight: Bool, tilt: CGFloat, time: TimeInterval,
                          carrying: Bool, opacity: Double, in canvas: inout GraphicsContext) {
        var ctx = canvas
        ctx.opacity = opacity
        ctx.translateBy(x: position.x, y: position.y)
        ctx.scaleBy(x: facingRight ? 1 : -1, y: 1)
        ctx.rotate(by: .radians(Double(tilt)))
        ctx.scaleBy(x: 1.5, y: 1.5)

        let beat = CGFloat(sin(time * 17))
        let wingGradient = Gradient(colors: Palette.prism)

        // A soft light around her: a radial fade, no blur.
        var halo = ctx
        halo.opacity = 0.2
        halo.fill(Path(ellipseIn: CGRect(x: -16, y: -18, width: 32, height: 34)),
                  with: .radialGradient(Gradient(colors: [.white, .white.opacity(0)]),
                                        center: CGPoint(x: 0, y: -1), startRadius: 0, endRadius: 16))

        // Far wing, a beat behind and dimmer.
        var far = ctx
        far.opacity = 0.55
        far.fill(wing(beat: CGFloat(sin(time * 17 - 0.6)), reach: 0.8),
                 with: .linearGradient(wingGradient, startPoint: CGPoint(x: -15, y: -21), endPoint: CGPoint(x: 0, y: -2)))

        // Robe: from the shoulders, streaming back and down.
        let sway = CGFloat(sin(time * 9)) * 1.2
        var robePath = Path()
        robePath.move(to: CGPoint(x: -1.5, y: -3.5))
        robePath.addLine(to: CGPoint(x: 2.5, y: -3.5))
        robePath.addQuadCurve(to: CGPoint(x: 2, y: 7), control: CGPoint(x: 4.5, y: 2))
        robePath.addQuadCurve(to: CGPoint(x: -15, y: 7 + sway), control: CGPoint(x: -5, y: 10))
        robePath.addQuadCurve(to: CGPoint(x: -1.5, y: -3.5), control: CGPoint(x: -6, y: 1))
        robePath.closeSubpath()
        ctx.fill(robePath, with: .linearGradient(Gradient(colors: [robe.opacity(0.95), robe.opacity(0.55)]),
                                                 startPoint: CGPoint(x: 0, y: -4), endPoint: CGPoint(x: -14, y: 8)))
        ctx.stroke(robePath, with: .color(.white.opacity(0.55)), lineWidth: 0.6)

        // Near wing over the robe.
        ctx.fill(wing(beat: beat, reach: 1),
                 with: .linearGradient(wingGradient, startPoint: CGPoint(x: -15, y: -21), endPoint: CGPoint(x: 0, y: -2)))
        ctx.stroke(wing(beat: beat, reach: 1), with: .color(.white.opacity(0.6)), lineWidth: 0.5)

        // Head and hair.
        let gold = Color(red: 0.96, green: 0.80, blue: 0.52)
        ctx.fill(Path(ellipseIn: CGRect(x: -2.6, y: -10.4, width: 3.6, height: 3.6)), with: .color(.brown.opacity(0.85)))
        ctx.fill(Path(ellipseIn: CGRect(x: -0.6, y: -10, width: 5, height: 5)), with: .color(gold))

        // Arm reaching forward, and the message.
        var arm = Path()
        arm.move(to: CGPoint(x: 2, y: -2.5))
        arm.addQuadCurve(to: CGPoint(x: 8.5, y: -3), control: CGPoint(x: 5, y: -1))
        ctx.stroke(arm, with: .color(gold), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        if carrying {
            let envelope = CGRect(x: 7.5, y: -6.5, width: 8, height: 5.6)
            ctx.fill(Path(roundedRect: envelope, cornerRadius: 1), with: .color(.white))
            ctx.stroke(Path(roundedRect: envelope, cornerRadius: 1), with: .color(robe), lineWidth: 0.7)
            var flap = Path()
            flap.move(to: CGPoint(x: envelope.minX + 0.6, y: envelope.minY + 0.6))
            flap.addLine(to: CGPoint(x: envelope.midX, y: envelope.midY + 0.4))
            flap.addLine(to: CGPoint(x: envelope.maxX - 0.6, y: envelope.minY + 0.6))
            ctx.stroke(flap, with: .color(robe), lineWidth: 0.6)
        }
    }

    /// A feathered wing from the shoulder, sweeping up and back. `beat`
    /// (-1...1) lifts and lowers the tip.
    private func wing(beat: CGFloat, reach: CGFloat) -> Path {
        let tip = CGPoint(x: -15 * reach, y: -15 - beat * 6)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -4))
        path.addQuadCurve(to: tip, control: CGPoint(x: -3, y: -17 - beat * 4))
        // Scalloped trailing edge: three feathers back to the shoulder.
        let feathers = 3
        var last = tip
        for index in 1...feathers {
            let f = CGFloat(index) / CGFloat(feathers)
            let sag: CGFloat = 12 * (1 - f) * f
            let x: CGFloat = tip.x * (1 - f) + 0.5 * f
            let y: CGFloat = tip.y * (1 - f) - 1.5 * f + sag
            let next = CGPoint(x: x, y: y)
            let bulge = CGPoint(x: (last.x + x) / 2 - 1.5, y: (last.y + y) / 2 + 3.2)
            path.addQuadCurve(to: next, control: bulge)
            last = next
        }
        path.closeSubpath()
        return path
    }
}
