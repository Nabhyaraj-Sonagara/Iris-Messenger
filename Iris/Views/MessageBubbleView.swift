import SwiftUI

/// Where a bubble sits in a run of messages from one sender. Inside a run
/// the corner nearest the sender tightens, so the run reads as one block.
enum BubblePosition {
    case single, first, middle, last

    init(startsRun: Bool, endsRun: Bool) {
        switch (startsRun, endsRun) {
        case (true, true): self = .single
        case (true, false): self = .first
        case (false, false): self = .middle
        case (false, true): self = .last
        }
    }

    func shape(fromMe: Bool) -> UnevenRoundedRectangle {
        let big = Radius.bubble, small = Radius.xs
        let top = self == .middle || self == .last ? small : big
        let bottom = self == .first || self == .middle ? small : big
        return UnevenRoundedRectangle(topLeadingRadius: fromMe ? big : top,
                                      bottomLeadingRadius: fromMe ? big : bottom,
                                      bottomTrailingRadius: fromMe ? bottom : big,
                                      topTrailingRadius: fromMe ? top : big,
                                      style: .continuous)
    }
}

/// One message. Yours are `bubbleSent` with the prism rim, the signature
/// Iris detail; theirs are solid `bubbleReceived`. Time and status show
/// under the last bubble of a run.
///
/// WHISPER: a received whisper stays blurred, with a "Hover to reveal"
/// hint, until hovered or focused (it takes keyboard focus). The sender
/// sees their own whispers clearly, marked with a moon.
///
/// ATTACHMENTS: images show inline; other files as a card with the
/// spectrum progress track while they transfer.
struct MessageBubbleView: View {
    let message: Message
    var isGroup = false
    var startsRun = true
    var endsRun = true
    /// Just came in: rises 4 pt and fades in. History never animates.
    var arriving = false
    /// Puts this message in the composer to edit. Nil when it can't be
    /// edited. A reference rather than a closure, so SwiftUI can tell an
    /// unchanged bubble is unchanged and skip it when the thread refreshes.
    var editor: ThreadEditor?
    /// Being edited right now: the bubble dims slightly.
    var isEditing = false

    @Environment(IrisViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID
    @Environment(\.messageTextScale) private var textScale

    @State private var isHovering = false
    /// The delivery tooltip needs an outbox fetch; only do it while the
    /// pointer is over the status.
    @State private var hoveringStatus = false
    @FocusState private var isFocused: Bool

    private var isFromMe: Bool { message.senderID == localDeviceID }
    /// Only a whisper from someone else can ever be blurred. Every other
    /// bubble carries no blur filter at all: even at radius 0 a blur makes
    /// its own offscreen layer, and a long thread of them made every frame
    /// of the Iris animation recomposite the whole list.
    private var hideable: Bool { message.isWhisper && !isFromMe }
    private var obscured: Bool { hideable && !isHovering && !isFocused }
    private var progress: Double? { viewModel.transferProgress[message.id] }
    private var position: BubblePosition { BubblePosition(startsRun: startsRun, endsRun: endsRun) }

    private var isEdited: Bool { viewModel.isEdited(message.id) }

    /// Problems and edits always show, even mid-run.
    private var showsMeta: Bool {
        endsRun || message.status == .failed || message.status == .refused || message.arrivedLate || isEdited
    }

    var body: some View {
        if let event = message.systemEvent {
            Text(event)
                .font(.irisCaption)
                .foregroundStyle(Palette.inkFaint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.s3)
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                if isFromMe { Spacer(minLength: 0) }
                VStack(alignment: isFromMe ? .trailing : .leading, spacing: Space.s1) {
                    if isGroup && !isFromMe && startsRun {
                        Text(viewModel.displayName(for: message.senderID))
                            .font(.irisCaption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Space.s3)
                    }
                    content
                    if showsMeta { metaRow }
                }
                .containerRelativeFrame(.horizontal, alignment: isFromMe ? .trailing : .leading) { width, _ in
                    min(width * 0.72, 440)
                }
                if !isFromMe { Spacer(minLength: 0) }
            }
            .padding(.top, startsRun ? Space.s4 : Space.hair)
            .modifier(ArrivalEffect(active: arriving))
        }
    }

