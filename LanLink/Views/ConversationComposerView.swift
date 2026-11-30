import SwiftUI
import SwiftData

/// New group: a title and up to 7 contacts.
struct ConversationComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Query(sort: \Contact.createdAt) private var allContacts: [Contact]

    private var contacts: [Contact] { allContacts.filter { !$0.isRequest } }

    @State private var title = ""
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Group name", text: $title, prompt: Text("Weekend plans"))
                Section("Members (\(selected.count) of \(ConversationService.maxGroupOthers))") {
                    if contacts.isEmpty {
                        Text("Chat with someone first — only contacts can join a group.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ContactPicker(contacts: contacts, selected: $selected,
                                  limit: ConversationService.maxGroupOthers)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create Group") {
                    viewModel.createGroup(title: title, members: Array(selected))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 400, height: 440)
    }
}

/// A checklist of contacts with a selection limit.
struct ContactPicker: View {
    let contacts: [Contact]
    @Binding var selected: Set<String>
    let limit: Int

    var body: some View {
        ForEach(contacts) { contact in
            Toggle(isOn: Binding(
                get: { selected.contains(contact.deviceID) },
                set: { on in
                    if on {
                        if selected.count < limit { selected.insert(contact.deviceID) }
                    } else {
                        selected.remove(contact.deviceID)
                    }
                })) {
                HStack {
                    Text(contact.displayName)
                    if contact.trust == .verified {
                        Image(systemName: "checkmark.shield.fill").foregroundStyle(.green).font(.caption)
                    }
                }
            }
        }
    }
}
