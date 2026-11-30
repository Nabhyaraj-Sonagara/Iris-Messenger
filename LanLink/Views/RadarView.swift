import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// The radar sidebar (Technical Plan §11): rings for connected, visible and
/// seen in the last 24 h; each peer's angle comes from its peer ID.
struct RadarView: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(ThemeManager.self) private var theme
    @Environment(\.localDeviceID) private var localDeviceID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var contacts: [Contact]

    struct Dot: Identifiable {
        let peerID: String
        let label: String
        let ring: RadarLayout.Ring
        let contact: Contact?
        var id: String { peerID }
    }

    private func dots(now: Date) -> [Dot] {
        var result: [String: Dot] = [:]
        let byPeer = Dictionary(contacts.map { ($0.peerID, $0) }, uniquingKeysWith: { first, _ in first })
        for peer in viewModel.presence.values {
            guard let ring = RadarLayout.ring(state: peer.state, lastSeen: nil, now: now) else { continue }
            let deviceID = router.session(forPeer: peer.peerID)?.deviceID
            let contact = deviceID.flatMap { id in contacts.first { $0.deviceID == id } } ?? byPeer[peer.peerID]
            result[peer.peerID] = Dot(peerID: peer.peerID, label: contact?.displayName ?? peer.name ?? "Unnamed Mac",
                                      ring: ring, contact: contact)
        }
        for contact in contacts where !contact.isRequest && result[contact.peerID] == nil {
            if let ring = RadarLayout.ring(state: nil, lastSeen: contact.lastSeenAt, now: now) {
                result[contact.peerID] = Dot(peerID: contact.peerID, label: contact.displayName, ring: ring, contact: contact)
            }
        }
        for (peerID, seen) in router.lastSeen where result[peerID] == nil && byPeer[peerID] == nil {
            if let ring = RadarLayout.ring(state: nil, lastSeen: seen, now: now) {
                result[peerID] = Dot(peerID: peerID, label: "Unnamed Mac", ring: ring, contact: nil)
            }
        }
        return result.values.sorted { $0.peerID < $1.peerID }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Canvas { context, canvasSize in
                    let centre = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    for ring in RadarLayout.Ring.allCases {
                        let radius = canvasSize.width / 2 * ring.radiusFraction
                        let rect = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
                        context.stroke(Path(ellipseIn: rect), with: .color(theme.bubbleTheme.accent.opacity(0.35)),
                                       style: StrokeStyle(lineWidth: 1, dash: ring == .recent ? [3, 4] : []))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10)),
                                 with: .color(theme.bubbleTheme.accent))
                }
                .frame(width: size, height: size)

                ForEach(dots(now: Date())) { dot in
                    RadarDot(dot: dot, pulse: router.pulses[dot.peerID] ?? 0, reduceMotion: reduceMotion,
                             accent: theme.bubbleTheme.accent,
                             isOpening: viewModel.openingPeerID == dot.peerID)
                        .position(RadarLayout.position(peerID: dot.peerID, ring: dot.ring, size: size))
                        .onTapGesture { viewModel.openChat(withPeer: dot.peerID) }
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let contact = dot.contact, !contact.isRequest else { return false }
                            viewModel.sendFiles(urls, whisper: false,
                                                in: Conversation.directID(localDeviceID, contact.deviceID))
                            return true
                        }
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8)
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text("inner: connected · middle: visible").font(.caption2)
                Text("outer: seen in the last 24 h").font(.caption2)
            }
            .foregroundStyle(.tertiary)
            .padding(8)
        }
        .accessibilityLabel("Radar of nearby Macs")
    }
}

private struct RadarDot: View {
    let dot: RadarView.Dot
    let pulse: Int
    let reduceMotion: Bool
    let accent: Color
    let isOpening: Bool
    @State private var flash = false

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(dot.ring == .connected ? accent : (dot.ring == .visible ? accent.opacity(0.6) : Color.gray.opacity(0.5)))
                    .frame(width: 14, height: 14)
                if flash {
                    Circle().stroke(accent, lineWidth: 2).frame(width: 26, height: 26).transition(.opacity)
                }
                if isOpening { ProgressView().controlSize(.mini) }
            }
            Text(dot.label)
                .font(.caption2)
                .lineLimit(1)
                .frame(maxWidth: 90)
        }
        .contentShape(Rectangle())
        .help(dot.contact == nil ? "Start a chat with \(dot.label)" : "\(dot.label) — drop a file to send it")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(dot.label), \(dot.ring == .connected ? "connected" : dot.ring == .visible ? "visible" : "seen recently")")
        .onChange(of: pulse) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.2)) { flash = true }
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                withAnimation(.easeIn(duration: 0.3)) { flash = false }
            }
        }
    }
}
