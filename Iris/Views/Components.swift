import SwiftUI
import AppKit

// The design system's small components: the mark, presence dots, unread
// badges, signal bars, notices, icon buttons, sheets and dividers.

// MARK: - Mark

/// The Iris mark: the messenger's rainbow as three spectrum bands, with
/// the message arriving at their foot. Fixed colours in every theme;
/// never recolour, rotate or animate it.
struct IrisMark: View {
    var size: CGFloat = 64

    var body: some View {
        Canvas { context, canvas in
            let unit = canvas.width / 128
            let foot = CGPoint(x: 64 * unit, y: 100 * unit)
            let bands: [(radius: CGFloat, color: Color)] = [
                (52, Color(red: 0xf0 / 255, green: 0x7a / 255, blue: 0x93 / 255)),
                (34, Color(red: 0xf2 / 255, green: 0xa9 / 255, blue: 0x3b / 255)),
                (16, Color(red: 0x3f / 255, green: 0xbf / 255, blue: 0xc4 / 255))
            ]
            for band in bands {
                var arc = Path()
                arc.addArc(center: foot, radius: band.radius * unit,
                           startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                context.stroke(arc, with: .color(band.color), style: StrokeStyle(lineWidth: 14 * unit, lineCap: .butt))
            }
            let dot = 7 * unit
            context.fill(Path(ellipseIn: CGRect(x: foot.x - dot, y: foot.y - dot, width: dot * 2, height: dot * 2)),
                         with: .color(Color(red: 0x5a / 255, green: 0x3f / 255, blue: 0xd6 / 255)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mark with the name set in the wordmark style beside it.
struct Wordmark: View {
    var markSize: CGFloat = 64

    var body: some View {
        HStack(spacing: Space.s3) {
            IrisMark(size: markSize)
            Text("Iris").serif(.wordmark)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Iris")
    }
}

// MARK: - Presence

/// Whether a Mac is reachable now: a solid green disc when online, a
/// hollow ring when not, so the states differ by shape as well as colour.
struct PresenceDot: View {
    let online: Bool

    var body: some View {
        Group {
            if online {
                Circle().fill(Palette.success)
            } else {
                Circle().strokeBorder(Palette.offline, lineWidth: 1.5)
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityElement()
        .accessibilityLabel(online ? "Online" : "Offline")
    }
}

/// The unread count on a sidebar row. Zero renders nothing.
struct UnreadBadge: View {
    let count: Int
    var max = 99

    var body: some View {
        if count > 0 {
            Text(count > max ? "\(max)+" : "\(count)")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.onAccent)
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color.accentColor, in: Capsule())
                .accessibilityLabel("\(count) unread")
        }
    }
}

// MARK: - Signal

/// Link quality to a peer, from the encrypted 5-second heartbeat. The bar
/// count carries the meaning; colour only reinforces it.
struct SignalBars: View {
    /// Smoothed round-trip time in seconds; nil while measuring.
    let latency: TimeInterval?
    let online: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    private var bars: Int {
        guard let latency else { return 3 }
        if latency < 0.040 { return 3 }
        if latency < 0.120 { return 2 }
        return 1
    }

    private var tint: Color {
        guard online, latency != nil else { return Palette.inkFaint }
        switch bars {
        case 3: return Palette.success
        case 2: return Palette.warning
        default: return Palette.danger
        }
    }

    private var label: String {
        guard online else { return "Offline" }
        guard let latency else { return "Measuring latency…" }
        return "Latency: \(Int((latency * 1000).rounded())) ms"
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                bar(index)
                    .frame(width: 3, height: [5, 9, 14][index])
            }
        }
        .frame(height: 14)
        .opacity(online && latency == nil && pulsing ? 0.35 : 1)
        .onAppear { startPulse() }
        .onChange(of: latency == nil) { _, _ in startPulse() }
        .help(label)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func bar(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 1)
        if !online {
            shape.strokeBorder(Palette.offline, lineWidth: 1)
        } else if latency == nil || index < bars {
            shape.fill(tint)
        } else {
            shape.fill(Palette.hairline)
        }
    }

    private func startPulse() {
        guard online, latency == nil, !reduceMotion else {
            pulsing = false
            return
        }
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulsing = true }
    }
}

// MARK: - Notice

/// A centred strong-glass capsule at the top of a thread: the encryption
/// note, or the changed-key warning. One at a time.
struct NoticeCapsule<Trailing: View>: View {
    enum Tone { case info, warning }

    var tone: Tone = .info
    let systemImage: String
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.s2) {
            Image(systemName: systemImage)
                .foregroundStyle(tone == .warning ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.secondary))
            Text(text)
                .foregroundStyle(tone == .warning ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            trailing
        }
        .font(.system(size: 12))
        .padding(.leading, Space.s3)
        .padding(.trailing, Trailing.self == EmptyView.self ? Space.s3 : 4)
        .padding(.vertical, 6)
        .frame(minHeight: 30)
        .glassSurface(in: Capsule(), weight: .strong)
    }
}

extension NoticeCapsule where Trailing == EmptyView {
    init(tone: Tone = .info, systemImage: String, text: String) {
        self.init(tone: tone, systemImage: systemImage, text: text) { EmptyView() }
    }
}

// MARK: - Icon buttons

/// Round, glyph-only buttons for the composer: 30 pt, muted until hovered,
/// darker when pressed (never scaled). `accent` is for Send only.
struct IconButtonStyle: ButtonStyle {
    enum Variant { case plain, accent }

    var variant: Variant = .plain
    /// A toggle that is on: accent glyph on the selection fill.
    var isOn = false
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, variant: variant, isOn: isOn, size: size)
    }