    @ViewBuilder
    private var content: some View {
        if message.isAttachment {
            attachmentContent
        } else {
            textBubble
        }
    }

    // MARK: - Text

    private var textBubble: some View {
        Text(message.text)
            .font(.irisBody(scale: textScale))
            .lineSpacing(3 * textScale)
            .modifier(WhisperBlur(active: hideable, radius: obscured ? 6 : 0))
            .padding(.horizontal, Space.s3)
            .padding(.vertical, Space.s2)
            .bubble(fromMe: isFromMe, position: position)
            .opacity(isEditing ? 0.55 : 1)
            .overlay { if obscured { WhisperHint() } }
            .animation(Motion.reveal, value: obscured)
            .animation(Motion.quick, value: isEditing)
            .onHover { isHovering = $0 }
            .focusable(message.isWhisper && !isFromMe)
            .focused($isFocused)
            .textSelection(.enabled)
            .contextMenu {
                if let editor {
                    Button("Edit") { editor.begin(message) }
                }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                }
            }
            .accessibilityLabel(message.isWhisper && !isFromMe ? "Whisper: \(message.text)" : message.text)
    }

    // MARK: - Attachments

    @ViewBuilder
    private var attachmentContent: some View {
        if let url = viewModel.attachmentURL(for: message) {
            if message.isImageAttachment {
                imageBubble(url)
            } else {
                AttachmentCard(name: message.attachmentName ?? "File", size: message.attachmentSize ?? 0,
                               state: isFromMe && message.status == .queued ? .sending(progress ?? 0) : .done,
                               onOpen: { viewModel.openAttachment(message) },
                               onSave: { viewModel.saveAttachment(message) },
                               onReveal: { viewModel.revealAttachment(message) })
                    .modifier(WhisperBlur(active: hideable, radius: obscured ? 6 : 0))
                    .onHover { isHovering = $0 }
                    .contextMenu { attachmentMenu }
            }
        } else {
            AttachmentCard(name: message.attachmentName ?? "File", size: message.attachmentSize ?? 0,
                           state: message.status == .failed ? .failed : .receiving(progress ?? 0))
        }
    }

    private func imageBubble(_ url: URL) -> some View {
        let shape = position.shape(fromMe: isFromMe)
        return AttachmentThumbnailView(url: url)
            .modifier(WhisperBlur(active: hideable, radius: obscured ? 18 : 0))
            .clipShape(shape)
            .overlay { shape.stroke(Palette.hairline, lineWidth: 1) }
            .overlay { if obscured { WhisperHint() } }
            .overlay { sendingProgressOverlay }
            .animation(Motion.reveal, value: obscured)
            .onHover { isHovering = $0 }
            .focusable(message.isWhisper && !isFromMe)
            .focused($isFocused)
            .onTapGesture(count: 2) { viewModel.openAttachment(message) }
            .contextMenu { attachmentMenu }
            .accessibilityLabel(message.attachmentName ?? "Photo")
    }

    /// A ring of progress over an image while it uploads.
    @ViewBuilder
    private var sendingProgressOverlay: some View {
        if isFromMe, message.status == .queued, let progress {
            ZStack {
                Circle().fill(.black.opacity(0.35)).frame(width: 44, height: 44)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 30, height: 30)
            }
        }
    }

    @ViewBuilder
    private var attachmentMenu: some View {
        if message.attachmentFile != nil {
            Button("Open") { viewModel.openAttachment(message) }
            Button("Save As…") { viewModel.saveAttachment(message) }
            Button("Show in Finder") { viewModel.revealAttachment(message) }
            if message.isImageAttachment {
                Button("Copy Image") { viewModel.copyImageAttachment(message) }
            }
        }
    }

    // MARK: - Time and status

    private var metaRow: some View {
        HStack(spacing: Space.s1) {
            if message.isWhisper {
                Image(systemName: "moon.fill").help("Whisper").accessibilityLabel("Whisper")
            }
            if message.arrivedLate {
                Text("Arrived late ·").italic()
            }
            if isEdited {
                Text("Edited ·")
                    .help(viewModel.edits.editedAt[message.id].map { "Edited \(DateLabel.time($0))" } ?? "Edited")
            }
            Text(DateLabel.time(message.timestamp))
            if isFromMe {
                statusLabel
                    .onHover { hoveringStatus = $0 }
                    .help(hoveringStatus ? statusHelp : quickStatusHelp)
            }
        }
        .font(.irisCaption)
        .foregroundStyle(Palette.inkFaint)
        .padding(.horizontal, Space.s1)
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch message.status {
        case .queued, .receiving:
            Text("· Sending…")
        case .sent:
            Text("· Sent")
        case .delivered:
            Text("· Delivered")
        case .failed:
            Label("Not sent", systemImage: "exclamationmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(Palette.danger)
        case .refused:
            Label("Refused", systemImage: "nosign")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(Palette.danger)
        }
    }

    /// The tooltip without a fetch, until the pointer arrives.
    private var quickStatusHelp: String {
        switch message.status {
        case .queued, .receiving: return "Waiting to send…"
        case .sent: return "Sent"
        case .delivered: return "Delivered"
        case .failed: return "Not sent"
        case .refused: return "Refused"
        }
    }

    private var statusHelp: String {
        let summary = router.deliverySummary(for: message.id)
        if let name = summary.needsUpdate.first, message.status == .queued {
            return "\(name) needs to update Iris"
        }
        if summary.blocked, message.status == .queued { return "Waiting for the group admin" }
        if isGroup, summary.total > 1, message.status != .refused {
            return "Delivered to \(summary.acked) of \(summary.total)"
        }
        switch message.status {
        case .queued, .receiving: return "Waiting to send…"
        case .sent: return "Sent"
        case .delivered: return "Delivered"
        case .failed: return "Not sent"
        case .refused: return "Refused by \(refusedBy)"
        }
    }

    private var refusedBy: String {
        guard let conversation = viewModel.conversations.conversation(message.conversationID) else { return "them" }
        return viewModel.title(of: conversation)
    }
}

