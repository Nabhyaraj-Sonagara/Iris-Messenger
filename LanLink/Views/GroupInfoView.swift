import SwiftUI
import SwiftData

/// Group members with trust badges; admin-only Add and Remove; Leave.
struct GroupInfoView: View {
    let group: Conversation

    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Query private var contacts: [Contact]

    @State private var adding = false
    @State private var addSelection: Set<String> = []
    @State private var removeTarget: String?
    @State private var confirmingLeave = false

    private var isAdmin: Bool { group.adminID == localDeviceID }

    private func contact(_ deviceID: String) -> Contact? {
        contacts.first { $0.deviceID == deviceID }
    }

    private var addable: [Contact] {
        contacts.filter { !$0.isRequest && !group.memberIDs.contains($0.deviceID) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(group.title ?? "Group").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            List {
                Section("\(group.memberIDs.count) members") {
                    ForEach(group.memberIDs, id: \.self) { deviceID in
                        memberRow(deviceID)
                    }
                }
                if isAdmin, !group.removedSelf {
                    Section {
                        if adding {
                            ContactPicker(contacts: addable, selected: $addSelection,
                                          limit: RosterReducer.maxMembers - group.memberIDs.count)
                            Button("Add Selected") {
                                for deviceID in addSelection { viewModel.addMember(deviceID, to: group) }
                                addSelection = []
                                adding = false
                            }
                            .disabled(addSelection.isEmpty)
                        } else {
                            Button("Add Members…") { adding = true }
                                .disabled(addable.isEmpty || group.memberIDs.count >= RosterReducer.maxMembers)
                        }
                    }
                }
                if !isAdmin, !group.removedSelf {
                    Section {
                        Button("Leave Group", role: .destructive) { confirmingLeave = true }
                    }
                }
            }
        }
        .frame(width: 400, height: 460)
        .confirmationDialog("Remove \(removeTarget.map(viewModel.displayName(for:)) ?? "")?",
                            isPresented: Binding(get: { removeTarget != nil },
                                                 set: { if !$0 { removeTarget = nil } })) {
            Button("Remove", role: .destructive) {
                if let target = removeTarget { viewModel.removeMember(target, from: group) }
                removeTarget = nil
            }
        } message: {
            Text("They keep what they already received.")
        }
        .confirmationDialog("Leave \(group.title ?? "this group")?", isPresented: $confirmingLeave) {
            Button("Leave", role: .destructive) {
                viewModel.leave(group)
                dismiss()
            }
        }
    }

    private func memberRow(_ deviceID: String) -> some View {
        let member = contact(deviceID)
        return HStack {
            Text(viewModel.displayName(for: deviceID))
            if deviceID == group.adminID {
                Text("admin").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if deviceID != localDeviceID {
                badge(for: member)
                if isAdmin, !group.removedSelf {
                    Button { removeTarget = deviceID } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove from group")
                }
            }
        }
    }

    @ViewBuilder
    private func badge(for member: Contact?) -> some View {
        if let member {
            if member.pendingPublicKey != nil {
                Label("pending key", systemImage: "exclamationmark.shield.fill")
                    .foregroundStyle(.orange)
            } else if !member.caps.isEmpty, !member.caps.contains(Capability.groups.rawValue) {
                Label("needs update", systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange)
            } else if member.trust == .verified {
                Label("verified", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
            } else {
                Label("unverified", systemImage: "shield").foregroundStyle(.secondary)
            }
        }
    }
}
