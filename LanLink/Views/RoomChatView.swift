import SwiftUI
import SwiftData

/// A room: text only, memory only, gone when it ends (Technical Plan §9).
struct RoomChatView: View {
    let roomID: UUID

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @State private var draft = ""

    private var room: Room? { viewModel.rooms.rooms[roomID] }

    var body: some View {
        if let room {
            content(room)
        } else {
            ContentUnavailableView("This room has ended", systemImage: "timer",
                                   description: Text("Its messages are gone from this Mac."))
        }
    }

    private func content(_ room: Room) -> some View {
        let rows = ChatLayout.rows(room.messages.map {
            ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.timestamp)
        })
        return ScrollView {
            LazyVStack(spacing: 0) {
                VStack(spacing: 10) {
                    AvatarView(kind: .room, key: room.id.uuidString, size: 64)
                    Text(room.title).font(.title2.weight(.semibold))
                    Text(room.members.map(\.name).joined(separator: ", "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Label("Not saved. Others can still take screenshots.", systemImage: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)

                ForEach(Array(room.messages.enumerated()), id: \.element.id) { index, message in
                    bubble(message, room: room, startsRun: rows[index].startsRun, endsRun: rows[index].endsRun)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .defaultScrollAnchor(.bottom)
        .softScrollEdges()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerBar(draft: $draft, placeholder: "Message the room", onSend: send) { EmptyView() }
        }
        .navigationTitle(room.title)
        .navigationSubtitle("\(room.members.count) people · ephemeral")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { countdown(room) }
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) {
                    viewModel.endRoom(roomID)
                } label: {
                    Label(room.creatorID == localDeviceID ? "End Room" : "Leave",
                          systemImage: room.creatorID == localDeviceID ? "xmark.circle" : "rectangle.portrait.and.arrow.right")
                }
                .help(room.creatorID == localDeviceID ? "End the room for everyone" : "Leave the room")
            }
        }
    }

    @ViewBuilder
    private func countdown(_ room: Room) -> some View {
        if let endsAt = room.endsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, endsAt.timeIntervalSince(context.date))
                Label(Duration.seconds(remaining).formatted(.time(pattern: remaining >= 3600 ? .hourMinute : .minuteSecond)),
                      systemImage: "timer")
                    .monospacedDigit()
                    .help("Ends at \(endsAt.formatted(date: .omitted, time: .shortened))")
            }
            .labelStyle(.titleAndIcon)
        } else {
            let creator = room.member(room.creatorID)?.name ?? "the creator"
            Text(room.creatorID == localDeviceID ? "Until you end it" : "Until \(creator) leaves")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func bubble(_ message: RoomMessage, room: Room, startsRun: Bool, endsRun: Bool) -> some View {
        let mine = message.senderID == localDeviceID
        return HStack(alignment: .bottom) {
            if mine { Spacer(minLength: 80) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine && startsRun {
                    Text(room.member(message.senderID)?.name ?? "Someone")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                Text(message.text)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .bubble(fromMe: mine)
                    .textSelection(.enabled)
                if message.notDelivered {
                    Label("Not delivered to everyone", systemImage: "exclamationmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                } else if endsRun {
                    Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
            if !mine { Spacer(minLength: 80) }
        }
        .padding(.top, startsRun ? 10 : 2)
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        if text.hasPrefix("/"), viewModel.runSlashLine(text) { return }
        viewModel.sendRoomMessage(text, in: roomID)
    }
}

/// `/room [duration]`: pick up to 7 contacts and an optional duration.
struct RoomComposerView: View {
    let initialDuration: Int?

    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @State private var title = ""
    @State private var selected: Set<String> = []
    @State private var limited = false
    @State private var minutes = 30
    @Query(sort: \Contact.createdAt) private var allContacts: [Contact]

    private var contacts: [Contact] { allContacts.filter { !$0.isRequest } }

    init(initialDuration: Int?) {
        self.initialDuration = initialDuration
        _limited = State(initialValue: initialDuration != nil)
        _minutes = State(initialValue: max(5, (initialDuration ?? 1800) / 60))
    }

    private var durationText: String {
        minutes >= 60 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    }

    var body: some View {
        SheetScaffold(title: "New Room",
                      subtitle: "A temporary chat that lives in memory only. Nothing is saved.") {
            Form {
                TextField("Name", text: $title, prompt: Text("Quick sync"))
                Section {
                    Toggle("End automatically", isOn: $limited.animation())
                    if limited {
                        Stepper("After \(durationText)", value: $minutes, in: 5...720, step: 5)
                    }
                } footer: {
                    if !limited {
                        Text("Lasts until you end it or quit LanLink.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("People · \(selected.count) of \(ConversationService.maxGroupOthers)") {
                    if contacts.isEmpty {
                        Text("Chat with someone first. Only contacts can join a room.")
                            .foregroundStyle(.secondary)
                    }
                    ContactPicker(contacts: contacts, selected: $selected, limit: ConversationService.maxGroupOthers)
                    ForEach(contacts.filter { selected.contains($0.deviceID) && !$0.caps.isEmpty
                        && !$0.caps.contains(Capability.rooms.rawValue) }) { contact in
                        Label("\(contact.displayName) needs to update LanLink to join", systemImage: "arrow.down.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 380)
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Start Room") {
                viewModel.createRoom(title: title, members: Array(selected),
                                     durationSeconds: limited ? minutes * 60 : nil)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(selected.isEmpty)
        }
    }
}
