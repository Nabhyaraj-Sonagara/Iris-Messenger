import SwiftUI
import SwiftData

/// Messages from Macs you haven't accepted (Technical Plan §8). No sound,
/// badge or notification; text only, capped.
struct RequestsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]
    @Query private var messages: [Message]

    var body: some View {
        SheetScaffold(title: "Message Requests",
                      subtitle: "From Macs you haven't chatted with. They can't see whether you've read them.",
                      width: 460) {
            Group {
                if visibleRequests.isEmpty {
                    VStack(spacing: Space.s2) {
                        Text("No requests").serif(.titleSerif)
                        Text("Messages from new Macs appear here.")
                            .font(.irisCallout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(visibleRequests) { request in
                                card(request)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                    }
                }
            }
            .frame(height: 360)
        } actions: {
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private var visibleRequests: [Contact] {
        contacts.filter { $0.isRequest }.filter { !firstMessages(of: $0).isEmpty || $0.introducedBy == nil }
    }

    private func firstMessages(of request: Contact) -> [Message] {
        let id = Conversation.directID(localDeviceID, request.deviceID)
        return Ordering.sorted(messages.filter { $0.conversationID == id && !$0.isSystem })
    }

    private func card(_ request: Contact) -> some View {
        let all = firstMessages(of: request)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PresenceDot(online: viewModel.isOnline(deviceID: request.deviceID))
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(request.displayName).font(.irisHeadline)
                    Text(String(request.peerID.prefix(8)))
                        .font(.irisMonoCaption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(request.introducedBy != nil ? "Met in a group" : "\(all.count) message\(all.count == 1 ? "" : "s")")
                    .font(.irisCaption)
                    .foregroundStyle(Palette.inkFaint)
            }
            if let first = all.first {
                Text(first.text)
                    .font(.irisBody(scale: 1))
                    .lineLimit(3)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .bubble(fromMe: false)
            }
            HStack {
                Button("Encryption Details…") { viewModel.verify(deviceID: request.deviceID) }
                    .plainAccentButtonStyle()
                Spacer()
                Button("Decline", role: .destructive) { viewModel.decline(request) }
                Button("Accept") {
                    viewModel.accept(request)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Space.s3)
        .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Palette.hairline, lineWidth: 1) }
    }
}
