import SwiftUI
import SwiftData

/// A room: text only, memory only, gone when it ends (Technical Plan §9).
struct RoomChatView: View {
    let roomID: UUID
    var onClose: (() -> Void)?

    @Environment(IrisViewModel.self) private var viewModel
    @Environment(\.localDeviceID) private var localDeviceID
    @Environment(\.messageTextScale) private var textScale
    @State private var draft = ""

    private var room: Room? { viewModel.rooms.rooms[roomID] }

    var body: some View {
        if let room {
            content(room)
        } else {
            VStack(spacing: Space.s2) {
                Text("This room has ended").serif(.titleSerif)
                Text("Its messages are gone from this Mac.")
                    .font(.irisCallout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .surfaceBackground()
        }
    }

    private func content(_ room: Room) -> some View {
        let rows = ChatLayout.rows(room.messages.map {
            ChatLayout.Entry(senderID: $0.senderID, timestamp: $0.timestamp)
        })
        return ScrollView {
            LazyVStack(spacing: 0) {
                VStack(spacing: Space.s2) {
                    NoticeCapsule(systemImage: "eye.slash",
                                  text: "This room isn't saved. Others can still take screenshots.")
                        .padding(.bottom, Space.s4)
                    Text(room.title).serif(.titleSerif)
                    Text(room.members.map(\.name).joined(separator: ", "))
                        .font(.irisCallout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s4)
                .frame(maxWidth: .infinity)

                ForEach(Array(room.messages.enumerated()), id: \.element.id) { index, message in
                    bubble(message, room: room, startsRun: rows[index].startsRun, endsRun: rows[index].endsRun)
                }
            }
            .padding(.horizontal, Space.s4)
            .padding(.bottom, Space.s3)
        }
        .defaultScrollAnchor(.bottom)
        .softScrollEdges()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerBar(draft: $draft, placeholder: "Message \(room.title)", onSend: send)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(room.title).font(.irisTitle).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(room.members.count) people · private, not saved")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                }
                .layoutPriority(1)
                Spacer(minLength: Space.s2)
                countdown(room)
                HStack(spacing: Space.s1) {
                    Button {
                        viewModel.endRoom(roomID)
                    } label: {
                        Image(systemName: room.creatorID == localDeviceID ? "xmark.circle" : "rectangle.portrait.and.arrow.right")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help(room.creatorID == localDeviceID ? "End the room for everyone" : "Leave the room")
                    if let onClose {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .buttonStyle(IconButtonStyle())
                            .keyboardShortcut(.cancelAction)
                            .help("Close (Esc)")
                    }
                }
                .padding(3)
                .glassSurface(in: Capsule(), weight: .strong)
                .fixedSize()
            }
            .padding(.leading, Space.s4)
            .padding(.trailing, Space.s3)
            .padding(.vertical, Space.s2)
            .panelHeaderBackground()
        }
        .surfaceBackground()
    }

    @ViewBuilder
    private func countdown(_ room: Room) -> some View {
        if let endsAt = room.endsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, endsAt.timeIntervalSince(context.date))
                Label(Duration.seconds(remaining).formatted(.time(pattern: remaining >= 3600 ? .hourMinute : .minuteSecond)),
                      systemImage: "timer")
                    .font(.irisCallout)
                    .monospacedDigit()
                    .help("Ends at \(endsAt.formatted(date: .omitted, time: .shortened))")
            }
            .labelStyle(.titleAndIcon)
        } else {
            let creator = room.member(room.creatorID)?.name ?? "the creator"
            Text(room.creatorID == localDeviceID ? "Until you end it" : "Until \(creator) leaves")
                .font(.irisCallout)
                .foregroundStyle(.secondary)
        }
    }

    private func bubble(_ message: RoomMessage, room: Room, startsRun: Bool, endsRun: Bool) -> some View {
        let mine = message.senderID == localDeviceID
        return HStack(alignment: .bottom, spacing: 0) {
            if mine { Spacer(minLength: 0) }
            VStack(alignment: mine ? .trailing : .leading, spacing: Space.s1) {
                if !mine && startsRun {
                    Text(room.member(message.senderID)?.name ?? "Someone")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.s3)
                }
                Text(message.text)
                    .font(.irisBody(scale: textScale))
                    .lineSpacing(3 * textScale)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .bubble(fromMe: mine, position: BubblePosition(startsRun: startsRun, endsRun: endsRun))
                    .textSelection(.enabled)
                if message.notDelivered {
                    Label("Not delivered to everyone", systemImage: "exclamationmark.circle.fill")
                        .font(.irisCaption)
                        .foregroundStyle(Palette.danger)
                        .padding(.horizontal, Space.s1)
                } else if endsRun {
                    Text(DateLabel.time(message.timestamp))
                        .font(.irisCaption)
                        .foregroundStyle(Palette.inkFaint)
                        .padding(.horizontal, Space.s1)
                }
            }
            .containerRelativeFrame(.horizontal, alignment: mine ? .trailing : .leading) { width, _ in
                min(width * 0.72, 440)
            }
            if !mine { Spacer(minLength: 0) }
        }
        .padding(.top, startsRun ? Space.s4 : Space.hair)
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
    @Environment(IrisViewModel.self) private var viewModel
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
                        Text("Lasts until you end it or quit Iris.").font(.caption).foregroundStyle(.secondary)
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
                        Label("\(contact.displayName) needs to update Iris to join", systemImage: "arrow.down.circle")
                            .font(.caption)
                            .foregroundStyle(Palette.warning)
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
