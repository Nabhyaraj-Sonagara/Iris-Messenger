import SwiftUI
import SwiftData

/// Group members with trust badges; admin-only Add and Remove; Leave.
struct GroupInfoView: View {
    let group: Conversation

    @Environment(\.dismiss) private var dismiss
    @Environment(IrisViewModel.self) private var viewModel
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
        SheetScaffold(title: group.title ?? "Group", subtitle: "\(group.memberIDs.count) members") {
            Form {
                Section {
                    ForEach(group.memberIDs, id: \.self) { deviceID in
                        memberRow(deviceID)
                    }
                }
                if isAdmin, !group.removedSelf {
                    Section {
                        if adding {
                            ContactPicker(contacts: addable, selected: $addSelection,
                                          limit: RosterReducer.maxMembers - group.memberIDs.count)
                            HStack {
                                Button("Cancel") {
                                    adding = false
                                    addSelection = []
                                }
                                Spacer()
                                Button("Add \(addSelection.count)") {
                                    for deviceID in addSelection { viewModel.addMember(deviceID, to: group) }
                                    addSelection = []
                                    adding = false
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(addSelection.isEmpty)
                            }
                        } else {
                            Button { adding = true } label: {
                                Label("Add Members…", systemImage: "person.badge.plus")
                            }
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
            .formStyle(.grouped)
            .frame(height: 380)
        } actions: {
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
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
        HStack(spacing: 10) {
            PresenceDot(online: deviceID == localDeviceID || viewModel.isOnline(deviceID: deviceID))
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(deviceID == localDeviceID ? "This Mac" : viewModel.displayName(for: deviceID))
                    .font(.irisHeadline)
                Text(deviceID == group.adminID ? "Admin · \(viewModel.shortID(forDevice: deviceID))"
                                               : viewModel.shortID(forDevice: deviceID))
                    .font(.irisMonoCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if deviceID != localDeviceID {
                badge(for: contact(deviceID))
                if isAdmin, !group.removedSelf {
                    Button { removeTarget = deviceID } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from group")
                }
            }
        }
    }

    @ViewBuilder
    private func badge(for member: Contact?) -> some View {
        if let member {
            Group {
                if member.pendingPublicKey != nil {
                    Label("New key", systemImage: "exclamationmark.shield.fill").foregroundStyle(Palette.danger)
                } else if !member.caps.isEmpty, !member.caps.contains(Capability.groups.rawValue) {
                    Label("Needs update", systemImage: "arrow.down.circle").foregroundStyle(Palette.warning)
                } else if member.trust == .verified {
                    Label("Verified", systemImage: "checkmark.shield").foregroundStyle(.secondary)
                } else {
                    Label("Not verified", systemImage: "shield").foregroundStyle(Palette.inkFaint)
                }
            }
            .font(.irisCaption)
        }
    }
}