// MARK: - Bubble chrome

extension View {
    /// The bubble fill for a message: your theme's bubble colour (or the
    /// spectrum) with a soft highlight for yours, solid
    /// `bubbleReceived` for theirs. In Increase contrast every bubble gets
    /// a 3:1 border.
    func bubble(fromMe: Bool, position: BubblePosition = .single) -> some View {
        modifier(BubbleChrome(fromMe: fromMe, position: position))
    }
}

/// A blur only where one can be needed. `active` never changes for a given
/// message, so the view's identity stays stable.
private struct WhisperBlur: ViewModifier {
    let active: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        if active { content.blur(radius: radius) } else { content }
    }
}

private struct BubbleChrome: ViewModifier {
    let fromMe: Bool
    let position: BubblePosition

    @Environment(\.irisStyle) private var style

    func body(content: Content) -> some View {
        let shape = position.shape(fromMe: fromMe)
        Group {
            if fromMe {
                content
                    .foregroundStyle(Palette.onBubbleSent)
                    .tint(Palette.onBubbleSent)
                    .background {
                        shape.fill(style.bubble.style)
                            .overlay {
                                shape.fill(RadialGradient(colors: [.white.opacity(0.16), .clear],
                                                          center: .topLeading, startRadius: 0, endRadius: 160))
                            }
                    }
            } else {
                content
                    .foregroundStyle(.primary)
                    .background {
                        shape.fill(Palette.bubbleReceived)
                            .overlay { shape.fill(style.tint.opacity(0.08)) }
                    }
            }
        }
        .overlay { shape.stroke(Palette.bubbleBorder, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// "Hover to reveal" over a blurred whisper.
private struct WhisperHint: View {
    var body: some View {
        Label("Hover to reveal", systemImage: "eye.slash")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

/// A message that just arrived rises 4 pt and fades in over 180 ms. Under
/// Reduce Motion it doesn't animate.
private struct ArrivalEffect: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : 4)
                .onAppear { withAnimation(Motion.standard) { shown = true } }
        } else {
            content
        }
    }
}

// MARK: - Attachment card

/// A file in the thread: name, size, the spectrum progress track while it
/// moves, then Open, Save As… and Show in Finder.
struct AttachmentCard: View {
    enum Phase: Equatable {
        case sending(Double)
        case receiving(Double)
        case done
        case failed
    }

    let name: String
    let size: Int
    let state: Phase
    var onOpen: (() -> Void)?
    var onSave: (() -> Void)?
    var onReveal: (() -> Void)?

    private var sizeText: String { size.formatted(.byteCount(style: .file)) }

    private var detail: String {
        switch state {
        case .sending(let fraction), .receiving(let fraction):
            let percent = Int((fraction * 100).rounded())
            return "\(percent)% of \(sizeText)"
        case .done:
            return sizeText
        case .failed:
            return "Transfer failed"
        }
    }

    private var fraction: Double? {
        switch state {
        case .sending(let value), .receiving(let value): return value
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(spacing: 10) {
                Image(systemName: state == .failed ? "exclamationmark.circle.fill" : "doc.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(state == .failed ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.tint))
                    .frame(width: 36, height: 36)
                    .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(name).font(.irisHeadline).lineLimit(1).truncationMode(.middle)
                    Text(detail)
                        .font(.irisCaption)
                        .monospacedDigit()
                        .foregroundStyle(state == .failed ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.secondary))
                }
                Spacer(minLength: 0)
            }
            if let fraction {
                ProgressTrack(fraction: fraction).padding(.top, Space.s1)
            }
            if state == .done, onOpen != nil {
                HStack(spacing: Space.s2) {
                    Button("Open") { onOpen?() }.glassButtonStyle()
                    Button("Save As…") { onSave?() }.plainAccentButtonStyle()
                    Button("Show in Finder") { onReveal?() }.plainAccentButtonStyle()
                }
                .font(.irisLabel)
                .controlSize(.small)
                .padding(.top, Space.s1)
            }
        }
        .padding(Space.s3)
        .frame(width: 280)
        .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
        .foregroundStyle(.primary)
        .onTapGesture(count: 2) { onOpen?() }
    }
}

/// The 4 pt transfer track: the only place the whole spectrum moves.
struct ProgressTrack: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.hairline)
                Capsule()
                    .fill(LinearGradient(colors: [Palette.prismRose, Palette.prismAmber, Palette.prismAqua,
                                                  Palette.prismSky, Palette.prismViolet],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, proxy.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.24), value: fraction)
        .accessibilityElement()
        .accessibilityLabel("Transfer")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: - Typing

/// Three dots pulsing in a received bubble while someone types. They hold
/// still under Reduce Motion.
struct TypingIndicatorBubble: View {
    var name: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Palette.inkFaint)
                        .frame(width: 7, height: 7)
                        .opacity(reduceMotion ? 0.7 : (animating ? 1 : 0.35))
                        .offset(y: animating && !reduceMotion ? -2 : 0)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6).repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.15), value: animating)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .bubble(fromMe: false)
            Spacer(minLength: 0)
        }
        .padding(.top, Space.s4)
        .onAppear { animating = true }
        .accessibilityElement()
        .accessibilityLabel(name.map { "\($0) is typing" } ?? "Typing")
    }
}
