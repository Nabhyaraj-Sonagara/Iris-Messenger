import SwiftUI

/// One message. Sent messages sit right in the accent colour; received
/// ones sit left in neutral grey, as in Messages. Consecutive messages from
/// one sender form a run: the name shows on the first, the time and status
/// under the last.
///
/// WHISPER: a received whisper (text or image) stays blurred until the
/// pointer is over it. The sender sees their own whispers clearly, marked
/// with a moon.
///
/// ATTACHMENTS: images show inline; other files as a card. Transfers show
/// live progress; finished ones offer Open, Save As… and Show in Finder.
struct MessageBubbleView: View {
    let message: Message
    var isGroup = false
    var startsRun = true
    var endsRun = true

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router
    @Environment(\.localDeviceID) private var localDeviceID

    @State private var isHovering = false

    private var isFromMe: Bool { message.senderID == localDeviceID }
    private var obscured: Bool { message.isWhisper && !isFromMe && !isHovering }
    private var progress: Double? { viewModel.transferProgress[message.id] }
    private var bubbleShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.bubbleRadius, style: .continuous)
    }

    /// Problems always show their status, even mid-run.
    private var showsMeta: Bool {
        endsRun || message.status == .failed || message.status == .refused || message.arrivedLate
    }

    var body: some View {
        if let event = message.systemEvent {
            Text(event)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        } else {
            HStack(alignment: .bottom) {
                if isFromMe { Spacer(minLength: 80) }
                VStack(alignment: isFromMe ? .trailing : .leading, spacing: 3) {
                    if isGroup && !isFromMe && startsRun {
                        Text(viewModel.displayName(for: message.senderID))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                    }
                    content
                    if showsMeta { metaRow.padding(.horizontal, 6) }
                }
                if !isFromMe { Spacer(minLength: 80) }
            }
            .padding(.top, startsRun ? 10 : 2)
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
            .blur(radius: obscured ? 7 : 0)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .bubble(fromMe: isFromMe)
            .overlay {
                if obscured {
                    Image(systemName: "eye.slash.fill")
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
            pendingCard
        }
    }

    private func imageBubble(_ url: URL) -> some View {
        AttachmentThumbnailView(url: url)
            .blur(radius: obscured ? 18 : 0)
            .clipShape(bubbleShape)
            .overlay { bubbleShape.stroke(.separator, lineWidth: 0.5) }
            .overlay {
                if obscured {
                    Image(systemName: "eye.slash.fill")
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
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
        HStack(spacing: 10) {
            fileIcon(systemImage: "doc.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(message.attachmentName ?? "File")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(sizeText)
                    .font(.caption)
                    .opacity(0.7)
                if message.status == .queued, let progress {
                    ProgressView(value: progress)
                        .controlSize(.small)
                        .frame(width: 150)
                        .tint(isFromMe ? .white : .accentColor)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .bubble(fromMe: isFromMe)
        .onTapGesture(count: 2) { viewModel.openAttachment(message) }
        .contextMenu { attachmentMenu }
    }

    /// Incoming attachment without local bytes yet.
    private var pendingCard: some View {
        HStack(spacing: 10) {
            if message.status == .failed {
                fileIcon(systemImage: "exclamationmark.triangle.fill", tint: .red)
            } else {
                fileIcon(systemImage: "arrow.down")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(message.attachmentName ?? "File")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if message.status == .failed {
                    Text("Transfer failed").font(.caption).foregroundStyle(.red)
                } else {
                    Text("Receiving · \(sizeText)").font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: progress ?? 0)
                        .controlSize(.small)
                        .frame(width: 150)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .bubble(fromMe: false)
    }

    private func fileIcon(systemImage: String, tint: Color? = nil) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isFromMe ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
            .frame(width: 34, height: 34)
            .background(isFromMe ? AnyShapeStyle(.white) : AnyShapeStyle(tint ?? .accentColor), in: Circle())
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

    private var sizeText: String {
        (message.attachmentSize ?? 0).formatted(.byteCount(style: .file))
    }

    // MARK: - Time and status

    private var metaRow: some View {
        HStack(spacing: 4) {
            if message.isWhisper {
                Image(systemName: "moon.fill").foregroundStyle(.indigo).help("Whisper")
            }
            if message.arrivedLate {
                Text("Arrived late ·").italic()
            }
            Text(message.timestamp.formatted(date: .omitted, time: .shortened))
            if isFromMe {
                statusLabel.help(statusHelp)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch message.status {
        case .queued, .receiving:
            Text("· Sending")
        case .sent:
            Text("· Sent")
        case .delivered:
            Text("· Delivered")
        case .failed:
            Label("Not Delivered", systemImage: "exclamationmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.red)
        case .refused:
            Label("Refused", systemImage: "nosign")
                .labelStyle(.titleAndIcon)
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

// MARK: - Bubble fill

extension View {
    /// Accent for sent, neutral grey for received. On a wallpaper the
    /// received bubble becomes a material so it stays legible.
    func bubble(fromMe: Bool) -> some View {
        modifier(BubbleFill(fromMe: fromMe))
    }
}

private struct BubbleFill: ViewModifier {
    let fromMe: Bool
    @Environment(ThemeManager.self) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.bubbleRadius, style: .continuous)
        if fromMe {
            content
                .foregroundStyle(.white)
                .background(theme.accentColor, in: shape)
        } else if theme.hasWallpaper {
            content
                .foregroundStyle(.primary)
                .background(.regularMaterial, in: shape)
        } else {
            content
                .foregroundStyle(.primary)
                .background(Color.receivedBubble, in: shape)
        }
    }
}

/// Three dots pulsing in turn while someone types.
struct TypingIndicatorBubble: View {
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(.secondary)
                        .frame(width: 7, height: 7)
                        .opacity(animating ? 1 : 0.3)
                        .animation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.18), value: animating)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .bubble(fromMe: false)
            Spacer(minLength: 80)
        }
        .padding(.top, 10)
        .onAppear { animating = true }
        .accessibilityLabel("Typing")
    }
}
