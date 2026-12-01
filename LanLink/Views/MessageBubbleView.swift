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

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme

    @State private var isHovering = false

    private var obscured: Bool {
        message.isWhisper && !message.isFromMe && !isHovering
    }

    private var bubbleShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    private var progress: Double? { viewModel.transferProgress[message.id] }

    var body: some View {
        HStack {
            if message.isFromMe { Spacer(minLength: 60) }

            VStack(alignment: message.isFromMe ? .trailing : .leading, spacing: 3) {
                content
                metaRow
            }

            if !message.isFromMe { Spacer(minLength: 60) }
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
                .foregroundStyle(message.isFromMe ? .white : .primary)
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
        if let url = message.attachmentURL {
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
                    .foregroundStyle(message.isFromMe ? .white : theme.bubbleTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.attachmentName ?? "File")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(message.isFromMe ? .white : .primary)
                    Text(sizeText)
                        .font(.caption2)
                        .foregroundStyle(message.isFromMe ? .white.opacity(0.75) : .secondary)
                    if message.status == .sending, let progress {
                        ProgressView(value: progress)
                            .controlSize(.small)
                            .frame(width: 140)
                            .tint(message.isFromMe ? .white : theme.bubbleTheme.accent)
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
        if message.status == .sending, let progress {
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

    /// Sent = the user's theme gradient; received = a solid fill. Bubbles are
    /// content, and the HIG keeps Liquid Glass out of the content layer.
    @ViewBuilder
    private func chrome<V: View>(@ViewBuilder _ inner: () -> V) -> some View {
        if message.isFromMe {
            inner().background(theme.bubbleTheme.gradient, in: bubbleShape)
        } else {
            inner()
                .background(Color(nsColor: .controlBackgroundColor), in: bubbleShape)
                .overlay { bubbleShape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1) }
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
            Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.tertiary)
            if message.isFromMe {
                statusIcon
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch message.status {
        case .sending:
            Image(systemName: "circle.dotted")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .help("Sending…")
        case .sent:
            Image(systemName: "checkmark")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .help("Delivered to device")
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.red)
                .help("Not delivered — the device is unreachable")
        }
    }
}
