import SwiftUI
import SwiftData

/// Messages from Macs you haven't accepted (Technical Plan §8). No sound,
/// badge or notification; text only, capped.
struct RequestsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(filter: #Predicate<Contact> { $0.isRequest == true }, sort: \Contact.createdAt)
    private var requests: [Contact]
    @Query private var messages: [Message]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Requests").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            if visibleRequests.isEmpty {
                ContentUnavailableView("No Requests", systemImage: "tray",
                                       description: Text("Messages from Macs you haven't accepted appear here."))
            } else {
                List(visibleRequests) { request in
                    row(request)
                }
            }
        }
        .frame(width: 440, height: 420)
    }

    private var visibleRequests: [Contact] {
        requests.filter { !firstMessages(of: $0).isEmpty || $0.introducedBy == nil }
    }

    private func firstMessages(of request: Contact) -> [Message] {
        let id = Conversation.directID(localDeviceID, request.deviceID)
        return Ordering.sorted(messages.filter { $0.conversationID == id && !$0.isSystem })
    }

    private func row(_ request: Contact) -> some View {
        let all = firstMessages(of: request)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(request.displayName).font(.body.weight(.medium))
                if request.introducedBy != nil {
                    Text("from a group").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(all.count) message\(all.count == 1 ? "" : "s")")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            if let first = all.first {
                Text(first.text).font(.callout).lineLimit(3).foregroundStyle(.secondary)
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
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}
