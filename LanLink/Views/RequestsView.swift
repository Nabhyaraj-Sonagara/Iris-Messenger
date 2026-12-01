import SwiftUI
import SwiftData

/// Messages from Macs you haven't accepted (Technical Plan §8). No sound,
/// badge or notification; text only, capped.
struct RequestsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Contact.createdAt) private var contacts: [Contact]
    @Query private var messages: [Message]

    var body: some View {
        SheetScaffold(title: "Message Requests",
                      subtitle: "From Macs you haven't chatted with. They can't see whether you've read them.",
                      width: 460) {
            Group {
                if visibleRequests.isEmpty {
                    ContentUnavailableView("No Requests", systemImage: "tray",
                                           description: Text("Messages from new Macs appear here."))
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
                AvatarView(kind: .person(name: request.displayName), key: request.deviceID, size: 34,
                           isOnline: viewModel.isOnline(deviceID: request.deviceID))
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.displayName).font(.body.weight(.semibold))
                    Text(request.introducedBy != nil ? "Met in a group" : "\(all.count) message\(all.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let first = all.first {
                Text(first.text)
                    .lineLimit(3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .bubble(fromMe: false)
            }
            HStack {
                Button("Verify…") { viewModel.verify(deviceID: request.deviceID) }
                Spacer()
                Button("Decline", role: .destructive) { viewModel.decline(request) }
                Button("Accept") {
                    viewModel.accept(request)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}
