import SwiftUI
import SwiftData

/// ⌘K: one field, conversations and commands in one ranked list, on a
/// Spotlight-style glass panel.
struct CommandPaletteView: View {
    @Environment(IrisViewModel.self) private var viewModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.localDeviceID) private var localDeviceID
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private enum Item: Identifiable {
        case conversation(Conversation, String)
        case room(UUID, String)
        case command(Command, available: Bool, reason: String?)

        var id: String {
            switch self {
            case .conversation(let conversation, _): return conversation.id.uuidString
            case .room(let id, _): return id.uuidString
            case .command(let command, _, _): return "cmd-\(command.id)"
            }
        }
    }

    private var items: [Item] {
        let context = viewModel.commandContext()
        let text = query.hasPrefix("/") ? String(query.dropFirst()) : query
        var chats: [(Item, Int)] = []
        if !query.hasPrefix("/") {
            for room in viewModel.rooms.sortedRooms {
                if let start = CommandRegistry.matchStart(text, in: room.title) {
                    chats.append((.room(room.id, room.title), start))
                }
            }
            for conversation in conversations {
                let title = viewModel.title(of: conversation)
                if let start = CommandRegistry.matchStart(text, in: title) {
                    chats.append((.conversation(conversation, title), start))
                }
            }
        }
        let commands: [Item] = CommandRegistry.match(text).map { command in
            let reason = context.flatMap { command.unavailableReason($0) }
            return .command(command, available: reason == nil, reason: reason)
        }
        let rankedChats = chats.sorted { $0.1 < $1.1 }.map(\.0)
        return Array((rankedChats + commands).prefix(12))
    }

    var body: some View {
        let items = self.items
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                TextField("Search chats, or type / for commands", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit { runSelected() }
            }
            .padding(.horizontal, Space.s4)
            .frame(height: 48)

            if !items.isEmpty || !query.isEmpty {
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, Space.s3)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                row(item, selected: index == selection)
                                    .id(index)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selection = index
                                        runSelected()
                                    }
                            }
                            if items.isEmpty {
                                Text("No results")
                                    .font(.irisCallout)
                                    .foregroundStyle(.secondary)
                                    .padding(Space.s4)
                            }
                        }
                        .padding(Space.s2)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: selection) { _, index in proxy.scrollTo(index) }
                }
            }
        }
        .frame(width: 580)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous), weight: .strong)
        .onAppear {
            focused = true
            selection = 0
        }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) {
            selection = min(selection + 1, max(items.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            selection = max(selection - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }

    @ViewBuilder
    private func row(_ item: Item, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .conversation(let conversation, let title):
                Group {
                    if conversation.isGroup {
                        Image(systemName: "person.2.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                    } else {
                        PresenceDot(online: conversation.memberIDs.contains {
                            $0 != localDeviceID && viewModel.isOnline(deviceID: $0)
                        })
                    }
                }
                .frame(width: 18)
                Text(title).font(.irisHeadline)
                Spacer()
                Text(conversation.isGroup ? "Group" : "Device").font(.irisCaption).foregroundStyle(Palette.inkFaint)
            case .room(_, let title):
                Image(systemName: "timer").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title).font(.irisHeadline)
                Spacer()
                Text("Room").font(.irisCaption).foregroundStyle(Palette.inkFaint)
            case .command(let command, let available, let reason):
                Image(systemName: Self.symbol(for: command.id))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(command.title).font(.irisCallout)
                    if let reason, !available {
                        Text(reason).font(.irisCaption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let slash = command.slash {
                    Text("/\(slash)").font(.irisMonoCaption).foregroundStyle(.secondary)
                }
            }
        }
        .opacity(isAvailable(item) ? 1 : Palette.disabledOpacity)
        .padding(.horizontal, Space.s3)
        .frame(minHeight: 34)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(.tint.opacity(0.14))
            }
        }
    }

    private static func symbol(for commandID: String) -> String {
        switch commandID {
        case "nudge": return "hand.wave"
        case "whisper": return "moon"
        case "send": return "paperclip"
        case "group": return "person.2"
        case "members": return "person.badge.plus"
        case "leave": return "rectangle.portrait.and.arrow.right"
        case "room": return "timer"
        case "verify": return "checkmark.seal"
        case "key": return "key"
        case "requests": return "tray"
        case "updates": return "arrow.down.circle"
        case "settings": return "gearshape"
        default: return "command"
        }
    }

    private func isAvailable(_ item: Item) -> Bool {
        if case .command(_, let available, _) = item { return available }
        return true
    }

    private func runSelected() {
        let list = items
        guard list.indices.contains(selection) else { return }
        switch list[selection] {
        case .conversation(let conversation, _):
            viewModel.selectedConversationID = conversation.id
            close()
        case .room(let id, _):
            viewModel.selectedConversationID = id
            close()
        case .command(let command, _, _):
            // "/room 30m" typed in the palette passes "30m" as the argument.
            let argument = CommandRegistry.parse(query).map(\.1) ?? ""
            guard let context = viewModel.commandContext() else { return }
            let effect = CommandRegistry.run(command, argument: argument, context: context)
            close()
            if effect == .openSheet(.settings) {
                openSettings()
            } else {
                viewModel.apply(effect)
            }
        }
    }

    private func close() {
        query = ""
        viewModel.paletteVisible = false
    }
}

/// Commands matching the "/…" draft, shown above the composer.
struct SlashSuggestionsView: View {
    let draft: String
    let context: CommandContext?

    var body: some View {
        let word = String(draft.dropFirst().prefix { !$0.isWhitespace })
        let matches = Array(CommandRegistry.match(word).prefix(5))
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(matches) { command in
                    let reason = context.flatMap { command.unavailableReason($0) }
                    HStack(spacing: 10) {
                        Text("/\(command.slash ?? command.id)")
                            .font(.irisMonoBody.weight(.medium))
                        Text(command.title).font(.irisCallout).foregroundStyle(.secondary)
                        Spacer()
                        if let reason {
                            Text(reason).font(.irisCaption).foregroundStyle(Palette.inkFaint)
                        }
                    }
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, 5)
                    .opacity(reason == nil ? 1 : Palette.disabledOpacity)
                }
            }
            .padding(Space.s1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous), weight: .strong)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