    private struct IconButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let variant: Variant
        let isOn: Bool
        let size: CGFloat

        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: variant == .accent ? .bold : .medium))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .brightness(configuration.isPressed ? -0.08 : 0)
                .opacity(isEnabled ? 1 : Palette.disabledOpacity)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(Motion.quick, value: hovering)
        }

        private var foreground: AnyShapeStyle {
            switch variant {
            case .accent: return AnyShapeStyle(Palette.onAccent)
            case .plain:
                if isOn { return AnyShapeStyle(.tint) }
                return hovering && isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
            }
        }

        private var fill: AnyShapeStyle {
            switch variant {
            case .accent: return AnyShapeStyle(Color.accentColor)
            case .plain:
                if isOn { return AnyShapeStyle(Palette.selection) }
                return hovering && isEnabled ? AnyShapeStyle(Palette.hairline) : AnyShapeStyle(Color.clear)
            }
        }
    }
}

// MARK: - Sheets

/// The one sheet layout: a serif title, an optional subtitle, content,
/// then buttons (one primary at most).
struct SheetScaffold<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat = 420
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Space.s1) {
                Text(title).serif(.titleSerif)
                if let subtitle {
                    Text(subtitle)
                        .font(.irisCallout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.s6)
            .padding(.top, Space.s5)
            .padding(.bottom, Space.s1)
            content
            HStack(spacing: Space.s2) {
                Spacer()
                actions
            }
            .controlSize(.large)
            .padding(.horizontal, Space.s5)
            .padding(.vertical, Space.s4)
        }
        .frame(width: width)
    }
}

/// A checklist of contacts with a selection limit.
struct ContactPicker: View {
    let contacts: [Contact]
    @Binding var selected: Set<String>
    let limit: Int

    @Environment(IrisViewModel.self) private var viewModel

    var body: some View {
        ForEach(contacts) { contact in
            let isOn = selected.contains(contact.deviceID)
            Button {
                if isOn {
                    selected.remove(contact.deviceID)
                } else if selected.count < limit {
                    selected.insert(contact.deviceID)
                }
            } label: {
                HStack(spacing: 10) {
                    PresenceDot(online: viewModel.isOnline(deviceID: contact.deviceID))
                    Text(contact.displayName)
                    if contact.trust == .verified {
                        Image(systemName: "checkmark.shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Verified")
                    }
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isOn && selected.count >= limit)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

// MARK: - Toast

/// A small glass capsule that drops in from the top of the window.
struct Toast: View {
    let text: String
    var systemImage: String?
    var isError = false

    var body: some View {
        HStack(spacing: Space.s2) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(isError ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.tint))
            }
            Text(text)
        }
        .font(.irisCallout.weight(.medium))
        .padding(.horizontal, Space.s4)
        .frame(height: 34)
        .glassSurface(in: Capsule(), weight: .strong)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Dates

enum DateLabel {
    /// "Today", "Yesterday", "Monday", or "12 March".
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                              to: calendar.startOfDay(for: now)).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.day().month(.wide))
    }

    /// "9:41".
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

/// The divider where a new day starts in a thread: "Today 9:41".
struct DayHeader: View {
    let date: Date

    var body: some View {
        Text("\(DateLabel.day(date)) \(DateLabel.time(date))")
            .font(.irisCaption)
            .foregroundStyle(Palette.inkFaint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.s3)
    }
}

/// A sidebar or list section label ("Devices", "Nearby").
struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.inkFaint)
    }
}
