import SwiftUI
import SwiftData

/// New group: a name and up to 7 contacts.
struct ConversationComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Query(sort: \Contact.createdAt) private var allContacts: [Contact]

    private var contacts: [Contact] { allContacts.filter { !$0.isRequest } }

    @State private var title = ""
    @State private var selected: Set<String> = []

    var body: some View {
        SheetScaffold(title: "New Group", subtitle: "Messages are encrypted to each member.") {
            Form {
                TextField("Name", text: $title, prompt: Text("Weekend plans"))
                Section("Members · \(selected.count) of \(ConversationService.maxGroupOthers)") {
                    if contacts.isEmpty {
                        Text("Chat with someone first. Only contacts can join a group.")
                            .foregroundStyle(.secondary)
                    }
                    ContactPicker(contacts: contacts, selected: $selected,
                                  limit: ConversationService.maxGroupOthers)
                }
            }
            .formStyle(.grouped)
            .frame(height: 340)
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Create Group") {
                viewModel.createGroup(title: title, members: Array(selected))
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(selected.isEmpty)
        }
    }
}
