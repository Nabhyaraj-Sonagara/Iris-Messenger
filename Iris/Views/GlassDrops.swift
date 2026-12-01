import SwiftUI
import AppKit

/// What a glass drop shows.
struct GlassDrop: Identifiable, Equatable {
    enum Kind: Equatable {
        /// A short message in a direct chat; reply goes to that chat.
        case message(conversationID: UUID)
        /// An @mention on the Room's board; reply goes to the Room.
        case roomMention
        /// Someone knocking on a Room you host.
        case knock(PlaceKnock)
    }

    let id = UUID()
    let title: String
    let text: String
    let kind: Kind
}

/// Glass drops (docs/designs/iris-v3.md): while Iris is in the background,
/// a short message arrives as a small glass card near the top-right of the
/// screen, with a reply field, instead of a notification. Knocks on a Room
/// you host arrive the same way. Up to three at once, newest on top.
@MainActor
@Observable
final class GlassDrops {
    static let enabledKey = "drops.enabled"
    static let maxLength = 280
    static let lifetime: TimeInterval = 8

    @ObservationIgnored private var panels: [UUID: NSPanel] = [:]
    @ObservationIgnored private var order: [UUID] = []
    @ObservationIgnored private weak var viewModel: IrisViewModel?
    @ObservationIgnored private weak var places: PlaceEngine?
    @ObservationIgnored private var theme: ThemeManager?

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func attach(viewModel: IrisViewModel, places: PlaceEngine, theme: ThemeManager) {
        self.viewModel = viewModel
        self.places = places
        self.theme = theme
        viewModel.onDrop = { [weak self] drop in self?.show(drop) }
    }

    func show(_ drop: GlassDrop) {
        guard isEnabled, !NSApp.isActive, let viewModel, let places, let theme else { return }
        let panel = DropPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 140),
                              styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let card = GlassDropCard(drop: drop, lifetime: Self.lifetime) { [weak self] in
            self?.dismiss(drop.id)
        }
        .irisTheme(theme)
        .environment(viewModel)
        .environment(places)
        let host = NSHostingView(rootView: card)
        host.frame = panel.contentRect(forFrameRect: panel.frame)
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(NSSize(width: 340, height: max(size.height, 80)))
        panels[drop.id] = panel
        order.insert(drop.id, at: 0)
        while order.count > 3, let oldest = order.last { dismiss(oldest) }
        layout()
        panel.orderFrontRegardless()
    }

    func dismiss(_ id: UUID) {
        panels[id]?.orderOut(nil)
        panels[id] = nil
        order.removeAll { $0 == id }
        layout()
    }

    /// Stacks the cards down from the top-right corner of the main screen.
    private func layout() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        var top = screen.maxY - 12
        for id in order {
            guard let panel = panels[id] else { continue }
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 12, y: top - size.height))
            top -= size.height + 8
        }
    }
}

/// A panel that takes keyboard focus for the reply field without bringing
/// Iris to the front.
private final class DropPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// One glass card: who, what, and a reply field (or Let In / Not Now).
private struct GlassDropCard: View {
    let drop: GlassDrop
    let lifetime: TimeInterval
    let onDismiss: () -> Void

    @Environment(IrisViewModel.self) private var viewModel
    @Environment(PlaceEngine.self) private var places
    @State private var reply = ""
    @State private var hovering = false
    @State private var deadline = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                IrisMark(size: 16)
                Text(drop.title).font(.irisHeadline).lineLimit(1)
                Spacer()
                Button(action: onDismiss) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .accessibilityLabel("Dismiss")
            }
            Text(drop.text)
                .font(.irisCallout)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            switch drop.kind {
            case .knock(let knock):
                HStack {
                    Spacer()
                    Button("Not Now") {
                        Task { await places.deny(knock) }
                        onDismiss()
                    }
                    .plainAccentButtonStyle()
                    Button("Let In") {
                        Task { await places.admit(knock) }
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
                .font(.irisLabel)
            case .message, .roomMention:
                HStack(spacing: Space.s1) {
                    TextField("Reply…", text: $reply)
                        .textFieldStyle(.plain)
                        .font(.irisCallout)
                        .onSubmit(send)
                    Button(action: send) { Image(systemName: "arrow.up") }
                        .buttonStyle(IconButtonStyle(variant: .accent, size: 24))
                        .disabled(reply.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Send")
                }
                .padding(3)
                .padding(.leading, Space.s2)
                .background(Palette.hairline, in: Capsule())
            }
        }
        .padding(Space.s3)
        .frame(width: 340, alignment: .leading)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous), weight: .strong)
        .padding(6)
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { openInIris() }
        .task {
            deadline = Date().addingTimeInterval(lifetime)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if hovering || !reply.isEmpty {
                    deadline = Date().addingTimeInterval(lifetime / 2)
                } else if Date() >= deadline {
                    onDismiss()
                    return
                }
            }
        }
    }

    private func send() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch drop.kind {
        case .message(let conversationID):
            viewModel.send(text, whisper: false, in: conversationID)
        case .roomMention:
            Task { await places.post(text) }
        case .knock:
            return
        }
        onDismiss()
    }

    private func openInIris() {
        if case .message(let conversationID) = drop.kind {
            viewModel.selectedConversationID = conversationID
        }
        NSApp.activate()
        onDismiss()
    }
}
