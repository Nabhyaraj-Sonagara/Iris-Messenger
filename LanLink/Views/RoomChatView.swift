import SwiftUI
import SwiftData

/// A room: text only, memory only, gone when it ends (Technical Plan §9).
struct RoomChatView: View {
    let roomID: UUID

    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Environment(\.localDeviceID) private var localDeviceID
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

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
        ScrollView {
            LazyVStack(spacing: 6) {
                Text("LanLink won't keep this. Others can still screenshot.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                ForEach(room.messages) { message in
                    bubble(message, room: room)
                }
            }
            .padding(12)
        }
        .defaultScrollAnchor(.bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .navigationTitle(room.title)
        .navigationSubtitle("\(room.members.count) in this room")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { countdown(room) }
            ToolbarItem(placement: .primaryAction) {
                Button(room.creatorID == localDeviceID ? "End Room" : "Leave") {
                    viewModel.endRoom(roomID)
                }
            }
        }
        .onAppear { inputFocused = true }
    }

    @ViewBuilder
    private func countdown(_ room: Room) -> some View {
        if let endsAt = room.endsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, endsAt.timeIntervalSince(context.date))
                Gauge(value: min(remaining, total(room, endsAt)), in: 0...total(room, endsAt)) {
                    EmptyView()
                } currentValueLabel: {
                    Text(Duration.seconds(remaining).formatted(.time(pattern: remaining >= 3600 ? .hourMinute : .minuteSecond)))
                        .font(.caption2.monospacedDigit())
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .scaleEffect(0.6)
                .help("Ends \(endsAt.formatted(date: .omitted, time: .shortened))")
            }
        } else {
            let creator = room.member(room.creatorID)?.name ?? "the creator"
            Text(room.creatorID == localDeviceID ? "Until you end it" : "Until \(creator) leaves")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func total(_ room: Room, _ endsAt: Date) -> Double {
        max(endsAt.timeIntervalSince(room.startedAt), 1)
    }

    private func bubble(_ message: RoomMessage, room: Room) -> some View {
        let mine = message.senderID == localDeviceID
        return HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                if !mine {
                    Text(room.member(message.senderID)?.name ?? "Someone")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(message.text)
                    .foregroundStyle(mine ? .white : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background {
                        if mine {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.bubbleTheme.gradient)
                        } else {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary)
                        }
                    }
                if message.notDelivered {
                    Label("Not delivered to everyone", systemImage: "exclamationmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            if !mine { Spacer(minLength: 60) }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Message the room", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), enabled: theme.glassEnabled)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func send() {
        let text = draft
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

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Room name", text: $title, prompt: Text("Quick sync"))
                Section {
                    Toggle("End automatically", isOn: $limited)
                    if limited {
                        Stepper("After \(minutes >= 60 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min")",
                                value: $minutes, in: 5...720, step: 5)
                    } else {
                        Text("Lasts until you end it or leave.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Who (\(selected.count) of \(ConversationService.maxGroupOthers))") {
                    ContactPicker(contacts: contacts, selected: $selected, limit: ConversationService.maxGroupOthers)
                    ForEach(contacts.filter { selected.contains($0.deviceID) && !$0.caps.isEmpty
                        && !$0.caps.contains(Capability.rooms.rawValue) }) { contact in
                        Text("\(contact.displayName) can't join (needs update)")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Text("Rooms live in memory only. Members who are offline now won't get it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Start Room") {
                    viewModel.createRoom(title: title, members: Array(selected),
                                         durationSeconds: limited ? minutes * 60 : nil)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 400, height: 500)
    }
}
