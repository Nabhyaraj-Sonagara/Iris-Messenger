import SwiftUI

/// One chat bubble. Sent messages sit right, painted with the user's
/// bubble-theme gradient; received messages sit left on a Liquid Glass
/// surface (real `glassEffect` on macOS 26, material approximation
/// earlier) — both adapt to Light and Dark mode automatically.
///
/// WHISPER MODE ("scratch-off"): a received whisper renders its content —
/// text *or image* — under a heavy blur. Hovering the mouse directly over
/// the bubble animates the blur away; moving off re-blurs it. The sender
/// sees their own whispers unblurred (marked with a moon icon) — the
/// effect protects the *reader's* screen from shoulder-surfing.
///
/// ATTACHMENTS: images render as inline thumbnails, other files as a
/// document card. In-flight transfers (either direction) show live
/// progress; finished ones offer Open / Save As… / Show in Finder.
struct MessageBubbleView: View {
    let message: Message
    var isGroup: Bool = false
    var showsSender: Bool = false

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(ThemeManager.self) private var theme
    @Environment(\.localDeviceID) private var localDeviceID

    @State private var isHovering = false

    private var isFromMe: Bool { message.senderID == localDeviceID }

    private var obscured: Bool {
        message.isWhisper && !isFromMe && !isHovering
    }

    private var bubbleShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    private var progress: Double? { viewModel.transferProgress[message.id] }

    var body: some View {
        if let event = message.systemEvent {
            Text(event)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        } else {
            HStack {
                if isFromMe { Spacer(minLength: 60) }

                VStack(alignment: isFromMe ? .trailing : .leading, spacing: 3) {
                    if showsSender {
                        Text(viewModel.displayName(for: message.senderID))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                    }
                    content
                    metaRow
                }

                if !isFromMe { Spacer(minLength: 60) }
            }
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
        chrome {
            Text(message.text)
                .foregroundStyle(isFromMe ? .white : .primary)
                .blur(radius: obscured ? 8 : 0)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .overlay {
            if obscured {
                Image(systemName: "eye.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.16), value: isHovering)
        .onHover { isHovering = $0 }
        .textSelection(.enabled)
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.text, forType: .string)
            }
        }
    }

    // MARK: - Attachments

    @ViewBuilder
    private var attachmentContent: some View {
        if let url = viewModel.attachmentURL(for: message) {
            if message.isImageAttachment {
                imageBubble(url)
            } else {
                fileCard
            }
        } else {
            // Incoming transfer still assembling (or failed before landing).
            pendingCard
        }
    }

    private func imageBubble(_ url: URL) -> some View {
        AttachmentThumbnailView(url: url)
            .clipShape(bubbleShape)
            .overlay {
                bubbleShape.strokeBorder(.separator, lineWidth: 0.5)
            }
            .blur(radius: obscured ? 18 : 0)
            .clipShape(bubbleShape)
            .overlay {
                if obscured {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .overlay { sendingProgressOverlay }
            .animation(.easeOut(duration: 0.16), value: isHovering)
            .onHover { isHovering = $0 }
            .onTapGesture(count: 2) { viewModel.openAttachment(message) }
            .contextMenu { attachmentMenu }
    }

    private var fileCard: some View {
        chrome {
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .font(.title2)
                    .foregroundStyle(isFromMe ? .white : theme.bubbleTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.attachmentName ?? "File")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(isFromMe ? .white : .primary)
                    Text(sizeText)
                        .font(.caption2)
                        .foregroundStyle(isFromMe ? .white.opacity(0.75) : .secondary)
                    if message.status == .queued, let progress {
                        ProgressView(value: progress)
                            .controlSize(.small)
                            .frame(width: 140)
                            .tint(isFromMe ? .white : theme.bubbleTheme.accent)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .onTapGesture(count: 2) { viewModel.openAttachment(message) }
        .contextMenu { attachmentMenu }
    }

    /// Incoming attachment without local bytes yet: live receive progress,
    /// or a failure card if the transfer died.
    private var pendingCard: some View {
        chrome {
            HStack(spacing: 10) {
                if message.status == .failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                } else {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.title2)
                        .foregroundStyle(theme.bubbleTheme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.attachmentName ?? "File")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    if message.status == .failed {
                        Text("Transfer failed")
                            .font(.caption2)
                            .foregroundStyle(.red)
                    } else {
                        Text("Receiving · \(sizeText)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ProgressView(value: progress ?? 0)
                            .controlSize(.small)
                            .frame(width: 140)
                            .tint(theme.bubbleTheme.accent)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    /// Circular progress badge floated over an image while it uploads.
    @ViewBuilder
    private var sendingProgressOverlay: some View {
        if isFromMe, message.status == .queued, let progress {
            ZStack {
                Circle()
                    .fill(.black.opacity(0.4))
                    .frame(width: 46, height: 46)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 32, height: 32)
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

    private var sizeText: String {
        (message.attachmentSize ?? 0).formatted(.byteCount(style: .file))
    }

    // MARK: - Bubble chrome

    /// Sent = the user's theme gradient; received = Liquid Glass.
    @ViewBuilder
    private func chrome<V: View>(@ViewBuilder _ inner: () -> V) -> some View {
        if isFromMe {
            inner().background(theme.bubbleTheme.gradient, in: bubbleShape)
        } else {
            inner().liquidGlass(in: bubbleShape, enabled: theme.glassEnabled)
        }
    }

    // MARK: - Meta line

    private var metaRow: some View {
        HStack(spacing: 4) {
            if message.isWhisper {
                Image(systemName: "moon.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.indigo)
                    .help("Whisper")
            }
            if message.arrivedLate {
                Text("arrived late")
                    .font(.caption2.italic())
                    .foregroundStyle(.tertiary)
            }
            Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.tertiary)
            if isFromMe {
                statusIcon
                    .help(statusHelp)
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch message.status {
        case .queued, .receiving:
            Image(systemName: "clock")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        case .sent:
            Image(systemName: "checkmark")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        case .delivered:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.red)
        case .refused:
            Image(systemName: "nosign")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
        }
    }

    private var statusHelp: String {
        let summary = router.deliverySummary(for: message.id)
        if let name = summary.needsUpdate.first, message.status == .queued {
            return "\(name) needs to update LanLink"
        }
        if summary.blocked, message.status == .queued { return "Waiting for the group admin" }
        if isGroup, summary.total > 1, message.status != .refused {
            return "Delivered to \(summary.acked) of \(summary.total)"
        }
        switch message.status {
        case .queued, .receiving: return "Waiting to send…"
        case .sent: return "Sent"
        case .delivered: return "Delivered"
        case .failed: return "Not delivered"
        case .refused: return "Refused by \(refusedBy)"
        }
    }

    private var refusedBy: String {
        guard let conversation = viewModel.conversations.conversation(message.conversationID) else { return "them" }
        return viewModel.title(of: conversation)
    }
}
