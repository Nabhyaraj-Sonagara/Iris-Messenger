import SwiftUI

/// One chat bubble. Sent messages sit right in the accent color; received
/// messages sit left in the secondary system fill — both adapt to Light
/// and Dark mode automatically.
///
/// WHISPER MODE ("scratch-off"): a received whisper renders its text under
/// a heavy blur. Hovering the mouse directly over the bubble animates the
/// blur away; moving off re-blurs it. The sender sees their own whispers
/// unblurred (marked with a moon icon) — the effect protects the *reader's*
/// screen from shoulder-surfing.
struct MessageBubbleView: View {
    let message: Message

    @State private var isHovering = false

    private var obscured: Bool {
        message.isWhisper && !message.isFromMe && !isHovering
    }

    var body: some View {
        HStack {
            if message.isFromMe { Spacer(minLength: 60) }

            VStack(alignment: message.isFromMe ? .trailing : .leading, spacing: 3) {
                Text(message.text)
                    .foregroundStyle(message.isFromMe ? .white : .primary)
                    .blur(radius: obscured ? 8 : 0)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        message.isFromMe
                            ? AnyShapeStyle(Color.accentColor)
                            : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay {
                        if obscured {
                            Image(systemName: "eye.slash")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(.easeOut(duration: 0.16), value: isHovering)
                    .onHover { hovering in
                        isHovering = hovering
                    }
                    .textSelection(.enabled)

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

            if !message.isFromMe { Spacer(minLength: 60) }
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
